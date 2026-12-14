import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zajel/core/transfer/protocol_models.dart';
import 'package:zajel/core/transfer/send_client.dart';
import 'package:zajel/core/transfer/transfer_providers.dart';
import 'package:zajel/core/transport/pairing_payload.dart';

/// AUDIT.md E9 (errors the screen can translate) and E8 (a name the QR code takes).
void main() {
  group('send errors become codes, never raw text', () {
    test('what the receiver answered', () {
      expect(sendErrorCode(const SendException('x', statusCode: 403)), 'declined');
      expect(sendErrorCode(const SendException('x', statusCode: 409)), 'busy');
      expect(sendErrorCode(const SendException('x', statusCode: 507)), 'nospace');
      expect(sendErrorCode(const SendException('Checksum mismatch', statusCode: 422)), 'damaged');
      expect(sendErrorCode(const SendException('Invalid token', statusCode: 401)), 'refused');
      expect(sendErrorCode(const SendException('Unknown session', statusCode: 404)), 'refused');
      expect(sendErrorCode(const SendException('Size mismatch', statusCode: 400)), 'refused');
      expect(sendErrorCode(const SendException('Chunk failed', statusCode: 500)), 'interrupted');
      expect(sendErrorCode(const SendException('Archive upload failed')), 'interrupted');
      expect(sendErrorCode(const SendException('Odd', statusCode: 418)), 'failed');
    });

    test('what the connection did', () {
      expect(sendErrorCode(const SocketException('refused')), 'unreachable');
      expect(
        sendErrorCode(const SocketException('Network is unreachable'), started: true),
        'interrupted',
        reason: 'lost on the way, as when Wi-Fi goes off mid-transfer',
      );
      expect(sendErrorCode(const HandshakeException('x'), started: true), 'unreachable');
      expect(sendErrorCode(const HandshakeException('wrong certificate')), 'unreachable');
      expect(sendErrorCode(TimeoutException('Chunk upload stalled')), 'interrupted');
      expect(sendErrorCode(const HttpException('Connection closed while receiving data')), 'interrupted');
      expect(sendErrorCode(StateError('something else')), 'failed');
    });

    test('no code carries the English message', () {
      final codes = {
        sendErrorCode(const SendException('Archive upload failed')),
        sendErrorCode(StateError('Bad state: something else')),
        sendErrorCode(const SendException('Size mismatch', statusCode: 400)),
      };
      for (final code in codes) {
        expect(code, isNot(contains(' ')));
      }
    });
  });

  group('device names fit the QR code', () {
    test('short names are only trimmed', () {
      expect(limitAlias('  جوال أحمد  '), 'جوال أحمد');
    });

    test('long names are cut to the limit, never inside an emoji', () {
      final long = 'ا' * 39 + '😀😀😀';
      final cut = limitAlias(long);
      expect(cut.length, lessThanOrEqualTo(maxAliasLength));
      expect(cut, 'ا' * 39, reason: 'the emoji needs two code units and only one is left');
      expect(limitAlias('x' * 100), 'x' * maxAliasLength);
    });

    test('a QR code with the longest name still reads back', () {
      final payload = PairingPayload(
        ssid: 'DIRECT-zj-abc123',
        passphrase: 'secretsecret1234',
        ip: '192.168.49.1',
        port: 53317,
        fingerprint: List.filled(64, 'a').join(),
        token: 'tokentokentokentoken',
        pin: '123456',
        alias: limitAlias('😀' * 60),
      );
      final back = PairingPayload.parse(payload.encode());
      expect(back.alias, payload.alias);
    });
  });
}
