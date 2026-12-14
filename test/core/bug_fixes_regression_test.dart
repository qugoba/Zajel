import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zajel/core/logging/app_log.dart';
import 'package:zajel/core/security/device_identity.dart';
import 'package:zajel/core/security/file_name_sanitizer.dart';
import 'package:zajel/core/theme/app_theme.dart';
import 'package:zajel/core/transfer/localsend_service.dart';
import 'package:zajel/core/transfer/protocol_models.dart';
import 'package:zajel/core/transfer/range_set.dart';
import 'package:zajel/core/transfer/receive_server.dart';
import 'package:zajel/core/transfer/receive_tracker.dart';
import 'package:zajel/core/transfer/send_client.dart';
import 'package:zajel/core/transfer/transfer_providers.dart';
import 'package:zajel/core/transfer/web_share_page.dart';
import 'package:zajel/core/transfer/web_share_server.dart';
import 'package:zajel/core/transport/pairing_payload.dart';
import 'package:zajel/core/transport/transport_manager.dart';
import 'package:zajel/features/qr/qr_host.dart';

import '../support/fake_transport_backend.dart';
import '../support/transfer_harness.dart';

const _webStrings = WebPageStrings(
  title: 'Zajel',
  warning: 'HTTP',
  downloads: 'Downloads',
  uploads: 'Uploads',
  choose: 'Choose',
  send: 'Send',
  waiting: 'Waiting',
  done: 'Done',
  declined: 'Declined',
  busy: 'Busy',
  failed: 'Failed',
  pin: 'PIN',
  noFiles: 'None',
);

class _DelayedHotspotBackend extends FakeTransportBackend {
  final hotspotGate = Completer<void>();

  @override
  Future<NetworkCredentials> startHotspot() async {
    calls.add('startHotspot');
    await hotspotGate.future;
    return const NetworkCredentials(ssid: 'AndroidShare_1', passphrase: 'password123');
  }
}

