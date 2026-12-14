import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'protocol_models.dart';
import 'send_client.dart';

/// Runs [SendClient.upload] on a background Dart [Isolate] so file reading,
/// HTTP framing, and TLS encryption stay off the Flutter UI isolate on every
/// platform (AUDIT.md, B2).
///
/// Progress is forwarded over a [ReceivePort] and cancellation is signaled
/// immediately over a control [SendPort]. When this completes, [session] is
/// updated with the delivered file ids and attempt count so retries resume
/// seamlessly.
Future<void> uploadInIsolate({
  required DeviceInfo self,
  required SendSession session,
  required List<SendFile> files,
  required Duration requestTimeout,
  required Duration prepareTimeout,
  void Function(String fileId, int sent)? onProgress,
  bool Function()? isCancelled,
  UploadOptions options = const UploadOptions(),
}) async {
  // Content URIs can only be read on Android via the native Pigeon bridge.
  if (files.any((f) => f.isContentUri)) {
    throw const SendException('Content URIs require native Android upload');
  }

  final receivePort = ReceivePort();
  final controlReady = Completer<SendPort>();
  final done = Completer<void>();
  Timer? cancelPoller;

  final payload = _IsolateUploadRequest(
    replyPort: receivePort.sendPort,
    selfJson: self.toJson(),
    sessionId: session.sessionId,
    tokens: Map<String, String>.from(session.tokens),
    targetAddress: session.target.address.address,
    targetPort: session.target.port,
    targetFingerprint: session.target.fingerprint,
    chunked: session.chunked,
    dataPort: session.dataPort,
    tarToken: session.tarToken,
    resumableFiles: session.resumableFiles.toList(),
    uploadAttempts: session.uploadAttempts,
    delivered: session.delivered.toList(),
    files: [
      for (final f in files)
        (
          id: f.id,
          path: f.file.path,
          size: f.size,
          name: f.name,
        ),
    ],
    chunkSize: options.chunkSize,
    minChunkedSize: options.minChunkedSize,
    parallel: options.parallel,
    retries: options.retries,
    tarMaxFileSize: options.tarMaxFileSize,
    tarMinFiles: options.tarMinFiles,
    requestTimeoutMs: requestTimeout.inMilliseconds,
    prepareTimeoutMs: prepareTimeout.inMilliseconds,
  );

  late final StreamSubscription<dynamic> sub;
  sub = receivePort.listen((message) {
    if (message is SendPort) {
      if (!controlReady.isCompleted) controlReady.complete(message);
      return;
    }
    if (message is Map<String, dynamic>) {
      final type = message['type'] as String?;
      switch (type) {
        case 'progress':
          onProgress?.call(message['fileId'] as String, message['sent'] as int);
        case 'done':
          session.uploadAttempts = message['uploadAttempts'] as int;
          session.delivered
            ..clear()
            ..addAll((message['delivered'] as List).cast<String>());
          if (!done.isCompleted) done.complete();
        case 'error':
          session.uploadAttempts = message['uploadAttempts'] as int;
          session.delivered
            ..clear()
            ..addAll((message['delivered'] as List).cast<String>());
          if (!done.isCompleted) {
            done.completeError(_decodeError(message));
          }
      }
    }
  });

  Isolate? isolate;
  try {
    isolate = await Isolate.spawn(_uploadWorkerEntry, payload, errorsAreFatal: true);
    final controlPort = await controlReady.future;
    if (isCancelled != null) {
      if (isCancelled()) {
        controlPort.send('cancel');
      } else {
        cancelPoller = Timer.periodic(const Duration(milliseconds: 50), (_) {
          if (isCancelled()) {
            controlPort.send('cancel');
            cancelPoller?.cancel();
          }
        });
      }
    }
    await done.future;
  } finally {
    cancelPoller?.cancel();
    await sub.cancel();
    receivePort.close();
    isolate?.kill(priority: Isolate.immediate);
  }
}

Object _decodeError(Map<String, dynamic> message) {
  final kind = message['kind'] as String? ?? 'other';
  final text = message['message'] as String? ?? 'Upload failed';
  final statusCode = message['statusCode'] as int?;
  return switch (kind) {
    'send' => SendException(text, statusCode: statusCode),
    'handshake' => HandshakeException(text),
    'tls' => TlsException(text),
    'socket' => SocketException(text),
    'http' => HttpException(text),
    'timeout' => TimeoutException(text),
    _ => Exception(text),
  };
}

