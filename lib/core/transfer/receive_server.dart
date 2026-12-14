import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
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

/// What the receiver sees when a sender asks to upload files.
class IncomingTransfer {
  const IncomingTransfer({
    required this.sender,
    required this.senderAddress,
    required this.files,
  });

  final DeviceInfo sender;
  final InternetAddress senderAddress;
  final Map<String, FileMetadata> files;

  int get totalBytes => files.values.fold(0, (sum, f) => sum + f.size);
}

/// Returns the ids of the files the user accepts, or null to decline.
typedef IncomingDecision =
    Future<Set<String>?> Function(IncomingTransfer transfer);

sealed class ReceiveEvent {
  const ReceiveEvent(this.sessionId);
  final String sessionId;
}

class SessionStarted extends ReceiveEvent {
  const SessionStarted(super.sessionId, this.transfer);
  final IncomingTransfer transfer;
}

class FileProgress extends ReceiveEvent {
  const FileProgress(super.sessionId, this.fileId, this.received, this.total);
  final String fileId;
  final int received;
  final int total;
}

class FileReceived extends ReceiveEvent {
  const FileReceived(super.sessionId, this.fileId, this.path);
  final String fileId;
  final String path;
}

class SessionEnded extends ReceiveEvent {
  const SessionEnded(super.sessionId, {required this.cancelled});
  final bool cancelled;
}

class _AcceptedFile {
  _AcceptedFile(this.meta, this.token);

  final FileMetadata meta;
  final String token;
  bool done = false;
  String? partPath;

  /// When Android 10+ direct MediaStore receive is active (AUDIT.md, B3),
  /// holds the pending `content://` URI written directly by `NativeDataServer`.
  String? publicUri;

  /// True when this file adopted a parked partial file from an earlier
  /// interrupted session (AUDIT.md, A8), so `_allocate` must not truncate it.
  bool adoptedPartial = false;

  // Chunked (Zajel-to-Zajel) uploads only.
  final received = RangeSet();
  Future<File>? allocation;
  File? destination;
  int liveBytes = 0;
  bool finishing = false;

  /// One whole-file upload of this file at a time (a resume waits for the
  /// earlier attempt). Other files of the session are not held up.
  final wholeGate = _Gate();

  /// When the last byte of a whole-file upload of this file arrived, and how
  /// many such uploads are running (more than one after a stalled attempt).
  DateTime lastWholeData = DateTime.now();
  int wholeRunning = 0;

  /// Bumped when a stalled attempt is left behind, so the next attempt writes
  /// a part file of its own (Windows cannot reopen a file another handle holds).
  int partGeneration = 0;

  /// The native data server has written to this file.
  bool nativeTouched = false;

  /// Bytes the native server holds of chunks that are still arriving.
  int nativeLiveBytes = 0;

  /// When the last progress event for this file went out (see [_progressDue]).
  int lastProgressMs = 0;

  RandomAccessFile? _handle;
  Future<void> _writeQueue = Future.value();

  void attachHandle(RandomAccessFile handle) => _handle = handle;

  /// Writes [data] at [position]. Every chunk of the file shares one handle, so
  /// each seek-and-write pair runs alone; otherwise two chunks arriving at the
  /// same time would move each other's position.
  Future<void> writeAt(int position, List<int> data) {
    final turn = _writeQueue.then((_) async {
      final handle = _handle;
      if (handle == null) throw const _HttpError(500, 'File is closed');
      await handle.setPosition(position);
      await handle.writeFrom(data);
    });
    _writeQueue = turn.then((_) {}, onError: (_) {});
    return turn;
  }

  /// Flushes pending writes and closes the file.
  Future<void> closeHandle() async {
    await _writeQueue;
    final handle = _handle;
    _handle = null;
    if (handle != null) {
      await handle.flush();
      await handle.close();
    }
  }
}

/// Runs one body at a time, in arrival order. A failed body frees the gate too.
///
/// With [abandoned], a waiting body also starts once that says the running one
/// is dead (its sender went silent without closing the connection), so a
/// vanished sender cannot block a resume forever.
class _Gate {
  Future<void> _last = Future.value();

  Future<T> run<T>(Future<T> Function() body, {bool Function()? abandoned}) {
    final turn = _waitFor(_last, abandoned).then((_) => body());
    _last = turn.then((_) {}, onError: (_) {});
    return turn;
  }

  static Future<void> _waitFor(Future<void> previous, bool Function()? abandoned) async {
    if (abandoned == null) return previous;
    var done = false;
    unawaited(previous.whenComplete(() => done = true));
    while (!done && !abandoned()) {
      await Future.any([previous, Future<void>.delayed(const Duration(milliseconds: 250))]);
    }
  }
}

class _Session {
  _Session(this.id, this.transfer, this.files, this.tarToken);

  final String id;
  final IncomingTransfer transfer;
  final Map<String, _AcceptedFile> files;

  /// Authorizes the tar upload of small files for this session.
  final String tarToken;

  /// One tar archive at a time: a resumed archive waits for the previous one,
  /// so it never opens a part file the earlier request is still writing.
  final tarGate = _Gate();

  bool get finished => files.values.every((f) => f.done);
}

/// HTTPS server implementing the receiving side of LocalSend v2:
/// `/register`, `/info`, `/prepare-upload`, `/upload`, `/cancel`.
class ReceiveServer {
  ReceiveServer({
    required this.identity,
    required this.device,
    required this.downloadDirectory,
    required this.onIncoming,
    this.onDeviceRegistered,
    this.pin,
    this.enableChunking = true,
    this.doubleSpaceForPublish = false,
    this.sessionIdleTimeout = const Duration(minutes: 2),
    this.stallTimeout = const Duration(seconds: 30),
    this.takeoverAfter = const Duration(seconds: 10),
    this.resumeExpiry = const Duration(hours: 24),
    this.nativeData,
    this.preparePublicFile,
    this.finishPublicFile,
    this.onError,
    this.onNote,
    this.freeSpace,
  });

  final DeviceIdentity identity;
  final DeviceInfo device;
  final Directory downloadDirectory;
  final IncomingDecision onIncoming;
  final void Function(DeviceInfo device, InternetAddress address)?
  onDeviceRegistered;

  /// When set, `prepare-upload` requires `?pin=`.
  final String? pin;

  /// Offers the Zajel chunked-upload extension to Zajel senders. Turn off to
  /// behave exactly like a stock LocalSend receiver.
  final bool enableChunking;