void main() {
  group('security and DoS hardening', () {
    late Directory downloads;
    late Directory source;
    ReceiveServer? server;

    setUp(() async {
      downloads = await createTestDir('zajel_reg_dl_');
      source = await createTestDir('zajel_reg_src_');
    });

    tearDown(() async {
      await server?.stop();
      server = null;
      await deleteTestDir(downloads);
      await deleteTestDir(source);
    });

    Future<ReceiveServer> startServer({
      String? pin,
      int? free,
      bool doubleSpaceForPublish = false,
    }) async {
      final s = ReceiveServer(
        identity: receiverIdentity,
        device: DeviceInfo(alias: 'Receiver', fingerprint: receiverIdentity.fingerprint),
        downloadDirectory: downloads,
        onIncoming: (t) async => t.files.keys.toSet(),
        pin: pin,
        doubleSpaceForPublish: doubleSpaceForPublish,
        freeSpace: free == null ? null : () async => free,
      );
      await s.start(port: 0, address: InternetAddress.loopbackIPv4);
      return server = s;
    }

    test('BUG-09: _uploadWhole cuts off an oversized chunked upload mid-stream', () async {
      final s = await startServer();
      final client = HttpClient()..badCertificateCallback = (_, _, _) => true;
      addTearDown(() => client.close(force: true));

      final prep = await client.postUrl(
        Uri.parse('https://127.0.0.1:${s.port}$localSendApiPrefix/prepare-upload'),
      );
      prep.headers.contentType = ContentType.json;
      prep.write(jsonEncode({
        'info': {'alias': 'Sender', 'fingerprint': senderIdentity.fingerprint},
        'files': {
          'f1': {'id': 'f1', 'fileName': 'tiny.txt', 'size': 10, 'fileType': 'text/plain'},
        },
      }));
      final prepResp = await prep.close();
      final parsed = jsonDecode(await utf8.decodeStream(prepResp)) as Map<String, dynamic>;
      final sessionId = parsed['sessionId'] as String;
      final token = (parsed['files'] as Map)['f1'] as String;

      // Stream 256 KB with chunked transfer encoding for a file declared as 10 bytes.
      final upload = await client.postUrl(
        Uri.parse(
          'https://127.0.0.1:${s.port}$localSendApiPrefix/upload'
          '?sessionId=$sessionId&fileId=f1&token=$token',
        ),
      );
      upload.headers.chunkedTransferEncoding = true;
      upload.add(List.filled(256 * 1024, 65));
      int? status;
      try {
        final resp = await upload.close();
        status = resp.statusCode;
        await resp.drain<void>();
      } on SocketException {
        // Server may reset the socket immediately once the limit is exceeded.
      } on HttpException {
        // Same as above.
      }
      if (status != null) expect(status, 400);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(downloads.listSync(recursive: true), isEmpty);
    });

    test('BUG-05: doubleSpaceForPublish reserves batch + largest file on Android', () async {
      final s = await startServer(free: 1500, doubleSpaceForPublish: true);
      final sender = SendClient(
        self: DeviceInfo(alias: 'Sender', fingerprint: senderIdentity.fingerprint),
      );
      final tooBig = await SendFile.fromPath(
        (await writeTestFile(source, 'a.bin', 1000)).path,
        id: 'a',
      );
      await expectLater(
        sender.prepareUpload(
          address: InternetAddress.loopbackIPv4,
          port: s.port,
          files: [tooBig],
          expectedFingerprint: receiverIdentity.fingerprint,
        ),
        throwsA(isA<SendException>().having((e) => e.noSpace, 'noSpace', isTrue)),
      );

      final fits = await SendFile.fromPath(
        (await writeTestFile(source, 'b.bin', 700)).path,
        id: 'b',
      );
      final session = await sender.prepareUpload(
        address: InternetAddress.loopbackIPv4,
        port: s.port,
        files: [fits],
        expectedFingerprint: receiverIdentity.fingerprint,
      );
      expect(session.tokens, contains('b'));
    });

    test('BUG-13: /zajel/benchmark refuses during an active transfer and enforces PIN', () async {
      final s = await startServer(pin: '4321');
      final client = HttpClient()..badCertificateCallback = (_, _, _) => true;
      addTearDown(() => client.close(force: true));

      // No PIN -> 401
      final unauth = await client.postUrl(
        Uri.parse('https://127.0.0.1:${s.port}$zajelBenchmarkRoute'),
      );
      unauth.add(const [1, 2, 3]);
      final unauthResp = await unauth.close();
      await unauthResp.drain<void>();
      expect(unauthResp.statusCode, 401);

      // Start an active session with correct PIN
      final sender = SendClient(
        self: DeviceInfo(alias: 'Sender', fingerprint: senderIdentity.fingerprint),
      );
      final f = await SendFile.fromPath((await writeTestFile(source, 'x.bin', 100)).path, id: 'x');
      await sender.prepareUpload(
        address: InternetAddress.loopbackIPv4,
        port: s.port,
        files: [f],
        expectedFingerprint: receiverIdentity.fingerprint,
        pin: '4321',
      );

      // Benchmark while session is active -> 409
      final busy = await client.postUrl(
        Uri.parse('https://127.0.0.1:${s.port}$zajelBenchmarkRoute?pin=4321'),
      );
      busy.add(const [1, 2, 3]);
      final busyResp = await busy.close();
      await busyResp.drain<void>();
      expect(busyResp.statusCode, 409);
    });

    test('malformed prepare-upload schema returns 400 instead of 500', () async {
      final s = await startServer();
      final client = HttpClient()..badCertificateCallback = (_, _, _) => true;
      addTearDown(() => client.close(force: true));

      final req = await client.postUrl(
        Uri.parse('https://127.0.0.1:${s.port}$localSendApiPrefix/prepare-upload'),
      );
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode({'info': 'not-an-object', 'files': []}));
      final resp = await req.close();
      await resp.drain<void>();
      expect(resp.statusCode, 400);
    });

    test('BUG-14: WebShare _prepareDownload enforces PIN lockout after 5 wrong attempts', () async {
      final info = DeviceInfo(alias: 'Host', fingerprint: receiverIdentity.fingerprint);
      final receiver = ReceiveServer(
        identity: receiverIdentity,
        device: info,
        downloadDirectory: downloads,
        onIncoming: (t) async => t.files.keys.toSet(),
        pin: '9876',
      );
      final web = WebShareServer(
        device: info,
        receiver: receiver,
        strings: _webStrings,
        rtl: false,
      );
      await web.start(address: InternetAddress.loopbackIPv4, port: 0);
      addTearDown(() async {
        await web.stop();
        await receiver.stop();
      });

      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      Future<int> tryPin(String pin) async {
        final req = await client.postUrl(
          Uri(
            scheme: 'http',
            host: '127.0.0.1',
            port: web.port,
            path: '$localSendApiPrefix/prepare-download',
            queryParameters: {'t': web.token, 'pin': pin},
          ),
        );
        final resp = await req.close();
        await resp.drain<void>();
        return resp.statusCode;
      }

      for (var i = 0; i < ReceiveServer.maxPinAttempts; i++) {
        expect(await tryPin('0000'), 401);
      }
      expect(await tryPin('9876'), 429, reason: 'locked out even with the right PIN');
    });
  });

  group('Web Share receive pipeline (BUG-01)', () {
    test('browser uploads reach receiveEvents and ReceiveTracker', () async {
      final downloads = await createTestDir('zajel_web_pipe_');
      addTearDown(() => deleteTestDir(downloads));
      final service = await LocalSendService.start(
        identity: receiverIdentity,
        alias: 'Host',
        downloadDirectory: downloads,
        port: 53471,
      );
      addTearDown(service.stop);

      final events = <ReceiveEvent>[];
      final eventsSub = service.receiveEvents.listen(events.add);
      addTearDown(eventsSub.cancel);
      final incomingSub = service.incoming.listen((p) => p.accept());
      addTearDown(incomingSub.cancel);

      final status = await service.startWebShare(
        files: const [],
        strings: _webStrings,
        rtl: false,
      );
      expect(status.url, isNotNull);

      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final base = status.url!;
      final token = base.queryParameters['t']!;

      final prep = await client.postUrl(
        Uri(
          scheme: 'http',
          host: '127.0.0.1',
          port: base.port,
          path: '$localSendApiPrefix/prepare-upload',
          queryParameters: {'t': token},
        ),
      );
      prep.headers.contentType = ContentType.json;
      prep.write(jsonEncode({
        'info': {
          'alias': 'Browser',
          'version': '2.0',
          'deviceType': 'web',
          'fingerprint': 'web-9',
          'protocol': 'http',
        },
        'files': {
          'f0': {'id': 'f0', 'fileName': 'from_browser.txt', 'size': 5, 'fileType': 'text/plain'},
        },
      }));
      final prepResp = await prep.close();
      expect(prepResp.statusCode, 200);
      final session = jsonDecode(await utf8.decodeStream(prepResp)) as Map<String, dynamic>;

      final up = await client.postUrl(
        Uri(
          scheme: 'http',
          host: '127.0.0.1',
          port: base.port,
          path: '$localSendApiPrefix/upload',
          queryParameters: {
            't': token,
            'sessionId': session['sessionId'] as String,
            'fileId': 'f0',
            'token': (session['files'] as Map)['f0'] as String,
          },
        ),
      );
      up.add(utf8.encode('hello'));
      final upResp = await up.close();
      await upResp.drain<void>();
      expect(upResp.statusCode, 200);

      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(events.whereType<SessionStarted>(), hasLength(1));
      expect(events.whereType<FileReceived>(), hasLength(1));
      expect(events.whereType<SessionEnded>(), hasLength(1));
      expect(service.receive.current?.files.single.status, ReceiveFileStatus.saved);
      expect(File('${downloads.path}/from_browser.txt').readAsStringSync(), 'hello');
    });
  });

  group('lifecycle, QR, and PIN fixes', () {
    test('BUG-22: QrHostNotifier stops hotspot if disposed while starting', () async {
      final dir = await createTestDir('zajel_qr_dispose_');
      addTearDown(() => deleteTestDir(dir));
      final service = await LocalSendService.start(
        identity: receiverIdentity,
        alias: 'Host',
        downloadDirectory: dir,
        port: 53475,
      );
      addTearDown(service.stop);

      final backend = _DelayedHotspotBackend();
      final manager = TransportManager(
        backend,
        addressPoll: const Duration(milliseconds: 5),
        listAddresses: () async => [
          if (backend.calls.contains('startHotspot')) InternetAddress('192.168.43.1'),
        ],
      );
      final container = ProviderContainer(
        overrides: [
          localSendServiceProvider.overrideWith((ref) async => service),
          transportManagerProvider.overrideWithValue(manager),
        ],
      );
      final sub = container.listen(qrHostProvider, (_, _) {});
      final starting = container.read(qrHostProvider.notifier).start();
      await Future<void>.delayed(const Duration(milliseconds: 30));

      // Leave the QR screen before startHotspot finishes.
      sub.close();
      container.dispose();
      backend.hotspotGate.complete();
      await starting;

      expect(backend.calls, contains('stopHotspot'));
      expect(service.isPairingArmed, isFalse);
      expect(service.directOffer, isNull);
    });

    test('BUG-23: submitPin re-establishes QR route after 401 PIN required', () async {
      final scratch = await createTestDir('zajel_pin_route_');
      addTearDown(() => deleteTestDir(scratch));
      final receiver = await TransferHarness.start(pin: '2468');
      addTearDown(receiver.dispose);
      final sender = await LocalSendService.start(
        identity: senderIdentity,
        alias: 'Sender',
        downloadDirectory: Directory('${scratch.path}/dl'),
        port: 53479,
      );
      addTearDown(sender.stop);

      final backend = FakeTransportBackend();
      final container = ProviderContainer(
        overrides: [
          localSendServiceProvider.overrideWith((ref) async => sender),
          transportManagerProvider.overrideWithValue(TransportManager(backend)),
        ],
      );
      addTearDown(container.dispose);

      final file = await writeTestFile(scratch, 'secret.bin', 1024);
      container
          .read(selectedFilesProvider.notifier)
          .set([await SendFile.fromPath(file.path, id: 'secret.bin')]);

      final payload = PairingPayload(
        ssid: 'AndroidShare_1',
        passphrase: 'password123',
        ip: '127.0.0.1',
        port: receiver.server.port,
        fingerprint: receiverIdentity.fingerprint,
        token: 'tokentokentoken12',
        pin: '0000', // wrong PIN so receiver answers 401
        alias: 'Receiver',
      );
      await container.read(sendJobProvider.notifier).sendVia([QrRoute(payload)]);
      expect(container.read(sendJobProvider).status, SendStatus.needsPin);
      expect(backend.calls.where((c) => c == 'join:AndroidShare_1'), hasLength(1));

      await container.read(sendJobProvider.notifier).submitPin('2468');
      expect(container.read(sendJobProvider).status, SendStatus.done);
      expect(
        backend.calls.where((c) => c == 'join:AndroidShare_1'),
        hasLength(2),
        reason: 'route was re-joined after releasing on 401',
      );
    });
  });

  group('sanitization, identity, ranges, network, logs, and UI', () {
    test('BUG-29: rejects Windows/FUSE forbidden chars and reserved names, normalizer repairs them', () {
      for (final bad in [
        'meeting: 10.txt',
        'what?.jpg',
        'a<b.txt',
        'a>b.txt',
        'a|b.txt',
        'a*b.txt',
        'CON',
        'nul.txt',
        'COM1.log',
        'LPT9',
        'sub/PRN.pdf',
        'a' * 260,
      ]) {
        expect(() => sanitizeReceivedFileName(bad), throwsA(isA<UnsafeFileNameException>()), reason: bad);
        final fixed = normalizeSentFileName(bad);
        expect(() => sanitizeReceivedFileName(fixed), returnsNormally, reason: '$bad -> $fixed');
      }
    });

    test('BUG-27: DeviceIdentity.loadOrCreate recovers from corrupted PEM files', () async {
      final dir = await createTestDir('zajel_corrupt_id_');
      addTearDown(() => deleteTestDir(dir));
      await File('${dir.path}/zajel_cert.pem').writeAsString('not a cert');
      await File('${dir.path}/zajel_key.pem').writeAsString('not a key');

      final recovered = await DeviceIdentity.loadOrCreate(dir);
      expect(recovered.toSecurityContext, returnsNormally);
      expect(recovered.fingerprint, matches(RegExp(r'^[0-9a-f]{64}$')));
    });

    test('BUG-07: RangeSet clamps untrusted JSON ranges and guards maxPiece <= 0', () {
      final clamped = RangeSet.fromJson([
        [-50, 120],
        ['bad', 10],
      ], maxSize: 100);
      expect(clamped.ranges, [(0, 100)]);
      expect(clamped.isComplete(100), isTrue);
      expect(() => RangeSet().missing(100, 0), throwsArgumentError);
    });

    test('BUG-18: interfacePriority prefers Wi-Fi/LAN over VPN and cellular interfaces', () {
      expect(interfacePriority('wlan0'), lessThan(interfacePriority('tun0')));
      expect(interfacePriority('ap0'), lessThan(interfacePriority('rmnet_data0')));
      expect(interfacePriority('en0'), lessThan(interfacePriority('wg0')));
    });

    test('BUG-37: AppLog.error flushes immediately to disk', () async {
      final dir = await createTestDir('zajel_err_flush_');
      addTearDown(() => deleteTestDir(dir));
      final log = await AppLog.open(dir);
      log.error('crash', StateError('boom'));
      // Read the raw file directly without calling readAll() (which flushes).
      expect(log.file.readAsStringSync(), contains('ERROR crash StateError: Bad state: boom'));
    });

    test('BUG-31: Light theme provides high-contrast primaryText separate from bright lime', () {
      final light = AppTheme.light(const Locale('en')).extension<ZajelColors>()!;
      final dark = AppTheme.dark(const Locale('en')).extension<ZajelColors>()!;
      expect(light.primaryText, isNot(dark.primaryText));
      expect(light.primaryText.computeLuminance(), lessThan(0.15));
    });
  });
}
