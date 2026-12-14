import 'dart:async';

import 'package:zajel/core/transport/transport_manager.dart';

/// A phone transport for tests: every step succeeds unless told otherwise, and
/// every call is recorded in [calls].
class FakeTransportBackend implements TransportBackend {
  bool permissions = true;
  bool location = true;
  bool wifi = true;

  /// Whether this phone can host a hotspot while Wi-Fi is switched off.
  bool hotspotWithoutWifi = false;

  /// The network [startHotspot] answers with (a Wi-Fi Direct group is named DIRECT-...).
  NetworkCredentials hosted = const NetworkCredentials(ssid: 'AndroidShare_1', passphrase: 'password123');
  TransportException? joinError;
  TransportException? directError;
  TransportException? hotspotError;
  final calls = <String>[];

  /// Add to this to act as if the hotspot ended by itself.
  final hotspotEnded = StreamController<void>.broadcast();

  @override
  Stream<void> get hotspotStopped => hotspotEnded.stream;

  @override
  Future<bool> requestPermissions() async {
    calls.add('permissions');
    return permissions;
  }

  @override
  Future<bool> isLocationEnabled() async => location;
  @override
  Future<bool> isWifiEnabled() async => wifi;
  @override
  Future<bool> supports5GHz() async => true;

  @override
  Future<NetworkCredentials> startHotspot() async {
    if (!wifi && !hotspotWithoutWifi) {
      // Nothing started, so nothing is recorded as started.
      throw const TransportException(TransportKind.hotspotQr, TransportFailure.failed);
    }
    calls.add('startHotspot');
    if (hotspotError != null) throw hotspotError!;
    return hosted;
  }

  @override
  Future<void> stopHotspot() async => calls.add('stopHotspot');

  @override
  Future<void> joinNetwork(String ssid, String passphrase) async {
    calls.add('join:$ssid');
    if (joinError != null) throw joinError!;
  }

  @override
  Future<void> leaveNetwork() async => calls.add('leave');

  @override
  Future<void> startDirectReceiver(String alias, String fingerprint, int port) async =>
      calls.add('startDirect:$alias');

  @override
  Future<void> stopDirectReceiver() async => calls.add('stopDirect');

  @override
  Future<List<DirectPeer>> discoverDirectPeers(Duration timeout) async => [fakeDirectPeer()];

  @override
  Future<String> connectDirect(DirectPeer peer) async {
    calls.add('connectDirect:${peer.alias}');
    if (directError != null) throw directError!;
    return '192.168.49.1';
  }

  @override
  Future<void> disconnectDirect() async => calls.add('disconnectDirect');

  /// Notes the phone would have recorded; handed out once.
  final notes = <String>[];

  @override
  Future<List<String>> takeLog() async {
    final lines = [...notes];
    notes.clear();
    return lines;
  }
}


/// A Wi-Fi Direct receiver called Sara.
DirectPeer fakeDirectPeer() => const DirectPeer(
  deviceAddress: 'aa:bb:cc:dd:ee:ff',
  alias: 'Sara',
  fingerprint: 'f',
  port: 53317,
);