  /// On Android 10+ finished files are copied into MediaStore before the
  /// private copy is deleted, so free space must hold the batch plus the
  /// largest file being copied.
  final bool doubleSpaceForPublish;

  /// Android only: the Kotlin data server that writes chunks to disk.
  final NativeDataBridge? nativeData;

  /// Android 10+: creates a pending MediaStore entry (`IS_PENDING = 1`) so
  /// [nativeData] writes chunks directly to public storage with zero copy
  /// (AUDIT.md, B3). Returns a `content://` URI or null to use local `.zajel-part`.
  final Future<String?> Function(
    String displayName,
    String mimeType,
    int? lastModifiedMs,
  )? preparePublicFile;

  /// Android 10+: finalizes (`keep = true`) or deletes (`keep = false`) a
  /// pending MediaStore entry created by [preparePublicFile].
  final Future<bool> Function(String uri, bool keep)? finishPublicFile;

  /// Called with unexpected errors (not the expected 4xx answers), for logging.
  final void Function(Object error, StackTrace stack)? onError;

  /// Free bytes where received files are stored, or null when unknown. A
  /// transfer larger than that is refused up front instead of failing halfway.
  final Future<int?> Function()? freeSpace;

  /// Plain-text notes about the session (who ended it, which data path), for the log.
  final void Function(String note)? onNote;
  int? _dataPort;

  /// A session with no traffic for this long is dropped, so a sender that
  /// vanishes cannot keep the receiver busy (and the phone awake) forever.
  final Duration sessionIdleTimeout;

  /// How long a whole-file upload may go without data before a resume of the
  /// same file stops waiting for it (its sender is taken to have vanished).
  final Duration stallTimeout;

  /// A sender whose own earlier session has been silent this long may start a
  /// new one in its place, instead of being told "busy" until the idle timeout.
  final Duration takeoverAfter;

  /// How long partial files parked after a dropped connection are kept for
  /// cross-session resume before automatic cleanup (AUDIT.md, A8).
  final Duration resumeExpiry;
  Timer? _idleTimer;
  DateTime _lastActivity = DateTime.now();

  static const maxPinAttempts = 5;
  static const pinLockout = Duration(seconds: 60);

  final _events = StreamController<ReceiveEvent>.broadcast();
  final _random = Random.secure();
  final _pinFailures = <String, List<DateTime>>{};
  HttpServer? _server;
  _Session? _session;

  /// The session that finished last, kept for [finishedLinger]. A sender that
  /// missed the answer to its final request asks again; it must hear "done",
  /// not a refusal that its screen would show as "declined".
  _Session? _finished;
  DateTime? _finishedAt;
  static const finishedLinger = Duration(seconds: 60);
  ({String token, String pin})? _pairing;

  /// The pairing code of the hotspot this device hosts right now, or null. Set
  /// while the QR screen is open. See [zajelDirectRoute].
  String? directCode;

  Stream<ReceiveEvent> get events => _events.stream;

  /// How many plain uploads and tar uploads were served. For tests and the
  /// benchmark, to see which route a transfer used.
  int plainUploadRequests = 0;
  int tarUploadRequests = 0;
  int get port => _server!.port;

  Future<void> start({
    int port = localSendDefaultPort,
    InternetAddress? address,
  }) async {
    final server = await HttpServer.bindSecure(
      address ?? InternetAddress.anyIPv4,
      port,
      identity.toSecurityContext(),
      shared: true,
    );
    _server = server;
    // A connection that breaks during the TLS handshake arrives here as an
    // error. It concerns that one connection only.
    server.listen(_handle, onError: (Object _) {});
    unawaited(_pruneExpiredResumeFiles());

    final bridge = nativeData;
    if (bridge != null && enableChunking) {
      try {
        _dataPort = await bridge.start(identity);
        bridge.onChunk = _onNativeChunk;
        bridge.onProgress = _onNativeProgress;
      } catch (_) {
        // No native server: chunks simply go through Dart.
        _dataPort = null;
      }
    }
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
    await _abortSession(cancelled: true);
    try {
      await nativeData?.stop();
    } catch (_) {}
    _dataPort = null;
  }

  /// Handles one request. The server calls this for its own socket; the web
  /// share server calls it for the upload routes it forwards.
  Future<void> handleRequest(HttpRequest request) => _handle(request);

  Future<void> _handle(HttpRequest request) async {
    try {
      final path = request.uri.path;
      switch ((request.method, path)) {
        case ('GET', '$localSendApiPrefix/info'):
          await _json(request, 200, device.toInfoJson());
        case ('POST', '$localSendApiPrefix/register'):
          await _register(request);
        case ('POST', '$localSendApiPrefix/prepare-upload'):
          await _prepareUpload(request);
        case ('POST', '$localSendApiPrefix/upload'):
          await _upload(request);
        case ('POST', '$localSendApiPrefix/cancel'):
          await _cancel(request);
        case ('GET', zajelProgressRoute) when enableChunking:
          await _progress(request);
        case ('POST', zajelBenchmarkRoute) when enableChunking:
          await _benchmark(request);
        case ('GET', zajelDirectRoute) when enableChunking:
          await _direct(request);
        case ('POST', zajelTarRoute) when enableChunking:
          await _uploadTar(request);
        case ('GET', zajelTarStatusRoute) when enableChunking:
          await _tarStatus(request);
        default:
          await _empty(request, 404);
      }
    } on _HttpError catch (e) {
      await _empty(request, e.status, message: e.message);
    } on FormatException {
      await _empty(request, 400, message: 'Invalid body');
    } on TarFormatException catch (e) {
      await _empty(request, 400, message: e.toString());
    } on UnsafeFileNameException catch (e) {
      await _empty(request, 400, message: e.toString());
    } catch (e, stack) {
      onError?.call(e, stack);
      try {
        await _empty(request, 500);
      } catch (_) {
        // Connection already gone.
      }
    }
  }

  Future<void> _register(HttpRequest request) async {
    final body = await _readJson(request);
    final peer = DeviceInfo.fromJson(body);
    if (peer.fingerprint != device.fingerprint) {
      onDeviceRegistered?.call(peer, request.connectionInfo!.remoteAddress);
    }
    await _json(request, 200, device.toInfoJson());
  }

