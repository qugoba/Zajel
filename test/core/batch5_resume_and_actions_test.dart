import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zajel/core/security/device_identity.dart';
import 'package:zajel/core/transfer/localsend_service.dart';
import 'package:zajel/core/transfer/protocol_models.dart';
import 'package:zajel/core/transfer/receive_server.dart';
import 'package:zajel/core/transfer/send_client.dart';

import '../support/transfer_harness.dart';

const _mib = 1024 * 1024;

void main() {
  late Directory source;
  late Directory downloads;

  setUp(() async {
    source = await createTestDir('zajel_batch5_src_');
    downloads = await createTestDir('zajel_batch5_dl_');
  });

  tearDown(() async {
    await deleteTestDir(source);
    await deleteTestDir(downloads);
  });

  Future<SendFile> makeFile(String name, int size, {int seed = 1}) async =>
      SendFile.fromPath(
        (await writeTestFile(source, name, size, seed: seed)).path,
        id: name,
      );

  group('A8: cross-session resume (24h sidecar)', () {
    test('resumes across a new session after idle timeout without resending arrived chunks', () async {
      final server = ReceiveServer(
        identity: receiverIdentity,
        device: DeviceInfo(alias: 'Receiver', fingerprint: receiverIdentity.fingerprint),
        downloadDirectory: downloads,
        sessionIdleTimeout: const Duration(milliseconds: 1200),
        resumeExpiry: const Duration(hours: 24),
        onIncoming: (t) async => t.files.keys.toSet(),
      );
      await server.start(address: InternetAddress.loopbackIPv4, port: 0);
      addTearDown(server.stop);

      final ended = <SessionEnded>[];
      final sub = server.events.listen((e) {
        if (e is SessionEnded) ended.add(e);
      });
      addTearDown(sub.cancel);

      final file = await makeFile('movie.mp4', 4 * _mib, seed: 7);
      final sender = SendClient(
        self: DeviceInfo(alias: 'Sender', fingerprint: senderIdentity.fingerprint),
      );

      // Session 1: upload first 2 MiB via direct chunk POSTs, then go silent.
      final session1 = await sender.prepareUpload(
        address: InternetAddress.loopbackIPv4,
        port: server.port,
        files: [file],
        expectedFingerprint: receiverIdentity.fingerprint,
      );
      expect(session1.resumableFiles, isEmpty);

      final client = HttpClient()
        ..badCertificateCallback = (cert, _, _) =>
            DeviceIdentity.fingerprintOfDer(cert.der) == receiverIdentity.fingerprint.toLowerCase();
      for (final offset in [0, _mib]) {
        final chunkBytes = await file.file.openRead(offset, offset + _mib).expand((b) => b).toList();
        final req = await client.postUrl(
          Uri(
            scheme: 'https',
            host: InternetAddress.loopbackIPv4.address,
            port: server.port,
            path: '$localSendApiPrefix/upload',
            queryParameters: {
              'sessionId': session1.sessionId,
              'fileId': file.id,
              'token': session1.tokens[file.id]!,
              'offset': '$offset',
            },
          ),
        );
        req.headers.contentLength = _mib;
        req.add(chunkBytes);
        final resp = await req.close();
        await resp.drain<void>();
        expect(resp.statusCode, 200);
      }
      client.close(force: true);

      // Wait for idle timeout to end session 1 and park partial file.
      for (var i = 0; i < 80 && ended.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(ended, hasLength(1));
      expect(ended.single.cancelled, isTrue);

      // Session 2: brand-new prepareUpload from the same sender adopts parked data.
      final session2 = await sender.prepareUpload(
        address: InternetAddress.loopbackIPv4,
        port: server.port,
        files: [file],
        expectedFingerprint: receiverIdentity.fingerprint,
      );
      expect(session2.sessionId, isNot(session1.sessionId));
      expect(session2.resumableFiles, contains(file.id));

      final reported = <int>[];
      await sender.upload(
        session: session2,
        files: [file],
        options: const UploadOptions(chunkSize: 1 * _mib, parallel: 2),
        onProgress: (_, sent) => reported.add(sent),
      );

      // First progress report reflects the 2 MiB already on disk!
      expect(reported.first, 2 * _mib);
      expect(reported.last, 4 * _mib);
      final received = File('${downloads.path}/movie.mp4');
      expect(await received.length(), file.size);
      expect(await sha256OfFile(received), await sha256OfFile(file.file));
    });

    test('different sender fingerprint cannot adopt another sender partial file', () async {
      final server = ReceiveServer(
        identity: receiverIdentity,
        device: DeviceInfo(alias: 'Receiver', fingerprint: receiverIdentity.fingerprint),
        downloadDirectory: downloads,
        sessionIdleTimeout: const Duration(milliseconds: 800),
        onIncoming: (t) async => t.files.keys.toSet(),
      );
      await server.start(address: InternetAddress.loopbackIPv4, port: 0);
      addTearDown(server.stop);

      final ended = Completer<void>();
      final sub = server.events.listen((e) {
        if (e is SessionEnded && !ended.isCompleted) ended.complete();
      });
      addTearDown(sub.cancel);

      final file = await makeFile('secret.bin', 3 * _mib, seed: 8);
      final senderA = SendClient(
        self: DeviceInfo(alias: 'A', fingerprint: senderIdentity.fingerprint),
      );
      final s1 = await senderA.prepareUpload(
        address: InternetAddress.loopbackIPv4,
        port: server.port,
        files: [file],
        expectedFingerprint: receiverIdentity.fingerprint,
      );

      final client = HttpClient()
        ..badCertificateCallback = (cert, _, _) =>
            DeviceIdentity.fingerprintOfDer(cert.der) == receiverIdentity.fingerprint.toLowerCase();
      final req = await client.postUrl(
        Uri(
          scheme: 'https',
          host: InternetAddress.loopbackIPv4.address,
          port: server.port,
          path: '$localSendApiPrefix/upload',
          queryParameters: {
            'sessionId': s1.sessionId,
            'fileId': file.id,
            'token': s1.tokens[file.id]!,
            'offset': '0',
          },
        ),
      );
      req.headers.contentLength = _mib;
      req.add(List.filled(_mib, 5));
      await (await req.close()).drain<void>();
      client.close(force: true);

      await ended.future.timeout(const Duration(seconds: 3));

      final otherIdentity = DeviceIdentity.generate();
      final senderB = SendClient(
        self: DeviceInfo(alias: 'B', fingerprint: otherIdentity.fingerprint),
      );
      final s2 = await senderB.prepareUpload(
        address: InternetAddress.loopbackIPv4,
        port: server.port,
        files: [file],
        expectedFingerprint: receiverIdentity.fingerprint,
      );
      expect(s2.resumableFiles, isEmpty);
    });

    test('prunes expired parked resume files on server start', () async {
      final resumeDir = Directory('${downloads.path}/.zajel-resume');
      await resumeDir.create(recursive: true);
      final oldJson = File('${resumeDir.path}/expired123.json');
      final oldPart = File('${resumeDir.path}/expired123.part');
      await oldPart.writeAsBytes([1, 2, 3, 4]);
      await oldJson.writeAsString(
        jsonEncode({
          'senderFingerprint': senderIdentity.fingerprint,
          'fileName': 'old.bin',
          'size': 4096,
          'ranges': [[0, 1024]],
          'updatedAtMs': DateTime.now()
              .subtract(const Duration(hours: 25))
              .millisecondsSinceEpoch,
        }),
      );

      final server = ReceiveServer(
        identity: receiverIdentity,
        device: DeviceInfo(alias: 'Receiver', fingerprint: receiverIdentity.fingerprint),
        downloadDirectory: downloads,
        resumeExpiry: const Duration(hours: 24),
        onIncoming: (_) async => null,
      );
      await server.start(address: InternetAddress.loopbackIPv4, port: 0);
      addTearDown(server.stop);

      // Give the async startup prune a moment to finish.
      for (var i = 0; i < 40 && oldJson.existsSync(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
      expect(oldJson.existsSync(), isFalse);
      expect(oldPart.existsSync(), isFalse);
    });
  });

  group('A6: direct accept/decline notification action wiring', () {
    test('respondToIncoming accepts and declines pending transfers cleanly', () async {
      final service = await LocalSendService.start(
        identity: receiverIdentity,
        alias: 'Receiver',
        downloadDirectory: downloads,
        port: 53461,
      );
      addTearDown(service.stop);

      final file = await makeFile('hello.txt', 1024, seed: 3);
      final sender = SendClient(
        self: DeviceInfo(alias: 'Sender', fingerprint: senderIdentity.fingerprint),
      );

      // 1. Accept via respondToIncoming(accept: true)
      final firstIncoming = service.incoming.first;
      final prepareAccept = sender.prepareUpload(
        address: InternetAddress.loopbackIPv4,
        port: service.device.port,
        files: [file],
        expectedFingerprint: receiverIdentity.fingerprint,
      );
      await firstIncoming;
      expect(service.respondToIncoming(accept: true), isTrue);
      final session = await prepareAccept;
      expect(session.tokens, contains(file.id));
      await sender.cancel(session);

      // 2. Decline via respondToIncoming(accept: false)
      final secondIncoming = service.incoming.first;
      final prepareDecline = sender.prepareUpload(
        address: InternetAddress.loopbackIPv4,
        port: service.device.port,
        files: [file],
        expectedFingerprint: receiverIdentity.fingerprint,
      );
      await secondIncoming;
      expect(service.respondToIncoming(accept: false), isTrue);
      await expectLater(
        prepareDecline,
        throwsA(isA<SendException>().having((e) => e.declined, 'declined', isTrue)),
      );
      // No active incoming request left.
      expect(service.respondToIncoming(accept: true), isFalse);
    });
  });
}