class _IsolateUploadRequest {
  const _IsolateUploadRequest({
    required this.replyPort,
    required this.selfJson,
    required this.sessionId,
    required this.tokens,
    required this.targetAddress,
    required this.targetPort,
    required this.targetFingerprint,
    required this.chunked,
    required this.dataPort,
    required this.tarToken,
    required this.resumableFiles,
    required this.uploadAttempts,
    required this.delivered,
    required this.files,
    required this.chunkSize,
    required this.minChunkedSize,
    required this.parallel,
    required this.retries,
    required this.tarMaxFileSize,
    required this.tarMinFiles,
    required this.requestTimeoutMs,
    required this.prepareTimeoutMs,
  });

  final SendPort replyPort;
  final Map<String, dynamic> selfJson;
  final String sessionId;
  final Map<String, String> tokens;
  final String targetAddress;
  final int targetPort;
  final String? targetFingerprint;
  final bool chunked;
  final int? dataPort;
  final String? tarToken;
  final List<String> resumableFiles;
  final int uploadAttempts;
  final List<String> delivered;
  final List<({String id, String path, int size, String name})> files;
  final int chunkSize;
  final int minChunkedSize;
  final int parallel;
  final int retries;
  final int tarMaxFileSize;
  final int tarMinFiles;
  final int requestTimeoutMs;
  final int prepareTimeoutMs;
}

Future<void> _uploadWorkerEntry(_IsolateUploadRequest req) async {
  final control = ReceivePort();
  var cancelled = false;
  control.listen((msg) {
    if (msg == 'cancel') cancelled = true;
  });
  req.replyPort.send(control.sendPort);

  final self = DeviceInfo.fromJson(req.selfJson);
  final session = SendSession(
    sessionId: req.sessionId,
    tokens: req.tokens,
    target: SendPeer(
      InternetAddress(req.targetAddress),
      req.targetPort,
      req.targetFingerprint,
    ),
    chunked: req.chunked,
    dataPort: req.dataPort,
    tarToken: req.tarToken,
    resumableFiles: req.resumableFiles.toSet(),
  )
    ..uploadAttempts = req.uploadAttempts
    ..delivered.addAll(req.delivered);

  final files = [
    for (final f in req.files)
      SendFile(id: f.id, file: File(f.path), size: f.size, name: f.name),
  ];

  final client = SendClient(
    self: self,
    requestTimeout: Duration(milliseconds: req.requestTimeoutMs),
    prepareTimeout: Duration(milliseconds: req.prepareTimeoutMs),
  );

  final lastSentAt = <String, int>{};
  final watch = Stopwatch()..start();

  try {
    await client.upload(
      session: session,
      files: files,
      options: UploadOptions(
        chunkSize: req.chunkSize,
        minChunkedSize: req.minChunkedSize,
        parallel: req.parallel,
        retries: req.retries,
        tarMaxFileSize: req.tarMaxFileSize,
        tarMinFiles: req.tarMinFiles,
      ),
      isCancelled: () => cancelled,
      onProgress: (fileId, sent) {
        final now = watch.elapsedMilliseconds;
        final prev = lastSentAt[fileId] ?? -100;
        final total = files.where((f) => f.id == fileId).firstOrNull?.size ?? 0;
        if (sent < total && now - prev < 50) return;
        lastSentAt[fileId] = now;
        req.replyPort.send(<String, dynamic>{
          'type': 'progress',
          'fileId': fileId,
          'sent': sent,
        });
      },
    );
    req.replyPort.send(<String, dynamic>{
      'type': 'done',
      'uploadAttempts': session.uploadAttempts,
      'delivered': session.delivered.toList(),
    });
  } catch (e) {
    final (kind, statusCode, message) = switch (e) {
      SendException() => ('send', e.statusCode, e.message),
      HandshakeException() => ('handshake', null, e.message),
      TlsException() => ('tls', null, e.message),
      SocketException() => ('socket', null, e.message),
      HttpException() => ('http', null, e.message),
      TimeoutException() => ('timeout', null, e.message ?? 'Timed out'),
      _ => ('other', null, e.toString()),
    };
    req.replyPort.send(<String, dynamic>{
      'type': 'error',
      'kind': kind,
      'statusCode': statusCode,
      'message': message,
      'uploadAttempts': session.uploadAttempts,
      'delivered': session.delivered.toList(),
    });
  } finally {
    control.close();
  }
}