  Future<void> _prepareUpload(HttpRequest request) async {
    final ip = request.connectionInfo!.remoteAddress;
    _checkPin(request, ip);

    final body = PrepareUploadRequest.fromJson(await _readJson(request));
    if (body.files.isEmpty) {
      await _empty(request, 204);
      return;
    }
    // A file whose name is not safe is left out (it gets no token, as if the
    // user had not accepted it); the rest of the batch goes ahead. Only when
    // nothing is left is the whole request refused.
    final offered = <String, FileMetadata>{};
    UnsafeFileNameException? unsafe;
    for (final entry in body.files.entries) {
      if (entry.value.size < 0) throw const FormatException('negative size');
      try {
        sanitizeReceivedFileName(entry.value.fileName);
        offered[entry.key] = entry.value;
      } on UnsafeFileNameException catch (e) {
        unsafe = e;
      }
    }
    if (offered.isEmpty) throw unsafe!;
    if (offered.length < body.files.length) {
      onNote?.call('${body.files.length - offered.length} file(s) left out: unsafe name');
    }
    await _refuseIfBusy(body.info, ip);

    final free = await freeSpace?.call();
    final needed = offered.values.fold<int>(0, (sum, f) => sum + f.size);
    final directPublic =
        preparePublicFile != null && finishPublicFile != null && _dataPort != null;
    final largestCopy = offered.values
        .where((f) => !directPublic || f.size < _minNativeChunkFileSize || f.sha256 != null)
        .fold<int>(0, (m, f) => f.size > m ? f.size : m);
    final requiredSpace = doubleSpaceForPublish ? needed + largestCopy : needed;
    if (free != null && requiredSpace > free) {
      onNote?.call('refused: $requiredSpace bytes required ($needed offered), $free free');
      throw const _HttpError(507, 'Not enough storage space');
    }

    final transfer = IncomingTransfer(
      sender: body.info,
      senderAddress: ip,
      files: offered,
    );
    final accepted = await onIncoming(transfer);
    if (accepted == null || accepted.isEmpty) {
      throw const _HttpError(403, 'Rejected');
    }
    // The dialog is async; another sender may have claimed the slot meanwhile.
    await _refuseIfBusy(body.info, ip);

    final session = _Session(
      _randomToken(),
      transfer,
      {
        for (final id in accepted)
          if (offered.containsKey(id))
            id: _AcceptedFile(offered[id]!, _randomToken()),
      },
      _randomToken(),
    );
    _session = session;
    _madeFolders.clear();
    _claimedNames.clear();
    _pairing = null; // a pairing code works once
    _touch();
    _events.add(SessionStarted(session.id, transfer));
    final prepareWatch = Stopwatch()..start();

    // Only a Zajel sender asks for the extension, and only then do we answer.
    final extensions =
        enableChunking &&
        request.headers.value(zajelExtensionHeader) == zajelExtensionVersion;

    // Cross-session resume (AUDIT.md, A8): adopt any fresh (< 24h) partial file
    // parked from an earlier dropped session by this same sender fingerprint.
    final resumableIds = <String>[];
    if (extensions && body.info.fingerprint.isNotEmpty) {
      for (final entry in session.files.entries) {
        if (await _adoptParkedPartial(body.info.fingerprint, entry.value)) {
          resumableIds.add(entry.key);
        }
      }
    }

    // With a native data server, each file gets its part file now and the
    // server is told who may write to it.
    final dataPort = extensions ? _dataPort : null;
    onNote?.call(
      'session started: zajel extensions=$extensions, native data port=${dataPort != null}, '
      'files=${session.files.length}, resumable=${resumableIds.length}',
    );
    if (dataPort != null) {
      try {
        for (final entry in session.files.entries) {
          // Small files (< 256 KB) never use chunked native upload (they travel
          // via tar or whole-file upload), so skip reserving and registering
          // them upfront to avoid thousands of Pigeon round-trips on large photo batches.
          if (entry.value.meta.size < _minNativeChunkFileSize) continue;
          String targetPath;
          // On Android 10+, write directly into a pending MediaStore entry
          // (zero double-write — AUDIT.md, B3) unless a sha256 readback is
          // required or a local partial file was already adopted for resume.
          String? publicUri;
          if (!entry.value.adoptedPartial &&
              preparePublicFile != null &&
              finishPublicFile != null &&
              entry.value.meta.sha256 == null) {
            final safeName = sanitizeReceivedFileName(entry.value.meta.fileName);
            final mime = lookupMimeType(safeName) ?? entry.value.meta.fileType;
            try {
              publicUri = await preparePublicFile!(
                safeName,
                mime,
                entry.value.meta.modified?.millisecondsSinceEpoch,
              );
            } catch (_) {
              publicUri = null;
            }
          }
          if (publicUri != null) {
            entry.value.publicUri = publicUri;
            targetPath = publicUri;
          } else {
            final part = await _reserve(entry.value);
            targetPath = part.path;
          }
          await nativeData!.register(
            sessionId: session.id,
            fileId: entry.key,
            token: entry.value.token,
            path: targetPath,
            size: entry.value.meta.size,
            senderAddress: ip.address,
          );
        }
      } catch (_) {
        await _abortSession(cancelled: true);
        rethrow;
      }
    }

    // If the sender seems to hang before the first byte, this shows whether the
    // time went into creating the part files.
    onNote?.call('prepare-upload ready after ${prepareWatch.elapsedMilliseconds} ms');
    try {
      await _json(
        request,
        200,
        PrepareUploadResponse(
          sessionId: session.id,
          files: {for (final e in session.files.entries) e.key: e.value.token},
        ).toJson(),
        headers: {
          if (extensions) zajelExtensionHeader: zajelExtensionVersion,
          zajelDataPortHeader: ?(dataPort == null ? null : '$dataPort'),
          if (extensions) zajelTarTokenHeader: session.tarToken,
          if (extensions && resumableIds.isNotEmpty)
            zajelResumeHeader: resumableIds.join(','),
        },
      );
    } catch (_) {
      // The sender left before it got the answer (its network dropped), so it
      // can never upload. Free the slot now: otherwise its next try is refused
      // with 409 "Blocked by another session" until the idle timeout.
      onNote?.call('session ended: the sender did not get the answer');
      await _abortSession(cancelled: true);
      rethrow;
    }
  }

  /// One session at a time. A second sender is told the receiver is busy (409).
  /// The same sender coming back is different: its earlier transfer broke
  /// without a cancel (the app was closed, the network dropped) and it is now
  /// trying again. If that old session has been silent for [takeoverAfter], it
  /// is dropped and the new request goes ahead, instead of failing for the two
  /// minutes of the idle timeout.
  Future<void> _refuseIfBusy(DeviceInfo sender, InternetAddress ip) async {
    final current = _session;
    if (current == null) return;
    final sameSender =
        current.transfer.senderAddress == ip ||
        (sender.fingerprint.isNotEmpty && sender.fingerprint == current.transfer.sender.fingerprint);
    if (sameSender && DateTime.now().difference(_lastActivity) >= takeoverAfter) {
      onNote?.call('session ended: its sender started a new one');
      await _abortSession(cancelled: true, preservePartial: true);
      return;
    }
    throw const _HttpError(409, 'Blocked by another session');
  }

