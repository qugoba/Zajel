// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appName => 'Zajel';

  @override
  String get send => 'Send';

  @override
  String get receive => 'Receive';

  @override
  String get recentTransfers => 'Recent transfers';

  @override
  String get noRecentTransfers => 'No transfers yet';

  @override
  String get comingSoon => 'Coming soon';

  @override
  String get showQr => 'Show QR';

  @override
  String get scanQr => 'Scan QR';

  @override
  String get filePickerTitle => 'Choose files';

  @override
  String get tabPhotos => 'Photos';

  @override
  String get tabVideos => 'Videos';

  @override
  String get tabApps => 'Apps';

  @override
  String get tabFiles => 'Files';

  @override
  String sendCount(int count) {
    return 'Send ($count)';
  }

  @override
  String get discoveryTitle => 'Nearby devices';

  @override
  String get qrShowTitle => 'Show QR code';

  @override
  String get qrScanTitle => 'Scan QR code';

  @override
  String get transferTitle => 'Transferring';

  @override
  String get cancel => 'Cancel';

  @override
  String get doneTitle => 'Transfer complete';

  @override
  String get openFiles => 'Open files';

  @override
  String get sendMore => 'Send more';

  @override
  String get settingsTitle => 'Settings';

  @override
  String get deviceName => 'Device name';

  @override
  String get downloadFolder => 'Download folder';

  @override
  String get language => 'Language';

  @override
  String get languageArabic => 'العربية';

  @override
  String get languageEnglish => 'English';

  @override
  String get theme => 'Theme';

  @override
  String get themeDark => 'Dark';

  @override
  String get themeLight => 'Light';

  @override
  String get themeSystem => 'System';

  @override
  String get securityPin => 'Security PIN';

  @override
  String get device => 'Device';

  @override
  String get unavailable => 'Unavailable';

  @override
  String get searchingDevices => 'Looking for nearby devices…';

  @override
  String get noDevicesFound =>
      'No devices found. Make sure the other device is on the same Wi-Fi with Zajel or LocalSend open.';

  @override
  String get searchAgain => 'Search again';

  @override
  String readyToReceive(String name) {
    return 'Ready to receive as $name';
  }

  @override
  String get preparingFiles => 'Preparing the files…';

  @override
  String appInParts(int count) {
    return 'In $count parts. The other phone may need a split-APK installer to install it.';
  }

  @override
  String get chooseFiles => 'Choose files';

  @override
  String get noFilesSelected => 'No files selected yet';

  @override
  String get pickFilesFirst => 'Choose files first';

  @override
  String get incomingTitle => 'Incoming files';

  @override
  String incomingBody(String sender, int count, String size) {
    return '$sender wants to send $count files ($size)';
  }

  @override
  String get accept => 'Accept';

  @override
  String get decline => 'Decline';

  @override
  String get declinedByReceiver => 'The other device declined the request';

  @override
  String get stopTransferTitle => 'Stop the transfer?';

  @override
  String get stopTransferBody =>
      'The transfer is still running. Leaving now stops it.';

  @override
  String get stopTransferConfirm => 'Stop the transfer';

  @override
  String get keepTransferring => 'Keep going';

  @override
  String get receiverBusy =>
      'The other device is busy with another transfer. Wait until it ends, then try again.';

  @override
  String get serviceFailed =>
      'The transfer service could not start, so nothing can be sent or received right now. Close similar apps, then try again.';

  @override
  String get tryAgain => 'Try again';

  @override
  String get chooseAnotherDevice => 'Choose another device';

  @override
  String get receiverNoSpace =>
      'The other device does not have enough free space for these files.';

  @override
  String get sendFailed => 'Sending failed';

  @override
  String get settingsWaitForTransfer =>
      'A transfer is running. Change this after it ends: changing it now would stop the transfer.';

  @override
  String get sendFailedGeneric =>
      'Sending failed. Try again; if it keeps happening, export the log from Settings.';

  @override
  String get sendInterrupted =>
      'The connection was lost during the transfer. Bring the devices closer and try again.';

  @override
  String get sendRefused =>
      'The other device did not accept the request, perhaps because the code expired. Open its Receive screen again, then retry.';

  @override
  String get sendDamaged =>
      'A file arrived different from the original, so it was not saved. Try again.';

  @override
  String get enterPin => 'Enter PIN';

  @override
  String get pinRequiredHint => 'The other device requires a PIN';

  @override
  String get ok => 'OK';

  @override
  String sendingTo(String name) {
    return 'Sending to $name';
  }

  @override
  String get homeReadyTitle => 'Ready to send and receive';

  @override
  String get homeReadySubtitle => 'Direct local network • no internet or ads';

  @override
  String get sendSubtitle => 'Photos, videos, documents and apps at high speed';

  @override
  String get receiveSubtitle =>
      'Receive files from nearby devices, no internet';

  @override
  String get directLink => 'Direct link';

  @override
  String get directLinkSub => 'Share through a browser';

  @override
  String get qrTile => 'QR code';

  @override
  String get qrTileSub => 'Quick connect';

  @override
  String get historyClear => 'Clear';

  @override
  String get directionSent => 'Sent';

  @override
  String get directionReceived => 'Received';

  @override
  String get pickPhotos => 'Choose photos';

  @override
  String get pickVideos => 'Choose videos';

  @override
  String get appsLoading => 'Loading apps…';

  @override
  String get appsNone => 'No apps found';

  @override
  String get appsUnsupported => 'Choosing apps is available on Android only';

  @override
  String selectedItems(int count) {
    return '$count selected';
  }

  @override
  String readyToSendSize(String size) {
    return 'Ready to send • $size';
  }

  @override
  String get clearSelection => 'Clear selection';

  @override
  String get searchingNearby => 'Looking for nearby devices…';

  @override
  String foundCount(int count) {
    return '$count found';
  }

  @override
  String get discoveryTip =>
      'Make sure Zajel is open on the other device, or stay on this screen for an instant connection without internet.';

  @override
  String get etaLabel => 'Time left';

  @override
  String get transferredSoFar => 'Transferred so far';

  @override
  String get overallProgress => 'Overall progress';

  @override
  String fileListTitle(int count) {
    return 'Files ($count)';
  }

  @override
  String get fileDone => 'Transferred';

  @override
  String get fileWaiting => 'Waiting';

  @override
  String get fileSending => 'Sending';

  @override
  String get fileReceiving => 'Receiving';

  @override
  String etaSeconds(int s) {
    return '$s s';
  }

  @override
  String etaMinutes(int m, int s) {
    return '$m min $s s';
  }

  @override
  String etaHours(int h, int m) {
    return '$h h $m min';
  }

  @override
  String get connectedTo => 'Connected to';

  @override
  String get webShareTitle => 'Share through a browser';

  @override
  String get webShareIntro =>
      'For a device without Zajel (a computer, an iPhone, a TV…). Its browser downloads the files straight from this phone over your Wi-Fi. Nothing goes through the internet and no internet connection is needed. Scan the code or open the link in that device\'s browser. It can also send files to this phone.';

  @override
  String get webShareWarning =>
      'This page is not encrypted (HTTP). Use it only on a network you trust, and do not send sensitive files.';

  @override
  String get webShareStart => 'Start sharing';

  @override
  String get webShareStop => 'Stop sharing';

  @override
  String get webShareRunning =>
      'Sharing is on. Anyone on the network with this link can open the page.';

  @override
  String webShareFiles(int count) {
    return 'Files available to download: $count';
  }

  @override
  String get webPageTitle => 'Zajel';

  @override
  String get webPageWarning =>
      'This page is not encrypted. Use it on a network you trust only.';

  @override
  String get webPageDownloads => 'Download from this device';

  @override
  String get webPageUploads => 'Send to this device';

  @override
  String get webPageChoose => 'Choose files';

  @override
  String get webPageSend => 'Send';

  @override
  String get webPageWaiting => 'Waiting for the other device to accept…';

  @override
  String get webPageDone => 'Sent';

  @override
  String get webPageDeclined => 'The other device declined the request';

  @override
  String get webPageBusy =>
      'The device is busy with another transfer, try again shortly';

  @override
  String get webPageFailed => 'Sending failed';

  @override
  String get webPagePin => 'Enter PIN';

  @override
  String get webPageNoFiles => 'No files to download';

  @override
  String get receivingTitle => 'Receiving';

  @override
  String get receivedTitle => 'Received';

  @override
  String get receiveCancelled => 'The transfer was cancelled';

  @override
  String get receivingFrom => 'From';

  @override
  String get fileSaving => 'Saving…';

  @override
  String get fileSaved => 'Saved';

  @override
  String get openFile => 'Open';

  @override
  String get savedWhere =>
      'Photos are saved in Pictures, videos in Movies, audio in Music and other files in Download, inside a Zajel folder.';

  @override
  String get savedInAppFolder =>
      'Files were saved in the app\'s folder (Android 9 and earlier).';

  @override
  String wifiLine(String info) {
    return 'Wi-Fi: $info';
  }

  @override
  String get slowLinkHint =>
      'The speed is low because the router limits traffic between devices. Ask the other person to tap \"Receive\", then send again: the transfer moves to a fast direct link by itself.';

  @override
  String get deviceGone => 'That device is no longer available. Search again.';

  @override
  String get joinManually => 'Join by hand';

  @override
  String get joinManuallyIntro =>
      'Open the Wi-Fi settings and join this network, then come back and tap \"Connected\".';

  @override
  String get joinPassword => 'Password';

  @override
  String get joinConnected => 'Connected';

  @override
  String get copy => 'Copy';

  @override
  String get mediaDenied =>
      'Zajel needs permission to read your photos and videos to show them here.';

  @override
  String get mediaAllow => 'Allow access';

  @override
  String get mediaOpenSettings => 'Open settings';

  @override
  String get mediaLimited =>
      'You allowed only some photos. You can change that in settings.';

  @override
  String get mediaEmpty => 'Nothing here';

  @override
  String get mediaUnsupported =>
      'Browsing photos and videos works on Android and iPhone only. Use the Files tab.';

  @override
  String get mediaUnreadable => 'This file could not be read';

  @override
  String get filesAndroidNote =>
      'Android does not let apps list every file automatically. Pick files from the file manager.';

  @override
  String get reviewSelection => 'Review selection';

  @override
  String get qrShowLanNote =>
      'On the same Wi-Fi? The sender just taps this device and switches to the fast direct link by itself, with no scanning.';

  @override
  String get qrShowIntro =>
      'Ask the other device to scan this code. It will connect straight to this device, with no internet or router.';

  @override
  String get qrPinLabel => 'PIN';

  @override
  String get qrNetworkLabel => 'Network';

  @override
  String get qrStarting => 'Getting the connection ready…';

  @override
  String get qrScanHint =>
      'Point the camera at the QR code on the other device';

  @override
  String get qrInvalid => 'That is not a Zajel code';

  @override
  String get qrConnecting => 'Connecting to the device…';

  @override
  String get cameraDenied =>
      'Camera permission was denied. Allow camera access to scan the code.';

  @override
  String get retry => 'Try again';

  @override
  String get tfPermission =>
      'Allow the \"Nearby devices\" permission (or \"Location\" on Android 12 and earlier), then try again.';

  @override
  String get tfLocation =>
      'Turn on Location in the device settings. Android 12 and earlier need it for this.';

  @override
  String get tfWifi => 'Turn on Wi-Fi (you do not need to join a network).';

  @override
  String get tfUnsupported => 'This device does not support this feature.';

  @override
  String get tfBusy =>
      'Wi-Fi is busy. Turn off the phone\'s own hotspot or any Wi-Fi Direct connection, then try again.';

  @override
  String get tfTimeout =>
      'The connection timed out. Move the devices closer and try again.';

  @override
  String get tfFailed => 'Could not set up the connection.';

  @override
  String get tfHotspotStopped =>
      'The network this device made for the code stopped, perhaps because Wi-Fi was turned off. Tap Retry to make a new code.';

  @override
  String get suggestQr =>
      'No devices found. Try a QR code to connect with no router.';

  @override
  String get wifiDirect => 'Wi-Fi Direct';

  @override
  String get directSearch => 'Search over Wi-Fi Direct';

  @override
  String get directVisible => 'Make this device visible over Wi-Fi Direct';

  @override
  String get directVisibleOn => 'This device is visible over Wi-Fi Direct';

  @override
  String get directStop => 'Stop being visible';

  @override
  String get directBadge => 'Direct';

  @override
  String get directNone => 'No devices found over Wi-Fi Direct';

  @override
  String get exportLogs => 'Export log';

  @override
  String get exportLogsSub =>
      'A local text file with no file names, tokens or personal data. Saved where you choose.';

  @override
  String get clearLogs => 'Clear log';

  @override
  String get logsSaved => 'Log saved';

  @override
  String get logsEmpty => 'The log is empty';

  @override
  String get logsExportFailed => 'Could not save the log';

  @override
  String get defaultValue => 'Default';

  @override
  String get editDeviceName => 'Edit device name';

  @override
  String get save => 'Save';

  @override
  String get chooseFolder => 'Choose folder';

  @override
  String get downloadFolderFixed =>
      'On Android, files are saved in the app\'s folder.';

  @override
  String get downloadFolderPublic =>
      'Pictures / Movies / Music / Download → Zajel';

  @override
  String get pinNotSet => 'No PIN';

  @override
  String get pinDialogHint =>
      '4 to 8 digits. The sending device must enter it before any file is sent.';

  @override
  String get pinInvalid => 'PIN must be 4 to 8 digits';

  @override
  String get clearPin => 'Remove PIN';

  @override
  String get transferNotification => 'Transferring files…';

  @override
  String get benchmarkTitle => 'Speed test';

  @override
  String get benchmarkIntro =>
      'Sends test data to another Zajel device without saving any file, and measures speed, connection time and CPU use. Works with Zajel only.';

  @override
  String get benchmarkRun => 'Start test';

  @override
  String get benchmarkSize => 'Data size';

  @override
  String get benchmarkConnect => 'Connection time';

  @override
  String get benchmarkCpu => 'CPU';

  @override
  String get benchmarkNoPeer => 'Pick a nearby Zajel device to start';

  @override
  String get benchmarkFailed =>
      'The test failed. Make sure the other device runs Zajel, not another app.';

  @override
  String get benchmarkRunning => 'Testing…';

  @override
  String filesCount(int count) {
    return '$count files';
  }

  @override
  String get brandSignature => 'NAWAT · Phoenix Team';

  @override
  String brandVersion(String version) {
    return 'v$version';
  }
}
