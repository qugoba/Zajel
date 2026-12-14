import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:zajel/core/discovery/mdns_discovery.dart';
import 'package:zajel/core/transfer/protocol_models.dart';

void main() {
  group('MdnsDiscovery wire codec', () {
    test('builds and parses a PTR browse query packet', () {
      final bytes = buildQueryPacket(localSendMdnsService);
      final packet = parseMdnsPacket(bytes);
      expect(packet, isNotNull);
      expect(packet!.isResponse, isFalse);
      expect(packet.questions, hasLength(1));
      expect(packet.questions.single.name, localSendMdnsService);
      expect(packet.questions.single.type, dnsTypePtr);
    });

    test('builds and parses an announcement with Arabic alias, TXT, SRV, and A', () {
      final fp = List.filled(64, 'a').join();
      final bytes = buildAnnouncementPacket(
        serviceType: localSendMdnsService,
        instanceName: 'zajel-aaaaaaaaaaaa.$localSendMdnsService',
        hostName: 'zajel-aaaaaaaaaaaa.local',
        port: 53317,
        txt: {
          'alias': 'هاتف أحمد',
          'fp': fp,
          'port': '53317',
          'protocol': 'https',
          'deviceType': 'mobile',
          'deviceModel': 'Pixel 8',
          'version': '2.1',
        },
        addresses: [InternetAddress('192.168.1.42')],
        ttl: 120,
      );

      final packet = parseMdnsPacket(bytes);
      expect(packet, isNotNull);
      expect(packet!.isResponse, isTrue);
      expect(packet.answers, hasLength(4));

      final peers = extractPeers(
        records: packet.answers,
        serviceType: localSendMdnsService,
        fallbackAddress: InternetAddress('192.168.1.99'),
      );
      expect(peers, hasLength(1));
      final peer = peers.single;
      expect(peer.alias, 'هاتف أحمد');
      expect(peer.fingerprint, fp);
      expect(peer.port, 53317);
      expect(peer.address.address, '192.168.1.42');
      expect(peer.protocol, ProtocolScheme.https);
      expect(peer.deviceType, DeviceType.mobile);
      expect(peer.deviceModel, 'Pixel 8');
    });

    test('ignores goodbye records with TTL 0', () {
      final fp = List.filled(64, 'b').join();
      final bytes = buildAnnouncementPacket(
        serviceType: localSendMdnsService,
        instanceName: 'zajel-bbbbbbbbbbbb.$localSendMdnsService',
        hostName: 'zajel-bbbbbbbbbbbb.local',
        port: 53317,
        txt: {'alias': 'Bye', 'fp': fp, 'protocol': 'https'},
        addresses: [InternetAddress('10.0.0.5')],
        ttl: 0,
      );
      final packet = parseMdnsPacket(bytes)!;
      final peers = extractPeers(
        records: packet.answers,
        serviceType: localSendMdnsService,
        fallbackAddress: InternetAddress('10.0.0.5'),
      );
      expect(peers, isEmpty);
    });

    test('falls back to datagram sender address when A record is omitted', () {
      final bytes = buildAnnouncementPacket(
        serviceType: localSendMdnsService,
        instanceName: 'localsend-peer.$localSendMdnsService',
        hostName: 'localsend-peer.local',
        port: 53317,
        txt: const {'alias': 'Desktop'},
        addresses: const [],
        ttl: 120,
      );
      final packet = parseMdnsPacket(bytes)!;
      final peers = extractPeers(
        records: packet.answers,
        serviceType: localSendMdnsService,
        fallbackAddress: InternetAddress('192.168.43.10'),
      );
      expect(peers, hasLength(1));
      expect(peers.single.address.address, '192.168.43.10');
      expect(peers.single.fingerprint, isNull);
    });

    test('decodes RFC 1035 compressed names and guards against pointer loops', () {
      // Valid packet with compression pointer in second question pointing to offset 12.
      final valid = Uint8List.fromList([
        0, 0, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, // Header: 2 questions
        10, ...'_localsend'.codeUnits,
        4, ...'_tcp'.codeUnits,
        5, ...'local'.codeUnits,
        0,
        0, 12, 0, 1, // Q1: PTR IN
        0xC0, 12, // Q2: pointer to offset 12
        0, 12, 0, 1,
      ]);
      final parsed = parseMdnsPacket(valid);
      expect(parsed, isNotNull);
      expect(parsed!.questions, hasLength(2));
      expect(parsed.questions[1].name, localSendMdnsService);

      // Malicious self-pointing compression loop at offset 12.
      final loop = Uint8List.fromList([
        0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0,
        0xC0, 12, // points to itself!
        0, 12, 0, 1,
      ]);
      expect(parseMdnsPacket(loop), isNull);
    });

    test('rejects truncated and malformed packets safely', () {
      expect(parseMdnsPacket(Uint8List(0)), isNull);
      expect(parseMdnsPacket(Uint8List(11)), isNull);
      // Claims 1 question but has no bytes after header.
      expect(
        parseMdnsPacket(Uint8List.fromList([0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0])),
        isNull,
      );
    });
  });
}
