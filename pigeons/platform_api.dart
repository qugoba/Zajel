import 'package:pigeon/pigeon.dart';
// Regenerate with: dart run pigeon --input pigeons/platform_api.dart
@ConfigurePigeon(
  PigeonOptions(
    dartOut: 'lib/core/platform/platform_api.g.dart',
    kotlinOut: 'android/app/src/main/kotlin/io/github/nawat_org/zajel/PlatformApi.g.kt',
    kotlinOptions: KotlinOptions(package: 'io.github.nawat_org.zajel'),
  ),
)
class NativeDeviceInfo {
  NativeDeviceInfo({required this.model, required this.sdkInt});
  String model;
  int sdkInt;
}
/// An installed app that can be sent as an APK.
class NativeAppInfo {
  NativeAppInfo({
    required this.name,
    required this.packageName,
    required this.apkPath,
    required this.size,
    this.splitPaths,
  });

  String name;
  String packageName;
  String apkPath;

  /// All parts together.
  int size;

  /// The other parts of an app that was installed as several APK files (most
  /// apps from the Play Store). The base APK alone does not install.
  List<String>? splitPaths;
}

/// A file chosen through Android's native ACTION_OPEN_DOCUMENT picker without
/// copying its bytes into the app's cache directory (AUDIT.md, C2).
class NativePickedFile {
  NativePickedFile({
    required this.uri,
    required this.name,
    required this.size,
    required this.mimeType,
    this.lastModifiedMs,
  });

  String uri;
  String name;
  int size;
  String mimeType;
  int? lastModifiedMs;
}

@HostApi()
abstract class PlatformApi {
  NativeDeviceInfo getDeviceInfo();
  /// Holds or releases the Wi-Fi multicast lock, needed to receive discovery
  /// packets on Android.
  void setMulticastLock(bool enabled);
  /// Starts the foreground service that keeps transfers alive with the screen
  /// off: a notification, a Wi-Fi lock and a partial wake lock. [title] and
  /// [text] are the already-localized notification strings.
  void startTransferService(String title, String text);
  void stopTransferService();

  /// Android 13+: asks for the notification permission (once) so the
  /// ongoing-transfer notification shows. Transfers work without it.
  void requestNotificationPermission();

  /// Shows a notification that another device asks to send files, for when
  /// this app is not on screen, with direct Accept and Decline actions
  /// (AUDIT.md, A6). Does nothing without the notification permission.
  void showIncomingNotification(
    String title,
    String text,
    String acceptLabel,
    String declineLabel,
  );

  void cancelIncomingNotification();

  /// Free bytes on the storage that holds [path], or null if it cannot be told.
  int? freeBytes(String path);
  /// CPU time this process has used so far, in milliseconds.
  int getProcessCpuTimeMs();

  /// Apps with a launcher icon, so they can be sent as APK files. Only the
  /// base APK is listed; split APKs are not supported.
  @async
  List<NativeAppInfo> listInstalledApps();

  /// The launcher icon of an app as PNG bytes, or null. Drawn on a background
  /// thread, so a long list of apps can ask for icons as they scroll into view.
  @async
  Uint8List? getAppIcon(String packageName, int sizePx);

  /// Moves a finished file out of the private receiving folder into a public
  /// one that the gallery and file manager can see: Pictures, Movies, Music or
  /// Download, each in a "Zajel" sub-folder. Android 10+. Returns the content
  /// Uri, or null when it could not be moved (the file then stays where it is).
  @async
  String? publishFile(String path, String displayName, String mimeType);

  /// Creates a pending MediaStore entry (IS_PENDING = 1) in Pictures/Movies/
  /// Music/Download under "Zajel" on Android 10+ so received chunks can be
  /// written straight into public storage with zero copy (AUDIT.md, B3).
  /// Returns its content:// Uri, or null on Android 8-9 / failure.
  @async
  String? preparePublicFile(
    String displayName,
    String mimeType,
    int? lastModifiedMs,
  );

  /// Finalizes a pending MediaStore entry created by [preparePublicFile]:
  /// clears IS_PENDING when [keep] is true, or deletes it when [keep] is false.
  @async
  bool finishPublicFile(String uri, bool keep);

  /// Opens Android's native ACTION_OPEN_DOCUMENT picker (multiple selection)
  /// and returns metadata + content:// URIs with zero cache copying (AUDIT.md, C2).
  @async
  List<NativePickedFile> pickDocumentFiles();

  /// Opens a published file in the app the user prefers. False if none can.
  bool openPublished(String uri, String mimeType);

  /// Wi-Fi facts for the connection in use: band, link speed and signal.
  NativeWifiInfo? getWifiInfo();

  /// Keeps the screen on while a transfer runs (the phone's screen timeout
  /// would otherwise turn it off after 15-30 seconds, and a sleeping screen
  /// slows the Wi-Fi radio on many phones).
  void setKeepScreenOn(bool keepOn);
}
/// The Android data path. A TLS server written in Kotlin receives file chunks
/// straight from the socket onto the disk with `FileChannel`, so file bytes
/// never pass through Dart. Dart keeps the control plane: it decides who may
/// upload what and is told after each chunk.
@HostApi()
abstract class NativeDataApi {
  /// Starts the server with the device's TLS identity (PEM, PKCS#8 key) and
  /// returns the port it listens on.
  int startDataServer(String certificatePem, String privateKeyPem);
  /// Allows one file to be uploaded. [path] is the pre-sized `.zajel-part`.
  void registerUpload(
    String sessionId,
    String fileId,
    String token,
    String path,
    int size,
    String senderAddress,
  );
  void unregisterSession(String sessionId);
  void stopDataServer();

