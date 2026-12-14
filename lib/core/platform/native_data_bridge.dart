import '../security/device_identity.dart';
import 'platform_api.g.dart';

/// Called when a whole chunk is on disk. Returns the HTTP status for the sender.
typedef NativeChunkHandler =
    Future<int> Function(String sessionId, String fileId, int offset, int length);

/// Called a few times a second with the bytes of a file that are in chunks still
/// arriving, so progress moves before a whole chunk has landed.
typedef NativeProgressHandler = void Function(String sessionId, String fileId, int liveBytes);

/// Called periodically as native upload threads push bytes onto the TLS socket.
typedef NativeSendProgressHandler =
    void Function(String transferId, String fileId, int bytesDelta);

/// The native (Kotlin) side of Zajel's data path.
///
/// On receive, file bytes go from the socket straight to disk (or a pending
/// MediaStore URI) inside native code via `FileChannel`. On send, file slices
/// (including Android `content://` URIs from `ACTION_OPEN_DOCUMENT`) stream
/// directly from `FileChannel` to a fingerprint-pinned TLS socket on a Kotlin
/// worker pool without copying into `cacheDir` or crossing Dart.
abstract class NativeDataBridge {
  /// Set by the receiver; invoked after every chunk.
  NativeChunkHandler? onChunk;

  /// Set by the receiver; invoked while chunks arrive.
  NativeProgressHandler? onProgress;

  /// Set by the sender; invoked as native upload threads send bytes.
  NativeSendProgressHandler? onSendProgress;

  /// Whether this bridge supports native Kotlin slice uploads.
  bool get supportsNativeSend => false;

  /// Starts the native server and returns its port.
  Future<int> start(DeviceIdentity identity);

  Future<void> register({
    required String sessionId,
    required String fileId,
    required String token,
    required String path,
    required int size,
    required String senderAddress,
  });

  Future<void> unregisterSession(String sessionId);

  Future<void> stop();

  /// Streams a byte range from [source] (path or `content://` URI) over
  /// fingerprint-pinned TLS. Returns HTTP status code, or negative error codes
  /// (`-1` cancelled, `-2` I/O error, `-3` TLS/pinning error).
  Future<int> uploadSlice({
    required String transferId,
    required String host,
    required int port,
    required String expectedFingerprint,
    required String sessionId,
    required String fileId,
    required String token,
    required String source,
    required int offset,
    required int length,
    required bool sendOffsetParam,
  }) => throw UnsupportedError('Native slice upload is not supported on this platform');

  /// Aborts active native uploads for [transferId].
  Future<void> cancelSend(String transferId) async {}
}

/// The real bridge, backed by the Pigeon-generated Android API.
class PigeonNativeDataBridge extends NativeDataBridge implements NativeDataCallbacks {
  PigeonNativeDataBridge() : _api = NativeDataApi() {
    NativeDataCallbacks.setUp(this);
  }

  final NativeDataApi _api;

  @override
  bool get supportsNativeSend => true;

  @override
  Future<int> start(DeviceIdentity identity) =>
      _api.startDataServer(identity.certificatePem, identity.privateKeyPem);

  @override
  Future<void> register({
    required String sessionId,
    required String fileId,
    required String token,
    required String path,
    required int size,
    required String senderAddress,
  }) => _api.registerUpload(sessionId, fileId, token, path, size, senderAddress);

  @override
  Future<void> unregisterSession(String sessionId) =>
      _api.unregisterSession(sessionId);

  @override
  Future<void> stop() => _api.stopDataServer();

  @override
  Future<int> uploadSlice({
    required String transferId,
    required String host,
    required int port,
    required String expectedFingerprint,
    required String sessionId,
    required String fileId,
    required String token,
    required String source,
    required int offset,
    required int length,
    required bool sendOffsetParam,
  }) => _api.uploadNativeSlice(
    transferId,
    host,
    port,
    expectedFingerprint,
    sessionId,
    fileId,
    token,
    source,
    offset,
    length,
    sendOffsetParam,
  );

  @override
  Future<void> cancelSend(String transferId) => _api.cancelNativeSend(transferId);

  @override
  Future<int> onNativeChunk(
    String sessionId,
    String fileId,
    int offset,
    int length,
  ) async {
    final handler = onChunk;
    if (handler == null) return 500;
    return handler(sessionId, fileId, offset, length);
  }

  @override
  void onNativeProgress(String sessionId, String fileId, int liveBytes) =>
      onProgress?.call(sessionId, fileId, liveBytes);

  @override
  void onNativeSendProgress(String transferId, String fileId, int bytesDelta) =>
      onSendProgress?.call(transferId, fileId, bytesDelta);
}
