import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zajel/core/discovery/multicast_discovery.dart';
import 'package:zajel/core/discovery/subnet_scanner.dart';
import 'package:zajel/core/security/device_identity.dart';
import 'package:zajel/core/transfer/protocol_models.dart';
import 'package:zajel/core/transfer/receive_server.dart';

void main() {
  group('SubnetScanner', () {
    test('discovers a real HTTPS ReceiveServer and registers itself back', () async {
      final receiverIdentity = DeviceIdentity.generate();
      final scannerIdentity = DeviceIdentity.generate();
      final tempDir = await Directory.systemTemp.createTemp('zajel_subnet_test_');
      addTearDown(() => tempDir.delete(recursive: true));

      final registered = <DeviceInfo>[];
      final receiverDevice = DeviceInfo(
        alias: 'المستقبل',
        fingerprint: receiverIdentity.fingerprint,
        deviceType: DeviceType.mobile,
      );
      final server = ReceiveServer(
        identity: receiverIdentity,
        device: receiverDevice,
        downloadDirectory: tempDir,
        onIncoming: (_) async => null,
        onDeviceRegistered: (peer, _) => registered.add(peer),
      );
      await server.start(address: InternetAddress.loopbackIPv4, port: 0);
      addTearDown(server.stop);

      final scannerDevice = DeviceInfo(
        alias: 'المرسل',
        fingerprint: scannerIdentity.fingerprint,
        port: 53319,
      );
      final scanner = SubnetScanner(
        self: scannerDevice,
        port: server.port,
        timeout: const Duration(seconds: 2),
      );

      final foundViaCallback = <DiscoveredDevice>[];
      final results = await scanner.scan(
        targets: [InternetAddress.loopbackIPv4],
        targetPort: server.port,
        onFound: foundViaCallback.add,
      );

      expect(results, hasLength(1));
      expect(foundViaCallback, hasLength(1));
      expect(results.single.info.alias, 'المستقبل');
      expect(results.single.info.fingerprint, receiverIdentity.fingerprint);
      expect(results.single.info.port, server.port);
      expect(results.single.info.protocol, ProtocolScheme.https);

      // Because probe sends POST /register, the receiver also learned about the scanner.
      expect(registered, hasLength(1));
      expect(registered.single.alias, 'المرسل');
      expect(registered.single.fingerprint, scannerIdentity.fingerprint);
    });

    test('rejects a peer whose advertised fingerprint does not match its TLS certificate', () async {
      final realIdentity = DeviceIdentity.generate();
      final spoofedIdentity = DeviceIdentity.generate();
      final scannerIdentity = DeviceIdentity.generate();

      final server = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        realIdentity.toSecurityContext(),
      );
      addTearDown(() => server.close(force: true));
      server.listen((req) async {
        await req.drain<void>();
        req.response
          ..statusCode = 200
          ..headers.contentType = ContentType.json
          ..write(
            jsonEncode(
              DeviceInfo(
                alias: 'Spoofer',
                fingerprint: spoofedIdentity.fingerprint, // mismatch!
                port: server.port,
              ).toInfoJson(),
            ),
          );
        await req.response.close();
      });

      final scanner = SubnetScanner(
        self: DeviceInfo(alias: 'Scanner', fingerprint: scannerIdentity.fingerprint),
        port: server.port,
        timeout: const Duration(seconds: 2),
      );
      final results = await scanner.scan(
        targets: [InternetAddress.loopbackIPv4],
        targetPort: server.port,
      );
      expect(results, isEmpty);
    });

    test('skips own fingerprint if scanner probes itself', () async {
      final identity = DeviceIdentity.generate();
      final tempDir = await Directory.systemTemp.createTemp('zajel_subnet_self_');
      addTearDown(() => tempDir.delete(recursive: true));

      final selfInfo = DeviceInfo(alias: 'Self', fingerprint: identity.fingerprint);
      final server = ReceiveServer(
        identity: identity,
        device: selfInfo,
        downloadDirectory: tempDir,
        onIncoming: (_) async => null,
      );
      await server.start(address: InternetAddress.loopbackIPv4, port: 0);
      addTearDown(server.stop);

      final scanner = SubnetScanner(
        self: selfInfo,
        port: server.port,
        timeout: const Duration(seconds: 2),
      );
      final results = await scanner.scan(
        targets: [InternetAddress.loopbackIPv4],
        targetPort: server.port,
      );
      expect(results, isEmpty);
    });

    test('candidateTargets expands /24 outward from own IP and skips VPNs', () {
      final targets = SubnetScanner.candidateTargets([
        _FakeInterface('tun0', [InternetAddress('10.8.0.5')]),
        _FakeInterface('wlan0', [InternetAddress('192.168.1.50')]),
      ]);
      expect(targets, hasLength(253));
      expect(targets.any((a) => a.address == '192.168.1.50'), isFalse);
      expect(targets.any((a) => a.address.startsWith('10.8.0.')), isFalse);
      // Outward from .50 starts with .51 and .49.
      expect(targets[0].address, '192.168.1.51');
      expect(targets[1].address, '192.168.1.49');
    });
  });
}

class _FakeInterface implements NetworkInterface {
  _FakeInterface(this.name, this.addresses);
  @override
  final String name;
  @override
  final List<InternetAddress> addresses;
  @override
  int get index => 0;
}