  /// Progress on the Dart receive paths is reported at most ten times a second
  /// per file. A socket delivers thousands of small reads per second, and
  /// every event makes the screen rebuild its file list. The event that
  /// completes a file always goes out.
  bool _progressDue(_AcceptedFile file, int received) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (received < file.meta.size && now - file.lastProgressMs < 100) return false;
    file.lastProgressMs = now;
    return true;
  }

  /// Checks `sessionId`, `fileId` and `token` against the active session and
  /// that the caller is the sender's address.
  (_Session, _AcceptedFile, String) _authorize(HttpRequest request) {
    final query = request.uri.queryParameters;
    final sessionId = query['sessionId'];
    final fileId = query['fileId'];
    final token = query['token'];
    if (sessionId == null || fileId == null || token == null) {
      throw const _HttpError(400, 'Missing parameters');
    }
    final session = _sessionFor(sessionId);
    final file = session?.files[fileId];
    if (session == null ||
        file == null ||
        !_constantTimeEquals(file.token, token) ||
        request.connectionInfo!.remoteAddress != session.transfer.senderAddress) {
      throw const _HttpError(403, 'Invalid token or IP address');
    }
    return (session, file, fileId);
  }

  /// The active session with this id, or the one that just finished.
  _Session? _sessionFor(String? sessionId) {
    final active = _session;
    if (active != null && active.id == sessionId) return active;
    final finished = _finished;
    final at = _finishedAt;
    if (finished != null &&
        at != null &&
        finished.id == sessionId &&
        DateTime.now().difference(at) < finishedLinger) {
      return finished;
    }
    return null;
  }

  /// Answers a repeated upload of a file that is already complete: the body is
  /// read and dropped, and the sender is told it worked.
  Future<void> _alreadyReceived(HttpRequest request) async {
    await request.drain<void>();
    await _empty(request, 200);
  }

  Future<void> _upload(HttpRequest request) async {
    final (session, file, fileId) = _authorize(request);
    if (file.done) return _alreadyReceived(request);
    plainUploadRequests++;

    if (enableChunking && request.uri.queryParameters.containsKey('offset')) {
      await _uploadChunk(request, session, file, fileId);
      return;
    }

    // A resume is a separate request for the same file; it waits until the
    // previous attempt is done with the part file.
    await file.wholeGate.run(abandoned: () => DateTime.now().difference(file.lastWholeData) > stallTimeout, () async {
      if (file.wholeRunning > 0 && !file.done) {
        // The earlier attempt went silent and is left behind.
        file.partPath = null;
        file.partGeneration++;
      }
      file.lastWholeData = DateTime.now();
      if (file.done) {
        // The earlier attempt finished the file while this one waited: the
        // sender only missed the answer. Say OK, and do not save a second copy.
        return _alreadyReceived(request);
      }
      file.wholeRunning++;
      try {
        await _uploadWhole(request, session, file, fileId);
      } finally {
        file.wholeRunning--;
      }
    });
  }

  Future<void> _uploadWhole(
    HttpRequest request,
    _Session session,
    _AcceptedFile file,
    String fileId,
  ) async {
    if (request.contentLength >= 0 && request.contentLength != file.meta.size) {
      throw const _HttpError(400, 'Size mismatch');
    }
    final part = await _reserve(file);
    final destination = file.destination!;

    // Stream to disk and hash on the fly; the file is never held in memory.
    // Hashed only when the sender gave a checksum to compare with: hashing
    // every byte for nothing slows the transfer down.
    final digestSink = _DigestCollector();
    final hasher = file.meta.sha256 == null ? null : sha256.startChunkedConversion(digestSink);
    var received = 0;
    final raf = await part.open(mode: FileMode.write);
    var closed = false;
    Future<void> closeRaf() async {
      if (closed) return;
      closed = true;
      await raf.close();
    }

    try {
      await for (final chunk in request) {
        file.lastWholeData = DateTime.now();
        received += chunk.length;
        if (received > file.meta.size) {
          throw const _HttpError(400, 'Size mismatch');
        }
        hasher?.add(chunk);
        await raf.writeFrom(chunk);
        _touch();
        if (_progressDue(file, received)) {
          _events.add(FileProgress(session.id, fileId, received, file.meta.size));
        }
      }
      await raf.flush();
      await closeRaf();
    } catch (_) {
      await closeRaf().catchError((_) {});
      await _deleteQuietly(part);
      rethrow;
    }
    hasher?.close();

    if (!identical(_session, session)) {
      // The transfer was cancelled while this file was arriving: do not save it.
      await _deleteQuietly(part);
      throw const _HttpError(403, 'Session ended');
    }
    if (received != file.meta.size) {
      await _deleteQuietly(part);
      throw const _HttpError(400, 'Size mismatch');
    }
    final expected = file.meta.sha256;
    if (expected != null &&
        expected.toLowerCase() != digestSink.digest.toString()) {
      await _deleteQuietly(part);
      throw const _HttpError(422, 'Checksum mismatch');
    }

    await part.rename(destination.path);
    await _keepDate(destination.path, file.meta);
    file.done = true;
    file.partPath = null;
    _events.add(FileReceived(session.id, fileId, destination.path));
    await _empty(request, 200);
    _endSessionIfFinished(session);
  }

  /// One chunk of a file, at `?offset=`. Chunks may arrive in any order over
  /// several connections at once; each request writes through its own file
  /// handle so concurrent chunks cannot disturb each other's position.
  Future<void> _uploadChunk(
    HttpRequest request,
    _Session session,
    _AcceptedFile file,
    String fileId,
  ) async {
    final size = file.meta.size;
    final offset = int.tryParse(request.uri.queryParameters['offset'] ?? '');
    final length = request.contentLength;
    if (offset == null || offset < 0 || length <= 0 || offset + length > size) {
      throw const _HttpError(400, 'Bad range');
    }

    if (file.finishing) {
      throw const _HttpError(409, 'File is finishing');
    }
    await (file.allocation ??= _allocate(file));
    var written = 0;
    try {
      await for (final data in request) {
        if (!identical(_session, session)) {
          throw const _HttpError(403, 'Session ended');
        }
        if (written + data.length > length) {
          throw const _HttpError(400, 'Size mismatch');
        }
        await file.writeAt(offset + written, data);
        written += data.length;
        _touch();
        file.liveBytes += data.length;
        final soFar = file.received.covered + file.liveBytes;
        if (_progressDue(file, soFar)) {
          _events.add(FileProgress(session.id, fileId, soFar, size));
        }
      }
      if (written != length) throw const _HttpError(400, 'Size mismatch');
    } finally {
      file.liveBytes -= written;
    }

    if (!identical(_session, session)) {
      throw const _HttpError(403, 'Session ended');
    }
    await _commitChunk(session, file, fileId, offset, length);
    await _empty(request, 200);
    _endSessionIfFinished(session);
  }

  /// Records that `[offset, offset + length)` is on disk, and finishes the file
  /// when that was the last missing piece. Used for chunks written by Dart and
  /// for chunks written by the native data server.
  Future<void> _commitChunk(
    _Session session,
    _AcceptedFile file,
    String fileId,
    int offset,
    int length,
  ) async {
    // A retried chunk lands on the same bytes, so adding it twice is harmless.
    file.received.add(offset, offset + length);
    // This chunk moves from "still arriving" to "on disk"; what the other
    // connections have already written stays counted.
    if (file.nativeTouched) {
      file.nativeLiveBytes = file.nativeLiveBytes > length ? file.nativeLiveBytes - length : 0;
    }
    _events.add(
      FileProgress(
        session.id,
        fileId,
        (file.received.covered + file.nativeLiveBytes).clamp(0, file.meta.size),
        file.meta.size,
      ),
    );
    if (file.received.isComplete(file.meta.size) && !file.finishing) {
      file.finishing = true;
      await _finishChunked(session, file, fileId);
    }
  }

  /// Called by the native data server while a chunk is still arriving. Without
  /// it the receiver would see nothing until a whole 8 MB chunk is on disk, and
  /// on a slow link the idle timer would end the session in the meantime.
  void _onNativeProgress(String sessionId, String fileId, int liveBytes) {
    final session = _session;
    final file = session?.files[fileId];
    if (session == null || session.id != sessionId || file == null || file.done) return;
    // Bytes are flowing through the native server: Dart must not reopen (and so
    // truncate) the part file any more, see _allocate.
    file.nativeTouched = true;
    file.nativeLiveBytes = liveBytes;
    _touch();
    _events.add(
      FileProgress(
        session.id,
        fileId,
        (file.received.covered + liveBytes).clamp(0, file.meta.size),
        file.meta.size,
      ),
    );
  }

  /// Called by the native data server after each chunk it wrote. The returned
  /// status becomes the HTTP answer to the sender.
  Future<int> _onNativeChunk(
    String sessionId,
    String fileId,
    int offset,
    int length,
  ) async {
    try {
      final session = _session;
      final file = session?.files[fileId];
      if (session == null || session.id != sessionId || file == null) {
        return 403;
      }
      if (file.done) return 200;
      if (file.finishing) return 409;
      file.nativeTouched = true;
      _touch();
      await _commitChunk(session, file, fileId, offset, length);
      _endSessionIfFinished(session);
      return 200;
    } on _HttpError catch (e) {
      return e.status;
    } catch (_) {
      return 500;
    }
  }

  /// Decides where a file will land and where its `.zajel-part` file goes.
  /// Safe to call again: it returns the same file.
  ///
  /// The part file itself is not created here: whoever writes the first byte
  /// creates it. Creating and sizing a file for every item before answering
  /// `prepare-upload` delayed the start of a batch of thousands of photos by
  /// seconds, most of it for files that then arrive inside one archive.
  Future<File> _reserve(_AcceptedFile file) async {
    final existing = file.partPath;
    if (existing != null) return File(existing);

    final relative = sanitizeReceivedFileName(file.meta.fileName);
    // A resume after a stalled attempt keeps the name already chosen.
    final destination = file.destination ?? await _uniqueDestination(relative);
    final generation = file.partGeneration == 0 ? '' : '.${file.partGeneration}';
    final part = File('${destination.path}$generation.zajel-part');
    final folder = part.parent.path;
    if (_madeFolders.add(folder)) await part.parent.create(recursive: true);
    file.destination = destination;
    file.partPath = part.path;
    return part;
  }

  /// Folders already created, and names already promised, for this session.
  /// Two files of one batch may carry the same name; with no file on disk yet
  /// to show that a name is taken, the promise is kept here.
  final _madeFolders = <String>{};
  final _claimedNames = <String>{};
  final _nameGate = _Gate();

  /// Opens the part file for chunks that arrive through Dart. Opening
  /// truncates, so it is refused once the native server has written to the
  /// file; the sender only falls back to this route before any native chunk.
  Future<File> _allocate(_AcceptedFile file) async {
    if (file.nativeTouched) {
      throw const _HttpError(409, 'File is being received by the data server');
    }
    final part = await _reserve(file);
    if (file.adoptedPartial && await part.exists()) {
      // Preserve previously received ranges from cross-session resume (A8).
      final handle = await part.open(mode: FileMode.append);
      if (await handle.length() < file.meta.size) {
        await handle.truncate(file.meta.size);
      }
      file.attachHandle(handle);
      return part;
    }
    final handle = await part.open(mode: FileMode.write);
    await handle.truncate(file.meta.size);
    file.attachHandle(handle);
    return part;
  }

  Future<void> _finishChunked(
    _Session session,
    _AcceptedFile file,
    String fileId,
  ) async {
    final publicUri = file.publicUri;
    if (publicUri != null) {
      if (!identical(_session, session)) {
        file.finishing = false;
        throw const _HttpError(403, 'Session ended');
      }
      try {
        final finalized = await (finishPublicFile?.call(publicUri, true) ?? Future.value(false));
        if (!finalized || !identical(_session, session)) {
          throw const _HttpError(500, 'Could not finalize public file');
        }
        file.done = true;
        _events.add(FileReceived(session.id, fileId, publicUri));
        return;
      } catch (_) {
        file.finishing = false;
        rethrow;
      }
    }

    final partPath = file.partPath;
    if (partPath == null || !identical(_session, session)) {
      file.finishing = false;
      throw const _HttpError(403, 'Session ended');
    }
    final part = File(partPath);
    try {
      await file.closeHandle(); // Windows cannot rename or read an open file.
      if (!identical(_session, session)) {
        await _deleteQuietly(part);
        throw const _HttpError(403, 'Session ended');
      }
      final expected = file.meta.sha256;
      if (expected != null) {
        final digest = await sha256.bind(part.openRead()).first;
        if (expected.toLowerCase() != digest.toString()) {
          await _deleteQuietly(part);
          file.partPath = null;
          file.received.clear();
          throw const _HttpError(422, 'Checksum mismatch');
        }
      }
      if (!identical(_session, session)) {
        await _deleteQuietly(part);
        throw const _HttpError(403, 'Session ended');
      }
      await part.rename(file.destination!.path);
      await _keepDate(file.destination!.path, file.meta);
      file.done = true;
      file.partPath = null;
      _events.add(FileReceived(session.id, fileId, file.destination!.path));
    } catch (_) {
      file.finishing = false;
      rethrow;
    }
  }

  void _unregisterNative(String sessionId) {
    final bridge = nativeData;
    if (bridge == null) return;
    unawaited(bridge.unregisterSession(sessionId).catchError((_) {}));
  }

  void _endSessionIfFinished(_Session session) {
    if (identical(_session, session) && session.finished) {
      _finished = session;
      _finishedAt = DateTime.now();
      _session = null;
      _unregisterNative(session.id);
      _idleTimer?.cancel();
      _events.add(SessionEnded(session.id, cancelled: false));
    }
  }

  /// Restarts the idle clock; called on every sign of life from the sender.
  void _touch() {
    _lastActivity = DateTime.now();
    _idleTimer?.cancel();
    if (_session == null) return;
    _idleTimer = Timer(sessionIdleTimeout, () {
      onNote?.call('session ended: no data for ${sessionIdleTimeout.inSeconds} s');
      _abortSession(cancelled: true, preservePartial: true);
    });
  }

  /// Which byte ranges of a file have arrived, so a sender that lost its
  /// connection can skip them.
  Future<void> _progress(HttpRequest request) async {
    final (_, file, _) = _authorize(request);
    await _json(request, 200, {
      'size': file.meta.size,
      'done': file.done,
      'ranges': file.done ? [[0, file.meta.size]] : file.received.toJson(),
    });
  }

  _Session _authorizeTar(HttpRequest request, {bool allowFinished = false}) {
    final query = request.uri.queryParameters;
    final session = allowFinished ? _sessionFor(query['sessionId']) : _session;
    final token = query['token'];
    if (session == null ||
        query['sessionId'] != session.id ||
        token == null ||
        !_constantTimeEquals(token, session.tarToken) ||
        request.connectionInfo!.remoteAddress != session.transfer.senderAddress) {
      throw const _HttpError(403, 'Invalid token or IP address');
    }
    return session;
  }

  /// Which files of the session are already complete, so a sender that lost
  /// its connection mid-archive sends only the rest.
  Future<void> _tarStatus(HttpRequest request) async {
    final session = _authorizeTar(request, allowFinished: true);
    await _json(request, 200, {
      'done': [
        for (final e in session.files.entries)
          if (e.value.done) e.key,
      ],
    });
  }

  /// Many small files in one tar request. Entry names are file ids, never
  /// paths: each file lands at the destination this receiver chose for it, so
  /// an archive cannot write anywhere else. Files are finished one by one, so
  /// an interrupted archive keeps everything that completed.
  Future<void> _uploadTar(HttpRequest request) async {
    final session = _authorizeTar(request);
    tarUploadRequests++;
    // A resume re-sends the same archive; serialize whole-file uploads so it
    // cannot open a part file while the previous attempt is still writing it.
    await session.tarGate.run(() async {
      await TarReader(request).read((header, content) async {
        final file = session.files[header.name];
        if (file == null) throw const _HttpError(400, 'Unknown file in archive');
        if (file.done) throw const _HttpError(409, 'File already received');
        if (header.size != file.meta.size) {
          throw const _HttpError(400, 'Size mismatch');
        }

        final part = await _reserve(file);
        final digestSink = _DigestCollector();
        final hasher = file.meta.sha256 == null ? null : sha256.startChunkedConversion(digestSink);
        final sink = part.openWrite();
        var received = 0;
        try {
          while (true) {
            final piece = await content.read();
            if (piece == null) break;
            hasher?.add(piece);
            sink.add(piece);
            received += piece.length;
            _touch();
            if (_progressDue(file, received)) {
              _events.add(FileProgress(session.id, header.name, received, file.meta.size));
            }
          }
          await sink.close();
        } catch (_) {
          await sink.close().catchError((_) {});
          await _deleteQuietly(part);
          rethrow;
        }
        hasher?.close();

        if (!identical(_session, session)) {
          // Cancelled while the archive was arriving: do not save the file.
          await _deleteQuietly(part);
          throw const _HttpError(403, 'Session ended');
        }
        final expected = file.meta.sha256;
        if (received != file.meta.size ||
            (expected != null &&
                expected.toLowerCase() != digestSink.digest.toString())) {
          await _deleteQuietly(part);
          throw _HttpError(
            received != file.meta.size ? 400 : 422,
            received != file.meta.size ? 'Size mismatch' : 'Checksum mismatch',
          );
        }
        await part.rename(file.destination!.path);
        await _keepDate(file.destination!.path, file.meta);
        file.done = true;
        file.partPath = null;
        _events.add(FileReceived(session.id, header.name, file.destination!.path));
      });
      await _empty(request, 200);
      _endSessionIfFinished(session);
    });
  }

  /// Hands the hotspot's pairing code to a sender that reached this device over
  /// the shared Wi-Fi. It is the code the QR shows, so this gives away nothing
  /// the open QR screen does not; the transfer itself still needs the owner's
  /// Accept. Not offered when a permanent PIN is set: that PIN must be typed.
  Future<void> _direct(HttpRequest request) async {
    final code = directCode;
    if (code == null || pin != null) {
      await _empty(request, 404);
      return;
    }
    await _json(request, 200, {'code': code});
  }

  static const maxBenchmarkBytes = 2 * 1024 * 1024 * 1024;
  static const _minNativeChunkFileSize = 256 * 1024;

  /// Reads and discards the body, for the speed test. Nothing touches disk.
  Future<void> _benchmark(HttpRequest request) async {
    if (_session != null) {
      throw const _HttpError(409, 'Blocked by another session');
    }
    if (pin != null && _pairing == null) {
      _checkPin(request, request.connectionInfo!.remoteAddress);
    }
    if (request.contentLength > maxBenchmarkBytes) {
      throw const _HttpError(413, 'Request too large');
    }
    final watch = Stopwatch()..start();
    var bytes = 0;
    await for (final data in request) {
      bytes += data.length;
      if (bytes > maxBenchmarkBytes) {
        throw const _HttpError(413, 'Request too large');
      }
    }
    watch.stop();
    await _json(request, 200, {'bytes': bytes, 'ms': watch.elapsedMilliseconds});
  }

  Future<void> _cancel(HttpRequest request) async {
    final session = _session;
    final sessionId = request.uri.queryParameters['sessionId'];
    if (session == null ||
        sessionId == null ||
        !_constantTimeEquals(sessionId, session.id) ||
        request.connectionInfo!.remoteAddress != session.transfer.senderAddress) {
      throw const _HttpError(403, 'Invalid session');
    }
    onNote?.call('session ended: cancelled by the sender');
    await _abortSession(cancelled: true);
    await _empty(request, 200);
  }

  Future<void> _abortSession({
    required bool cancelled,
    bool preservePartial = false,
  }) async {
    final session = _session;
    if (session == null) return;
    _session = null;
    _unregisterNative(session.id);
    _idleTimer?.cancel();
    final senderFp = session.transfer.sender.fingerprint;
    for (final file in session.files.values) {
      try {
        await file.closeHandle();
      } catch (_) {}
      final part = file.partPath;
      if (part != null) {
        if (preservePartial &&
            !file.done &&
            file.publicUri == null &&
            file.received.covered > 0 &&
            senderFp.isNotEmpty) {
          await _parkPartialForResume(senderFp, file, File(part));
        } else {
          await _deleteQuietly(File(part));
          if (!preservePartial && senderFp.isNotEmpty) {
            await _deleteParkedResume(senderFp, file.meta);
          }
        }
      }
      final publicUri = file.publicUri;
      if (publicUri != null && !file.done) {
        file.publicUri = null;
        try {
          await finishPublicFile?.call(publicUri, false);
        } catch (_) {}
      }
    }
    _events.add(SessionEnded(session.id, cancelled: cancelled));
  }

  // ---------------------------------------------------------------------------
  // Cross-session resume staging (AUDIT.md, A8)
  // ---------------------------------------------------------------------------

  Directory get _resumeDir => Directory(p.join(downloadDirectory.path, '.zajel-resume'));

  String _resumeKey(String senderFingerprint, String safeName, int size) {
    final digest = sha256.convert(
      utf8.encode('${senderFingerprint.toLowerCase()}|$safeName|$size'),
    );
    return digest.toString().substring(0, 32);
  }

  Future<void> _parkPartialForResume(
    String senderFingerprint,
    _AcceptedFile file,
    File part,
  ) async {
    try {
      if (!await part.exists()) return;
      final safeName = sanitizeReceivedFileName(file.meta.fileName);
      final key = _resumeKey(senderFingerprint, safeName, file.meta.size);
      await _resumeDir.create(recursive: true);
      final parkedPart = File(p.join(_resumeDir.path, '$key.part'));
      final parkedMeta = File(p.join(_resumeDir.path, '$key.json'));
      await _deleteQuietly(parkedPart);
      await part.rename(parkedPart.path);
      await parkedMeta.writeAsString(
        jsonEncode({
          'senderFingerprint': senderFingerprint.toLowerCase(),
          'fileName': safeName,
          'size': file.meta.size,
          'ranges': file.received.toJson(),
          'updatedAtMs': DateTime.now().millisecondsSinceEpoch,
        }),
      );
    } catch (_) {
      await _deleteQuietly(part);
    }
  }

  Future<bool> _adoptParkedPartial(
    String senderFingerprint,
    _AcceptedFile file,
  ) async {
    try {
      final safeName = sanitizeReceivedFileName(file.meta.fileName);
      final key = _resumeKey(senderFingerprint, safeName, file.meta.size);
      final parkedPart = File(p.join(_resumeDir.path, '$key.part'));
      final parkedMeta = File(p.join(_resumeDir.path, '$key.json'));
      if (!await parkedMeta.exists() || !await parkedPart.exists()) return false;

      final decoded = jsonDecode(await parkedMeta.readAsString());
      if (decoded is! Map<String, dynamic>) {
        await _deleteQuietly(parkedMeta);
        await _deleteQuietly(parkedPart);
        return false;
      }
      final updatedAtMs = (decoded['updatedAtMs'] as num?)?.toInt() ?? 0;
      final age = DateTime.now().difference(
        DateTime.fromMillisecondsSinceEpoch(updatedAtMs),
      );
      if (age > resumeExpiry ||
          decoded['senderFingerprint'] != senderFingerprint.toLowerCase() ||
          decoded['fileName'] != safeName ||
          (decoded['size'] as num?)?.toInt() != file.meta.size) {
        await _deleteQuietly(parkedMeta);
        await _deleteQuietly(parkedPart);
        return false;
      }

      final ranges = RangeSet.fromJson(
        decoded['ranges'] as List<dynamic>? ?? const [],
        maxSize: file.meta.size,
      );
      if (ranges.covered == 0) {
        await _deleteQuietly(parkedMeta);
        await _deleteQuietly(parkedPart);
        return false;
      }

      final targetPart = await _reserve(file);
      await _deleteQuietly(targetPart);
      await parkedPart.rename(targetPart.path);
      await _deleteQuietly(parkedMeta);
      for (final (start, end) in ranges.ranges) {
        file.received.add(start, end);
      }
      file.adoptedPartial = true;
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _deleteParkedResume(String senderFingerprint, FileMetadata meta) async {
    try {
      final safeName = sanitizeReceivedFileName(meta.fileName);
      final key = _resumeKey(senderFingerprint, safeName, meta.size);
      await _deleteQuietly(File(p.join(_resumeDir.path, '$key.part')));
      await _deleteQuietly(File(p.join(_resumeDir.path, '$key.json')));
    } catch (_) {}
  }

  Future<void> _pruneExpiredResumeFiles() async {
    try {
      if (!await _resumeDir.exists()) return;
      final now = DateTime.now();
      await for (final entity in _resumeDir.list()) {
        if (entity is! File || !entity.path.endsWith('.json')) continue;
        var expired = false;
        try {
          final decoded = jsonDecode(await entity.readAsString());
          if (decoded is! Map<String, dynamic>) {
            expired = true;
          } else {
            final updatedAtMs = (decoded['updatedAtMs'] as num?)?.toInt() ?? 0;
            expired = now.difference(DateTime.fromMillisecondsSinceEpoch(updatedAtMs)) > resumeExpiry;
          }
        } catch (_) {
          expired = true;
        }
        if (expired) {
          final partPath = '${entity.path.substring(0, entity.path.length - 5)}.part';
          await _deleteQuietly(entity);
          await _deleteQuietly(File(partPath));
        }
      }
    } catch (_) {}
  }

  /// Arms a one-time pairing: until the first transfer is accepted, a sender
  /// must present either [token] (carried in the QR code) or [pin] (shown under
  /// it). This replaces the permanent PIN while armed, because showing the QR
  /// code is the owner's explicit invitation.
  /// Ends the current session and removes its partial files.
  Future<void> cancelSession() {
    if (_session != null) onNote?.call('session ended: cancelled by the receiver');
    return _abortSession(cancelled: true);
  }

  void armPairing({required String token, required String pin}) {
    _pairing = (token: token, pin: pin);
  }

  void disarmPairing() => _pairing = null;

  bool get isPairingArmed => _pairing != null;

  /// Gives a received file the date it had on the sender (LocalSend sends
  /// `metadata.modified`), so photos, videos and documents do not all show
  /// the day they were received (AUDIT.md, E3). Best effort: a file system that
  /// refuses only keeps today's date.
  static Future<void> _keepDate(String path, FileMetadata meta) async {
    final modified = meta.modified;
    if (modified == null) return;
    // A date in the future or before 1980 is a broken clock, not a file date.
    if (modified.isAfter(DateTime.now().add(const Duration(days: 1))) || modified.year < 1980) return;
    try {
      await File(path).setLastModified(modified);
    } catch (_) {}
  }

  /// Checks the PIN for external callers (such as [WebShareServer]), returning
  /// null when authorized or an HTTP error status (401/429) when denied.
  int? checkPinStatus(HttpRequest request, InternetAddress ip) {
    try {
      _checkPin(request, ip);
      return null;
    } on _HttpError catch (e) {
      return e.status;
    }
  }

  void _checkPin(HttpRequest request, InternetAddress ip) {
    final pairing = _pairing;
    final required = pin;
    if (required == null && pairing == null) return;

    final key = ip.address;
    final now = DateTime.now();
    if (_pinFailures.length > 64) {
      _pinFailures.removeWhere(
        (_, list) => list.every((t) => now.difference(t) >= pinLockout),
      );
    }
    final failures = (_pinFailures[key] ?? [])
        .where((t) => now.difference(t) < pinLockout)
        .toList();
    _pinFailures[key] = failures;
    if (failures.length >= maxPinAttempts) {
      throw const _HttpError(429, 'Too many requests');
    }

    final supplied = request.uri.queryParameters['pin'];
    final pair = request.uri.queryParameters['pair'];
    if (supplied == null && pair == null) {
      throw const _HttpError(401, 'PIN required');
    }
    final ok = pairing != null
        ? ((pair != null && _constantTimeEquals(pair, pairing.token)) ||
              (supplied != null && _constantTimeEquals(supplied, pairing.pin)))
        : (supplied != null && _constantTimeEquals(supplied, required!));
    if (!ok) {
      failures.add(now);
      throw const _HttpError(401, 'Invalid PIN');
    }
    _pinFailures.remove(key);
  }

  /// Picks `name`, `name (1)`, `name (2)` ... inside the download folder and
  /// refuses any result that would leave it. Serialized via [_nameGate] so
  /// concurrent whole-file or chunked uploads with identical names can never
  /// claim the same path across `await exists()` calls.
  Future<File> _uniqueDestination(String relative) => _nameGate.run(() async {
    final root = p.normalize(p.absolute(downloadDirectory.path));
    var candidate = p.normalize(p.join(root, relative));
    if (!p.isWithin(root, candidate)) throw UnsafeFileNameException(relative);

    final dir = p.dirname(candidate);
    final base = p.basenameWithoutExtension(candidate);
    final ext = p.extension(candidate);
    var n = 0;
    while (_claimedNames.contains(candidate) ||
        await File(candidate).exists() ||
        await File('$candidate.zajel-part').exists()) {
      n++;
      candidate = p.join(dir, '$base ($n)$ext');
    }
    _claimedNames.add(candidate);
    return File(candidate);
  });

  String _randomToken() =>
      base64Url.encode(List.generate(18, (_) => _random.nextInt(256)));

  /// The largest JSON body accepted. A file list of tens of thousands of
  /// entries fits; a peer cannot make this device buffer without end.
  static const maxJsonBytes = 8 * 1024 * 1024;

  Future<Map<String, dynamic>> _readJson(HttpRequest request) async {
    // The body is read to its end either way (a connection cannot be answered
    // cleanly with its request half read), but past the limit nothing is kept.
    var tooLarge = request.contentLength > maxJsonBytes;
    final bytes = BytesBuilder(copy: false);
    await for (final piece in request) {
      if (tooLarge) continue;
      bytes.add(piece);
      if (bytes.length > maxJsonBytes) {
        tooLarge = true;
        bytes.clear();
      }
    }
    if (tooLarge) throw const _HttpError(413, 'Request too large');
    final decoded = jsonDecode(utf8.decode(bytes.takeBytes()));
    if (decoded is! Map<String, dynamic>) throw const FormatException('not an object');
    return decoded;
  }

  Future<void> _json(
    HttpRequest request,
    int status,
    Object body, {
    Map<String, String> headers = const {},
  }) async {
    final response = request.response
      ..statusCode = status
      ..headers.contentType = ContentType.json;
    // Headers must be set before the body is written.
    headers.forEach(response.headers.set);
    response.write(jsonEncode(body));
    await response.close();
  }

  Future<void> _empty(HttpRequest request, int status, {String? message}) async {
    request.response.statusCode = status;
    if (message != null) {
      request.response
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'message': message}));
    }
    await request.response.close();
  }

  Future<void> _deleteQuietly(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  static bool _constantTimeEquals(String a, String b) {
    final x = utf8.encode(a);
    final y = utf8.encode(b);
    var diff = x.length ^ y.length;
    for (var i = 0; i < min(x.length, y.length); i++) {
      diff |= x[i] ^ y[i];
    }
    return diff == 0;
  }
}

class _HttpError implements Exception {
  const _HttpError(this.status, this.message);
  final int status;
  final String message;
}

class _DigestCollector implements Sink<Digest> {
  late Digest digest;

  @override
  void add(Digest data) => digest = data;

  @override
  void close() {}
}
