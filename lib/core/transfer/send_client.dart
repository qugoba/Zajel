import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:mime/mime.dart';
import 'package:path/path.dart' as p;

import '../platform/native_data_bridge.dart';
import '../security/device_identity.dart';
import '../security/file_name_sanitizer.dart';
import 'protocol_models.dart';
import 'range_set.dart';
import 'tar_stream.dart';

/// A local file queued for sending.
class SendFile {
  SendFile({
    required this.id,
    required this.file,
    required this.size,
    String? name,
    this.contentUri,
    this.mimeType,
    this.modified,
  }) : name = name ?? p.basename(file.path);

  /// Creates a [SendFile] backed directly by an Android `content://` URI
  /// returned by `ACTION_OPEN_DOCUMENT` without copying into cache (AUDIT.md, C2).
  factory SendFile.fromContentUri({
    required String id,
    required String uri,
    required String name,
    required int size,
    String? mimeType,
    DateTime? modified,
  }) => SendFile(
    id: id,
    file: File(uri),
    size: size,
    name: name,
    contentUri: uri,
    mimeType: mimeType,
    modified: modified,
  );

  static Future<SendFile> fromPath(String path, {required String id, String? name}) async {
    final file = File(path);
    return SendFile(id: id, file: file, size: await file.length(), name: name);
  }

  final String id;
  final File file;
  final int size;
  final String name;
  final String? contentUri;
  final String? mimeType;
  final DateTime? modified;

  /// True when this file is read from an Android content URI rather than a
  /// filesystem path.
  bool get isContentUri => contentUri != null || file.path.startsWith('content://');

  /// Filesystem path or `content://` URI to pass to native/Dart readers.
  String get sourcePath => contentUri ?? file.path;

  FileMetadata toMetadata() => FileMetadata(
    id: id,
    fileName: normalizeSentFileName(name),
    size: size,
    fileType:
        mimeType ??
        lookupMimeType(name) ??
        lookupMimeType(file.path) ??
        'application/octet-stream',
    modified: modified ?? _modified(),
  );

  /// When the file was last changed, so the receiver can keep that date
  /// (LocalSend's `metadata.modified`). Null when it cannot be read.
  DateTime? _modified() {
    if (isContentUri) return null;
    try {
      return file.lastModifiedSync();
    } catch (_) {
      return null;
    }
  }
}

class SendException implements Exception {
  const SendException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  bool get declined => statusCode == 403;
  bool get pinRequired => statusCode == 401;
  bool get busy => statusCode == 409;
  bool get noSpace => statusCode == 507;
  bool get tooManyRequests => statusCode == 429;

  @override
  String toString() => 'SendException($statusCode): $message';
}

class SendSession {
  SendSession({
    required this.sessionId,
    required this.tokens,
    required this.target,
    this.chunked = false,
    this.dataPort,
    this.tarToken,
    this.resumableFiles = const {},
  });

  /// How many times [SendClient.upload] has been started on this session. The
  /// first time the receiver holds nothing, so it is not asked.
  int uploadAttempts = 0;

  /// Ids of the files this sender has already delivered in full. A resumed
  /// upload skips them instead of sending them again.
  final Set<String> delivered = {};

  final String sessionId;
  final Map<String, String> tokens;
  final SendPeer target;

  /// The receiver is a Zajel that accepts chunked, parallel uploads.
  final bool chunked;

  /// Where an Android receiver's native data server listens, if it has one.
  final int? dataPort;

  /// Authorizes the tar upload of small files, when the receiver offers it.
  final String? tarToken;

  /// File ids for which the receiver already has partial data parked from an
  /// earlier interrupted session (AUDIT.md, A8).
  final Set<String> resumableFiles;
}

/// Tuning for chunked uploads (Zajel-to-Zajel only).
class UploadOptions {
  const UploadOptions({
    this.chunkSize = 8 * 1024 * 1024,
    this.parallel = 4,
    this.retries = 3,
    this.tarMaxFileSize = 256 * 1024,
    this.tarMinFiles = 4,
    this.minChunkedSize = 1024 * 1024,
  });

  /// The largest chunk. 8 MB: big enough to keep the link busy, small enough
  /// that a dropped connection loses little work.
  final int chunkSize;

