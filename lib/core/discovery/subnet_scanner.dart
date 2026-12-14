import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../security/device_identity.dart';
import '../transfer/protocol_models.dart';
import '../transfer/web_share_server.dart';
import 'multicast_discovery.dart';

/// Fallback LAN `/24` HTTPS probe for routers that drop both LocalSend
/// multicast (224.0.0.167) and mDNS (224.0.0.251) (AUDIT.md, E1).
///
/// Sends `POST /api/localsend/v2/register` with bounded concurrency and short
/// timeouts so both sides discover each other immediately. Every responding
/// peer's JSON `fingerprint` is cryptographically verified against the SHA-256
/// digest of the TLS certificate presented on that connection.
class SubnetScanner {
  SubnetScanner({
    required this.self,
    this.port = localSendDefaultPort,
    this.concurrency = 24,
    this.timeout = const Duration(milliseconds: 800),
    this.maxSubnets = 2,
  });

  final DeviceInfo self;
  final int port;
  final int concurrency;
  final Duration timeout;
  final int maxSubnets;

  var _generation = 0;
  var _scanning = false;

  bool get isScanning => _scanning;

  /// Cancels any in-flight scan. Workers exit after their current probe.
  void cancel() {
    _generation++;
  }

  /// Computes the `/24` probe list from the device's local private Wi-Fi/LAN
  /// interfaces, excluding VPN/cellular/virtual bridges and this device's own
  /// addresses.
  @visibleForTesting
  static List<InternetAddress> candidateTargets(
    List<NetworkInterface> interfaces, {
    int maxSubnets = 2,
  }) {
    final sorted = [...interfaces]
      ..sort((a, b) => interfacePriority(a.name).compareTo(interfacePriority(b.name)));

    final seenPrefixes = <String>{};
    final out = <InternetAddress>[];

    for (final iface in sorted) {
      if (interfacePriority(iface.name) >= 2) continue; // Skip VPN/cellular/virtual.
      for (final addr in iface.addresses) {
        if (addr.type != InternetAddressType.IPv4 || !MulticastDiscovery.isPrivate(addr)) {
          continue;
        }
        final b = addr.rawAddress;
        final prefix = '${b[0]}.${b[1]}.${b[2]}';
        if (!seenPrefixes.add(prefix)) continue;
        final ownHost = b[3];

        // Probe outward from our own host octet first (DHCP leases tend to
        // cluster sequentially), then cover the rest of 1..254.
        for (var delta = 1; delta < 255; delta++) {
          final up = ownHost + delta;
          if (up <= 254) {
            out.add(InternetAddress.fromRawAddress(Uint8List.fromList([b[0], b[1], b[2], up])));
          }
          final down = ownHost - delta;
          if (down >= 1) {
            out.add(InternetAddress.fromRawAddress(Uint8List.fromList([b[0], b[1], b[2], down])));
          }
        }
        if (seenPrefixes.length >= maxSubnets) return out;
      }
    }
    return out;
  }

  /// Probes LAN hosts (or [targets] in tests) on [targetPort] and invokes
  /// [onFound] as each verified HTTPS peer replies.
  Future<List<DiscoveredDevice>> scan({
    void Function(DiscoveredDevice device)? onFound,
    List<InternetAddress>? targets,
    int? targetPort,
  }) async {
    if (_scanning) return const [];
    _scanning = true;
    final gen = ++_generation;
    final found = <DiscoveredDevice>[];
    final seenFingerprints = <String>{};

    try {
      final list = targets ??
          candidateTargets(
            await NetworkInterface.list(type: InternetAddressType.IPv4),
            maxSubnets: maxSubnets,
          );
      if (list.isEmpty || gen != _generation) return const [];

      final probePort = targetPort ?? port;
      final payload = jsonEncode(self.toJson());
      var cursor = 0;

      Future<void> worker() async {
        while (gen == _generation) {
          final index = cursor++;
          if (index >= list.length) return;
          final target = list[index];
          final device = await _probeHost(target, probePort, payload);
          if (gen != _generation) return;
          if (device != null && seenFingerprints.add(device.info.fingerprint)) {
            found.add(device);
            onFound?.call(device);
          }
        }
      }

      final workerCount = list.length < concurrency ? list.length : concurrency;
      await Future.wait([for (var i = 0; i < workerCount; i++) worker()]);
    } catch (_) {
      // Network interface listing failed (e.g. Wi-Fi off).
    } finally {
      _scanning = false;
    }
    return found;
  }

  Future<DiscoveredDevice?> _probeHost(
    InternetAddress address,
    int targetPort,
    String selfPayload,
  ) async {
    String? seenFingerprint;
    final client = HttpClient()
      ..connectionTimeout = timeout
      ..badCertificateCallback = (cert, host, port) {
        final fp = DeviceIdentity.fingerprintOfDer(cert.der);
        seenFingerprint = fp;
        return fp.length == 64;
      };
    try {
      final request = await client
          .postUrl(
            Uri(
              scheme: 'https',
              host: address.address,
              port: targetPort,
              path: '$localSendApiPrefix/register',
            ),
          )
          .timeout(timeout);
      request.headers.contentType = ContentType.json;
      request.write(selfPayload);
      final response = await request.close().timeout(timeout);
      if (response.statusCode != 200) {
        await response.drain<void>();
        return null;
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(timeout)) {
        if (builder.length + chunk.length > 16 * 1024) return null;
        builder.add(chunk);
      }
      final json = jsonDecode(utf8.decode(builder.takeBytes(), allowMalformed: true));
      if (json is! Map<String, dynamic>) return null;
      final peer = DeviceInfo.fromJson({
        ...json,
        'port': targetPort,
        'protocol': ProtocolScheme.https.name,
      });
      if (peer.fingerprint.isEmpty || seenFingerprint == null) return null;
      // Cryptographically bind the advertised fingerprint to the TLS cert.
      if (peer.fingerprint.toLowerCase() != seenFingerprint) return null;
      if (peer.fingerprint.toLowerCase() == self.fingerprint.toLowerCase()) return null;
      return DiscoveredDevice(peer, address);
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