  /// Streams a byte range (or whole file when [sendOffsetParam] is false) from
  /// [source] (local file path or content:// URI) directly over TLS with
  /// strict SHA-256 certificate pinning, on a Kotlin worker pool (AUDIT.md, B2/C2).
  /// Returns the HTTP status code, or -1 if cancelled / -2 on transport error.
  @async
  int uploadNativeSlice(
    String transferId,
    String host,
    int port,
    String expectedFingerprint,
    String sessionId,
    String fileId,
    String token,
    String source,
    int offset,
    int length,
    bool sendOffsetParam,
  );

  /// Aborts any active native uploads belonging to [transferId].
  void cancelNativeSend(String transferId);
}
@FlutterApi()
abstract class NativeDataCallbacks {
  /// A whole chunk is on disk. Returns the HTTP status to answer the sender
  /// with: 200 to accept, 422 for a checksum failure on the last chunk.
  @async
  int onNativeChunk(String sessionId, String fileId, int offset, int length);

  /// Bytes of this file received so far in chunks that are still arriving,
  /// summed over all chunks in flight. Sent a few times a second, so the
  /// receiving screen moves before a whole chunk has landed.
  void onNativeProgress(String sessionId, String fileId, int liveBytes);

  /// Incremental bytes sent by [NativeDataApi.uploadNativeSlice].
  void onNativeSendProgress(String transferId, String fileId, int bytesDelta);
}

/// Callbacks delivered when the user taps Accept or Decline directly on the
/// Android incoming-transfer notification (AUDIT.md, A6).
@FlutterApi()
abstract class IncomingActionCallbacks {
  void onIncomingAction(bool accept);
}

/// Wi-Fi credentials of a hotspot or Wi-Fi Direct group this phone created.
class NativeNetworkInfo {
  NativeNetworkInfo({required this.ssid, required this.passphrase});

  String ssid;
  String passphrase;
}

/// A Zajel receiver found over Wi-Fi Direct service discovery.
class NativeDirectPeer {
  NativeDirectPeer({
    required this.deviceAddress,
    required this.alias,
    required this.fingerprint,
    required this.port,
    this.networkName,
    this.passphrase,
  });

  String deviceAddress;
  String alias;
  String fingerprint;
  int port;

  /// The receiver's group credentials (Android 10+). With them a sender joins
  /// the group without an invitation prompt on the receiver.
  String? networkName;
  String? passphrase;
}

/// Router-free transports (SPEC.md, Phase 3). Errors use the codes
/// `permission_denied`, `location_off`, `wifi_off`, `unsupported`, `busy`,
/// `timeout` and `failed`, so Dart can show a clear message for each.
@HostApi()
abstract class TransportApi {
  /// Asks for the Wi-Fi permissions of this Android version (NEARBY_WIFI_DEVICES
  /// on 13+, location before that). Returns whether they were granted.
  @async
  bool requestWifiPermissions();

  bool isLocationEnabled();

  bool isWifiEnabled();

  bool supports5GHz();

  /// What the Wi-Fi code did since the last call, one line per step, for the
  /// exported log. Contains no passwords.
  List<String> takeTransportLog();

  /// Starts a LocalOnlyHotspot and returns its name and password. The system
  /// chooses the band; an app cannot pick 5 GHz for this kind of hotspot.
  @async
  NativeNetworkInfo startHotspot();

  void stopHotspot();

  /// Joins a hotspot and binds this app's traffic to it. Android 10+ shows the
  /// system's own approval dialog.
  @async
  void joinNetwork(String ssid, String passphrase);

  void leaveNetwork();

  /// Becomes a Wi-Fi Direct group owner (on 5 GHz where supported) and
  /// advertises this device so senders can find it.
  @async
  void startDirectReceiver(String alias, String fingerprint, int port);

  void stopDirectReceiver();

  @async
  List<NativeDirectPeer> discoverDirectPeers(int timeoutMs);

  /// Connects to a receiver's group and returns the group owner's IP address.
  @async
  String connectDirect(NativeDirectPeer peer);

  void disconnectDirect();
}

/// What the Wi-Fi code tells Dart without being asked.
@FlutterApi()
abstract class TransportEvents {
  /// The hotspot or Wi-Fi Direct group made by [TransportApi.startHotspot]
  /// ended without the app stopping it (Wi-Fi turned off, the system took the
  /// radio back), so its QR code no longer leads anywhere.
  void onHotspotStopped();
}

/// What the current Wi-Fi connection looks like, to explain a slow transfer.
class NativeWifiInfo {
  NativeWifiInfo({
    required this.frequencyMhz,
    required this.linkSpeedMbps,
    required this.rssiDbm,
  });

  int frequencyMhz;
  int linkSpeedMbps;
  int rssiDbm;
}