  /// Files from this size up are sent in parallel pieces. Smaller ones are not
  /// worth the extra requests.
  final int minChunkedSize;

  /// A file is sent in pieces from this size.
  int get chunkedFrom => minChunkedSize < chunkSize ? minChunkedSize : chunkSize;

  /// The piece size for a file of [size] bytes: big files use [chunkSize];
  /// a medium file is cut so that every connection gets a piece, instead of
  /// travelling as one stream (which a slow or distant router throttles).
  int pieceSizeFor(int size) {
    if (chunkSize <= minChunkedSize) return chunkSize;
    final even = (size / parallel).ceil();
    return even.clamp(minChunkedSize, chunkSize);
  }

  /// Simultaneous TCP connections.
  final int parallel;

  /// Extra attempts for a failed chunk before the transfer fails.
  final int retries;

  /// Files smaller than this are bundled into one tar request...
  final int tarMaxFileSize;

  /// ...when there are at least this many of them.
  final int tarMinFiles;
}

class BenchmarkResult {
  const BenchmarkResult({
    required this.bytes,
    required this.connectMs,
    required this.transferMs,
  });

  final int bytes;

  /// Time to open the TLS connection and send the first byte.
  final int connectMs;
  final int transferMs;

  double get megabytesPerSecond =>
      transferMs == 0 ? 0 : bytes / (1024 * 1024) / (transferMs / 1000);
}

class SendPeer {
  const SendPeer(this.address, this.port, this.fingerprint);

  final InternetAddress address;
  final int port;
  final String? fingerprint;
}

/// Sender side of LocalSend v2. All traffic is HTTPS; peers that only offer
/// plain HTTP are refused.
class SendClient {
  SendClient({
    required this.self,
    this.nativeData,
    this.requestTimeout = const Duration(seconds: 30),
    this.prepareTimeout = const Duration(seconds: 75),
  });

  final DeviceInfo self;

  /// Optional native bridge (Android Kotlin) for zero-copy streaming of local
  /// files and `content://` URIs off the UI isolate (AUDIT.md, B2 & C2).
  final NativeDataBridge? nativeData;

  /// Bounds individual HTTP requests and idle upload stalls so a silently
  /// dropped Wi-Fi link triggers resume instead of hanging for OS TCP timeouts.
  final Duration requestTimeout;

  /// Longer timeout for `prepare-upload`, which waits for the receiver's
  /// accept dialog (60 s timeout on the receiver).
  final Duration prepareTimeout;

  /// Skips the Zajel extension header, to behave like a stock LocalSend
  /// sender. Used by interop tests.
  bool offerExtensions = true;

  Future<SendSession> prepareUpload({
    required InternetAddress address,
    required int port,
    required List<SendFile> files,
    String? expectedFingerprint,
    String? pin,
    String? pairToken,
  }) async {
    final peer = SendPeer(address, port, expectedFingerprint);
    final request = PrepareUploadRequest(
      info: self,
      files: {for (final f in files) f.id: f.toMetadata()},
    );
    final response = await _post(
      peer,
      '/prepare-upload',
      query: {'pin': ?pin, 'pair': ?pairToken},
      body: jsonEncode(request.toJson()),
      headers: {if (offerExtensions) zajelExtensionHeader: zajelExtensionVersion},
      timeout: prepareTimeout,
    );
    if (response.status == 204) {
      return SendSession(sessionId: '', tokens: const {}, target: peer);
    }
    _expect(response, 200);
    final chunked =
        offerExtensions && response.extension == zajelExtensionVersion;
    final parsed = PrepareUploadResponse.fromJson(
      jsonDecode(response.body) as Map<String, dynamic>,
    );
    final resumable = chunked && response.resumable != null && response.resumable!.isNotEmpty
        ? response.resumable!
            .split(',')
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty)
            .toSet()
        : const <String>{};
    return SendSession(
      sessionId: parsed.sessionId,
      tokens: parsed.files,
      target: peer,
      chunked: chunked,
      dataPort: chunked ? int.tryParse(response.dataPort ?? '') : null,
      tarToken: chunked ? response.tarToken : null,
      resumableFiles: resumable,
    );
  }

  /// Uploads every accepted file in [files]. Against a Zajel receiver, small
  /// filesystem files go in one tar archive, medium files upload concurrently,
  /// and chunked files share one cross-file piece queue (AUDIT.md, B7) so all
  /// parallel connections stay busy across file boundaries. Against stock
  /// LocalSend receivers, files go sequentially over standard `/upload`.
  ///
  /// One [HttpClient] is reused for the whole batch, so the TLS connections
  /// stay open across files instead of a fresh handshake per file.
  ///
  /// Calling this again on the same [session] after a failure resumes: the
  /// receiver is asked what it already has and only the rest is sent.
  /// [onProgress] gets (fileId, bytesSent).
  Future<void> upload({
    required SendSession session,
    required List<SendFile> files,
    void Function(String fileId, int sent)? onProgress,
    bool Function()? isCancelled,
    UploadOptions options = const UploadOptions(),
  }) async {
    final firstAttempt = session.uploadAttempts++ == 0;
    final client = _newClient(session.target);
    try {
      // Many small filesystem files go as one tar request, which saves a round
      // trip each. Android content:// URIs stream via the native bridge instead.
      final bundled = <String>{};
      final tarToken = session.tarToken;
      if (tarToken != null) {
        final small = [
          for (final file in files)
            if (!file.isContentUri &&
                session.tokens.containsKey(file.id) &&
                file.size < options.tarMaxFileSize &&
                utf8.encode(file.id).length <= 100)
              file,
        ];
        if (small.length >= options.tarMinFiles) {
          bundled.addAll(small.map((f) => f.id));
          final todo = [
            for (final file in small)
              if (!session.delivered.contains(file.id)) file,
          ];
          for (final file in small.where((f) => session.delivered.contains(f.id))) {
            onProgress?.call(file.id, file.size);
          }
          if (todo.isNotEmpty) {
            await _uploadTar(session, tarToken, todo, client, onProgress, isCancelled);
          }
          if (isCancelled?.call() ?? false) return;
          session.delivered.addAll(bundled);
        }
      }

      // Partition remaining accepted files into whole-file uploads and the
      // shared cross-file chunk queue (AUDIT.md, B7).
      final wholeFiles = <SendFile>[];
      final chunkedFiles = <SendFile>[];
      for (final file in files) {
        if (!session.tokens.containsKey(file.id)) continue; // declined
        if (bundled.contains(file.id)) continue;
        if (session.delivered.contains(file.id)) {
          onProgress?.call(file.id, file.size);
          continue;
        }
        if (session.chunked && file.size >= options.chunkedFrom) {
          chunkedFiles.add(file);
        } else {
          wholeFiles.add(file);
        }
      }

      // Whole-file uploads: concurrent pool against Zajel receivers (preserving
      // order when duplicate names exist so receiver numbering stays deterministic),
      // strict sequential order against stock LocalSend receivers.
      if (wholeFiles.isNotEmpty) {
        final uniqueNames = wholeFiles.map((f) => f.name.toLowerCase()).toSet().length == wholeFiles.length;
        if (session.chunked && wholeFiles.length > 1 && uniqueNames) {
          await _uploadWholeBatch(
            session,
            wholeFiles,
            options,
            client,
            onProgress,
            isCancelled,
          );
        } else {
          for (final file in wholeFiles) {
            if (isCancelled?.call() ?? false) return;
            final token = session.tokens[file.id]!;
            await _uploadOne(session, file, token, client, onProgress, isCancelled);
            if (isCancelled?.call() ?? false) return;
            session.delivered.add(file.id);
          }
        }
      }

      if (isCancelled?.call() ?? false) return;

      // Cross-file parallel chunk queue (AUDIT.md, B7): all chunked files feed
      // one shared worker queue so parallel connections never stall at a file
      // boundary.
      if (chunkedFiles.isNotEmpty) {
        await _uploadChunkedBatch(
          session,
          chunkedFiles,
          options,
          client,
          onProgress,
          isCancelled,
          firstAttempt: firstAttempt,
        );
      }
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _uploadWholeBatch(
    SendSession session,
    List<SendFile> files,
    UploadOptions options,
    HttpClient client,
    void Function(String fileId, int sent)? onProgress,
    bool Function()? isCancelled,
  ) async {
    final queue = Queue<SendFile>.of(files);
    Future<void> worker() async {
      while (queue.isNotEmpty) {
        if (isCancelled?.call() ?? false) return;
        final file = queue.removeFirst();
        final token = session.tokens[file.id]!;
        await _uploadOne(session, file, token, client, onProgress, isCancelled);
        if (isCancelled?.call() ?? false) return;
        session.delivered.add(file.id);
      }
    }

    final workerCount = files.length < options.parallel ? files.length : options.parallel;
    try {
      await Future.wait(
        [for (var i = 0; i < workerCount; i++) worker()],
        eagerError: true,
      );
    } catch (_) {
      queue.clear();
      rethrow;
    }
  }

  /// Sends [files] as one tar archive. Entry names are the file ids. After a
  /// dropped connection, calling this again sends only the files the receiver
  /// has not finished.
  Future<void> _uploadTar(
    SendSession session,
    String tarToken,
    List<SendFile> files,
    HttpClient client,
    void Function(String fileId, int sent)? onProgress,
    bool Function()? isCancelled,
  ) async {
    final query = {'sessionId': session.sessionId, 'token': tarToken};
    Set<String>? previousDone;

    for (var round = 0; round < 3; round++) {
      final statusRequest = await client
          .getUrl(_uri(session.target, '/zajel/tar-status', query))
          .timeout(requestTimeout);
      final statusResponse = await statusRequest.close().timeout(requestTimeout);
      final statusBody = await utf8.decodeStream(statusResponse).timeout(requestTimeout);
      final done = statusResponse.statusCode == 200
          ? ((jsonDecode(statusBody) as Map<String, dynamic>)['done'] as List)
                .cast<String>()
                .toSet()
          : <String>{};
      for (final file in files.where((f) => done.contains(f.id))) {
        onProgress?.call(file.id, file.size);
      }
      final remaining = [
        for (final file in files)
          if (!done.contains(file.id)) file,
      ];
      if (remaining.isEmpty) return;

      final entries = [
        for (final file in remaining)
          TarEntry(
            name: file.id,
            size: file.size,
            open: () => file.file.openRead(),
          ),
      ];
      final request = await client
          .postUrl(_uri(session.target, '/zajel/tar', query))
          .timeout(requestTimeout);
      request.headers
        ..contentType = ContentType.binary
        ..contentLength = tarLength(entries);
      Timer? watchdog;
      void bumpWatchdog() {
        watchdog?.cancel();
        watchdog = Timer(
          requestTimeout,
          () => request.abort(TimeoutException('Archive upload stalled', requestTimeout)),
        );
      }

      bumpWatchdog();
      try {
        await request.addStream(
          tarEncode(
            entries,
            onBytes: (name, bytes) {
              bumpWatchdog();
              onProgress?.call(name, bytes);
            },
          ).map((chunk) {
            if (isCancelled?.call() ?? false) {
              throw const SendException('Cancelled');
            }
            bumpWatchdog();
            return chunk;
          }),
        );
      } finally {
        watchdog?.cancel();
      }
      final response = await request.close().timeout(requestTimeout);
      final body = await utf8.decodeStream(response).timeout(requestTimeout);
      if (response.statusCode == 200) return;
      // On a resumed archive, an entry may have finished on the receiver just
      // after our tar-status check, causing a 409. Re-check tar-status before
      // failing so only genuinely remaining files are sent.
      if (response.statusCode == 409 && (previousDone == null || done.length > previousDone.length)) {
        previousDone = done;
        continue;
      }
      throw SendException(
        _messageOf(body) ?? 'Archive upload failed',
        statusCode: response.statusCode,
      );
    }
  }

  Future<void> _uploadChunkedBatch(
    SendSession session,
    List<SendFile> files,
    UploadOptions options,
    HttpClient client,
    void Function(String fileId, int sent)? onProgress,
    bool Function()? isCancelled, {
    required bool firstAttempt,
  }) async {
    final pending = Queue<_ChunkTask>();
    for (final file in files) {
      if (isCancelled?.call() ?? false) return;
      final token = session.tokens[file.id]!;
      // On the first attempt of a fresh session the receiver holds nothing
      // unless it explicitly advertised parked partial data (x-zajel-resume).
      final askReceiver = !firstAttempt || session.resumableFiles.contains(file.id);
      final have = askReceiver
          ? await _receivedRanges(session, file, token, client)
          : RangeSet();
      if (have.isComplete(file.size)) {
        onProgress?.call(file.id, file.size);
        session.delivered.add(file.id);
        continue;
      }
      final ranges = have.missing(file.size, options.pieceSizeFor(file.size));
      final state = _FileChunkState(
        file: file,
        token: token,
        sent: have.covered,
        remainingChunks: ranges.length,
      );
      onProgress?.call(file.id, state.sent);
      for (final (start, end) in ranges) {
        pending.add(_ChunkTask(state: state, start: start, end: end));
      }
    }
    if (pending.isEmpty) return;

    // Android receivers run a native data server and advertise its port. Chunks
    // go there. If it cannot be reached before any chunk got through, fall back
    // to the main port, which accepts the same chunks.
    var useDataPort = session.dataPort != null;
    var dataPortWorked = false;
    SendPeer chunkPeer() => useDataPort
        ? SendPeer(
            session.target.address,
            session.dataPort!,
            session.target.fingerprint,
          )
        : session.target;

    // One shared worker pool across all chunked files (AUDIT.md, B7), reusing
    // keep-alive TLS connections seamlessly across file boundaries.
    Future<void> worker() async {
      while (pending.isNotEmpty) {
        if (isCancelled?.call() ?? false) return;
        final task = pending.removeFirst();
        final state = task.state;
        final file = state.file;
        final token = state.token;
        final start = task.start;
        final end = task.end;
        var attempt = 0;
        while (true) {
          final onDataPort = useDataPort;
          final peer = chunkPeer();
          var inFlight = 0;
          try {
            await _sendChunk(
              client,
              peer,
              session,
              file,
              token,
              start,
              end,
              (n) {
                // From the first byte on, the data port is in use: another
                // worker's failed connection must not switch everyone to the
                // main port, which would truncate the file under this chunk.
                if (onDataPort) dataPortWorked = true;
                inFlight += n;
                state.sent += n;
                onProgress?.call(file.id, state.sent);
              },
              isCancelled,
            );
            if (onDataPort) dataPortWorked = true;
            if (--state.remainingChunks == 0 && !(isCancelled?.call() ?? false)) {
              session.delivered.add(file.id);
            }
            break;
          } catch (e) {
            state.sent -= inFlight; // this chunk starts over
            if (isCancelled?.call() ?? false) rethrow;
            if (onDataPort &&
                !dataPortWorked &&
                (e is SocketException || e is TlsException)) {
              useDataPort = false;
              continue; // switching routes is not a retry
            }
            if (e is SendException && e.statusCode != null && !isTransientError(e)) {
              // A refusal can also mean "already have it": the chunk arrived
              // but its answer was lost, and the receiver has since closed the
              // file or the session. Ask before giving up.
              final held = await _receivedRanges(session, file, token, client)
                  .catchError((_) => RangeSet());
              if (held.contains(start, end)) {
                state.sent += end - start;
                onProgress?.call(file.id, state.sent);
                if (--state.remainingChunks == 0 && !(isCancelled?.call() ?? false)) {
                  session.delivered.add(file.id);
                }
                break;
              }
            }
            if (attempt++ >= options.retries || !isTransientError(e)) {
              rethrow;
            }
            await Future<void>.delayed(Duration(milliseconds: 200 * attempt));
          }
        }
      }
    }

    final workers = [
      for (var i = 0; i < options.parallel && i < pending.length; i++) worker(),
    ];
    // Stop the others as soon as one worker gives up.
    try {
      await Future.wait(workers, eagerError: true);
    } catch (_) {
      pending.clear();
      rethrow;
    }
  }

  static bool isTransientError(Object error) {
    if (error is SendException) {
      // 5xx and dropped connections may recover; 4xx are final answers.
      final status = error.statusCode;
      return status == null || status >= 500;
    }
    if (error is HttpException && error.message.contains('Content size exceeds')) {
      return false; // local file changed size while being sent
    }
    return error is SocketException ||
        error is HttpException ||
        error is TlsException ||
        error is TimeoutException;
  }

  bool _canUseNativeSend(SendPeer peer) {
    final bridge = nativeData;
    return bridge != null &&
        bridge.supportsNativeSend &&
        peer.fingerprint != null &&
        peer.fingerprint!.length == 64;
  }

  int _nativeTransferSeq = 0;
  final _nativeProgressListeners = <String, void Function(int bytes)>{};

  void _ensureNativeProgressHook(NativeDataBridge bridge) {
    bridge.onSendProgress ??= (transferId, fileId, bytesDelta) {
      _nativeProgressListeners[transferId]?.call(bytesDelta);
    };
  }

  Future<void> _sendViaNative({
    required SendPeer peer,
    required SendSession session,
    required SendFile file,
    required String token,
    required int offset,
    required int length,
    required bool sendOffsetParam,
    required void Function(int bytes) onBytes,
    bool Function()? isCancelled,
  }) async {
    final bridge = nativeData!;
    _ensureNativeProgressHook(bridge);
    final transferId = '${session.sessionId}|${file.id}|${++_nativeTransferSeq}';
    _nativeProgressListeners[transferId] = onBytes;
    Timer? cancelPoller;
    if (isCancelled != null) {
      cancelPoller = Timer.periodic(const Duration(milliseconds: 60), (_) {
        if (isCancelled()) {
          unawaited(bridge.cancelSend(transferId).catchError((_) {}));
          cancelPoller?.cancel();
        }
      });
    }
    try {
      if (isCancelled?.call() ?? false) {
        throw const SendException('Cancelled');
      }
      final status = await bridge.uploadSlice(
        transferId: transferId,
        host: peer.address.address,
        port: peer.port,
        expectedFingerprint: peer.fingerprint!,
        sessionId: session.sessionId,
        fileId: file.id,
        token: token,
        source: file.sourcePath,
        offset: offset,
        length: length,
        sendOffsetParam: sendOffsetParam,
      );
      if (status == 200) return;
      if (status == -1 || (isCancelled?.call() ?? false)) {
        throw const SendException('Cancelled');
      }
      if (status == -3) {
        throw const HandshakeException('Certificate fingerprint mismatch');
      }
      if (status < 0) {
        throw const SocketException('Native upload transport error');
      }
      throw SendException(
        sendOffsetParam ? 'Chunk failed' : 'Upload failed',
        statusCode: status,
      );
    } finally {
      cancelPoller?.cancel();
      _nativeProgressListeners.remove(transferId);
    }
  }

  Future<void> _sendChunk(
    HttpClient client,
    SendPeer peer,
    SendSession session,
    SendFile file,
    String token,
    int start,
    int end,
    void Function(int bytes) onBytes,
    bool Function()? isCancelled,
  ) async {
    if (_canUseNativeSend(peer)) {
      return _sendViaNative(
        peer: peer,
        session: session,
        file: file,
        token: token,
        offset: start,
        length: end - start,
        sendOffsetParam: true,
        onBytes: onBytes,
        isCancelled: isCancelled,
      );
    }
    if (file.isContentUri) {
      throw const SendException('Content URI requires native Android sender');
    }
    final request = await client
        .postUrl(
          _uri(peer, '/upload', {
            'sessionId': session.sessionId,
            'fileId': file.id,
            'token': token,
            'offset': '$start',
          }),
        )
        .timeout(requestTimeout);
    request.headers
      ..contentType = ContentType.binary
      ..contentLength = end - start;
    Timer? watchdog;
    void bumpWatchdog() {
      watchdog?.cancel();
      watchdog = Timer(
        requestTimeout,
        () => request.abort(TimeoutException('Chunk upload stalled', requestTimeout)),
      );
    }

    bumpWatchdog();
    try {
      await request.addStream(
        file.file.openRead(start, end).map((data) {
          if (isCancelled?.call() ?? false) {
            throw const SendException('Cancelled');
          }
          bumpWatchdog();
          onBytes(data.length);
          return data;
        }),
      );
    } finally {
      watchdog?.cancel();
    }
    final response = await request.close().timeout(requestTimeout);
    await response.drain<void>().timeout(requestTimeout);
    if (response.statusCode != 200) {
      throw SendException('Chunk failed', statusCode: response.statusCode);
    }
  }

  Future<RangeSet> _receivedRanges(
    SendSession session,
    SendFile file,
    String token,
    HttpClient client,
  ) async {
    final request = await client
        .getUrl(
          _uri(session.target, '/zajel/progress', {
            'sessionId': session.sessionId,
            'fileId': file.id,
            'token': token,
          }),
        )
        .timeout(requestTimeout);
    final response = await request.close().timeout(requestTimeout);
    final body = await utf8.decodeStream(response).timeout(requestTimeout);
    if (response.statusCode != 200) return RangeSet();
    final json = jsonDecode(body) as Map<String, dynamic>;
    return RangeSet.fromJson(json['ranges'] as List<dynamic>, maxSize: file.size);
  }

  /// When each device last answered that it hosts no hotspot.
  final _noHotspot = <String, DateTime>{};

  /// Kept short on purpose: the usual advice after a slow send is "ask the
  /// other person to tap Receive, then send again", and that second send must
  /// find the hotspot.
  Duration noHotspotMemory = const Duration(seconds: 5);

  /// Asks a Zajel receiver on the shared Wi-Fi for the pairing code of the
  /// hotspot it is hosting. Null when it hosts none, is not Zajel, or does not
  /// answer in time: the caller then simply stays on the Wi-Fi.
  Future<String?> requestDirectCode({
    required InternetAddress address,
    required int port,
    required String expectedFingerprint,
    Duration timeout = const Duration(seconds: 3),
  }) async {
    // A device that just said it hosts no hotspot is not asked again for a
    // while: the question costs a TLS connection before every send.
    final known = _noHotspot[expectedFingerprint];
    if (known != null && DateTime.now().difference(known) < noHotspotMemory) return null;

    final peer = SendPeer(address, port, expectedFingerprint);
    final client = _newClient(peer)..connectionTimeout = timeout;
    try {
      final request = await client.getUrl(_uri(peer, '/zajel/direct', const {})).timeout(timeout);
      final response = await request.close().timeout(timeout);
      final body = await utf8.decodeStream(response).timeout(timeout);
      if (response.statusCode != 200) {
        // A clear "no" (not a timeout, which may just be a slow network).
        _noHotspot[expectedFingerprint] = DateTime.now();
        return null;
      }
      _noHotspot.remove(expectedFingerprint);
      final decoded = jsonDecode(body);
      final code = decoded is Map ? decoded['code'] : null;
      return code is String ? code : null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// Sends [bytes] of zeros to the peer's speed-test endpoint and times it.
  /// Nothing is written to disk on either side. Needs a Zajel peer.
  Future<BenchmarkResult> benchmark({
    required InternetAddress address,
    required int port,
    required String expectedFingerprint,
    int bytes = 256 * 1024 * 1024,
  }) async {
    final peer = SendPeer(address, port, expectedFingerprint);
    final client = _newClient(peer);
    try {
      final watch = Stopwatch()..start();
      final request = await client.postUrl(
        _uri(peer, '/zajel/benchmark', const {}),
      );
      request.headers
        ..contentType = ContentType.binary
        ..contentLength = bytes;
      // The first flush completes the TLS handshake and sends the headers.
      await request.flush();
      final connectMs = watch.elapsedMilliseconds;

      final block = Uint8List(1 << 20);
      watch
        ..reset()
        ..start();
      var remaining = bytes;
      while (remaining > 0) {
        final n = remaining < block.length ? remaining : block.length;
        request.add(n == block.length ? block : Uint8List.sublistView(block, 0, n));
        remaining -= n;
        // Respect back-pressure so the whole payload is never queued in memory.
        await request.flush();
      }
      final response = await request.close();
      await response.drain<void>();
      watch.stop();
      if (response.statusCode != 200) {
        throw SendException('Benchmark failed', statusCode: response.statusCode);
      }
      return BenchmarkResult(
        bytes: bytes,
        connectMs: connectMs,
        transferMs: watch.elapsedMilliseconds,
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<void> cancel(SendSession session) async {
    if (session.sessionId.isEmpty) return;
    await _post(
      session.target,
      '/cancel',
      query: {'sessionId': session.sessionId},
    );
  }

  Future<void> _uploadOne(
    SendSession session,
    SendFile file,
    String token,
    HttpClient client,
    void Function(String fileId, int sent)? onProgress,
    bool Function()? isCancelled,
  ) async {
    if (_canUseNativeSend(session.target)) {
      var sent = 0;
      return _sendViaNative(
        peer: session.target,
        session: session,
        file: file,
        token: token,
        offset: 0,
        length: file.size,
        sendOffsetParam: false,
        onBytes: (n) {
          sent += n;
          onProgress?.call(file.id, sent);
        },
        isCancelled: isCancelled,
      );
    }
    if (file.isContentUri) {
      throw const SendException('Content URI requires native Android sender');
    }
    final uri = _uri(session.target, '/upload', {
      'sessionId': session.sessionId,
      'fileId': file.id,
      'token': token,
    });
    final request = await client.postUrl(uri).timeout(requestTimeout);
    request.headers
      ..contentType = ContentType.binary
      ..contentLength = file.size;
    var sent = 0;
    Timer? watchdog;
    void bumpWatchdog() {
      watchdog?.cancel();
      watchdog = Timer(
        requestTimeout,
        () => request.abort(TimeoutException('Upload stalled', requestTimeout)),
      );
    }

    bumpWatchdog();
    try {
      await request.addStream(
        file.file.openRead().map((chunk) {
          if (isCancelled?.call() ?? false) {
            throw const SendException('Cancelled');
          }
          bumpWatchdog();
          sent += chunk.length;
          onProgress?.call(file.id, sent);
          return chunk;
        }),
      );
    } finally {
      watchdog?.cancel();
    }
    final response = await request.close().timeout(requestTimeout);
    await response.drain<void>().timeout(requestTimeout);
    if (response.statusCode != 200) {
      throw SendException('Upload failed', statusCode: response.statusCode);
    }
  }

  Future<_Response> _post(
    SendPeer peer,
    String route, {
    Map<String, String> query = const {},
    String? body,
    Map<String, String> headers = const {},
    Duration? timeout,
  }) async {
    final limit = timeout ?? requestTimeout;
    final client = _newClient(peer);
    try {
      final request = await client.postUrl(_uri(peer, route, query)).timeout(limit);
      headers.forEach(request.headers.set);
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.write(body);
      }
      final response = await request.close().timeout(limit);
      final text = await utf8.decodeStream(response).timeout(limit);
      return _Response(
        response.statusCode,
        text,
        response.headers.value(zajelExtensionHeader),
        response.headers.value(zajelDataPortHeader),
        response.headers.value(zajelTarTokenHeader),
        response.headers.value(zajelResumeHeader),
      );
    } finally {
      client.close(force: true);
    }
  }

  Uri _uri(SendPeer peer, String route, Map<String, String> query) => Uri(
    scheme: 'https',
    host: peer.address.address,
    port: peer.port,
    path: '$localSendApiPrefix$route',
    queryParameters: query.isEmpty ? null : query,
  );

  HttpClient _newClient(SendPeer peer) {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10)
      ..badCertificateCallback = (cert, host, port) {
        // Peers use self-signed certificates, so identity is the fingerprint.
        // An unknown fingerprint is refused: no trust-on-first-use.
        final seen = DeviceIdentity.fingerprintOfDer(cert.der);
        final expected = peer.fingerprint;
        return expected != null && expected.toLowerCase() == seen;
      };
    return client;
  }

  void _expect(_Response response, int status) {
    if (response.status != status) {
      throw SendException(
        _messageOf(response.body) ?? 'Unexpected response',
        statusCode: response.status,
      );
    }
  }

  String? _messageOf(String body) {
    try {
      final decoded = jsonDecode(body);
      return decoded is Map ? decoded['message'] as String? : null;
    } catch (_) {
      return null;
    }
  }
}

class _FileChunkState {
  _FileChunkState({
    required this.file,
    required this.token,
    required this.sent,
    required this.remainingChunks,
  });

  final SendFile file;
  final String token;
  int sent;
  int remainingChunks;
}

class _ChunkTask {
  const _ChunkTask({
    required this.state,
    required this.start,
    required this.end,
  });

  final _FileChunkState state;
  final int start;
  final int end;
}

class _Response {
  const _Response(
    this.status,
    this.body,
    this.extension,
    this.dataPort,
    this.tarToken,
    this.resumable,
  );
  final int status;
  final String body;
  final String? extension;
  final String? dataPort;
  final String? tarToken;
  final String? resumable;
}

/// SHA-256 of a file, streamed (used by tests and optional pre-hashing).
Future<String> sha256OfFile(File file) async =>
    (await sha256.bind(file.openRead()).first).toString();
