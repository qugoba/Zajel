import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:zajel/core/platform/native_data_bridge.dart';
import 'package:zajel/core/security/device_identity.dart';
import 'package:zajel/core/transfer/isolate_send.dart';
import 'package:zajel/core/transfer/protocol_models.dart';
import 'package:zajel/core/transfer/receive_server.dart';
import 'package:zajel/core/transfer/receive_tracker.dart';
import 'package:zajel/core/transfer/send_client.dart';

import '../support/fake_native_data_bridge.dart';
import '../support/transfer_harness.dart';

const _mib = 1024 * 1024;

void main() {
  late Directory source;
  TransferHarness? harness;

  setUp(() async {
    source = await createTestDir('zajel_batch4_src_');
  });

  tearDown(() async {
    await harness?.dispose();
    harness = null;
    await deleteTestDir(source);
  });

  Future<SendFile> makeFile(String name, int size, {int seed = 1}) async =>
      SendFile.fromPath(
        (await writeTestFile(source, name, size, seed: seed)).path,
        id: name,
      );

  group('B7: cross-file shared chunk queue', () {
    test('sends multiple chunked and whole files intact and marks all delivered', () async {
      harness = await TransferHarness.start();
      final f1 = await makeFile('a.bin', 3 * _mib + 111, seed: 1);
      final f2 = await makeFile('b.bin', 3 * _mib + 222, seed: 2);
      final f3 = await makeFile('c.bin', 2 * _mib + 333, seed: 3);
      final m1 = await makeFile('med1.bin', 400 * 1024, seed: 4);
      final m2 = await makeFile('med2.bin', 500 * 1024, seed: 5);
      final all = [f1, f2, f3, m1, m2];

      final session = await harness!.prepare(all);
      final progress = <String, int>{};
      await harness!.sender.upload(
        session: session,
        files: all,
        options: const UploadOptions(chunkSize: 1 * _mib, parallel: 4),
        onProgress: (id, sent) => progress[id] = sent,
      );

      for (final f in all) {
        expect(session.delivered, contains(f.id));
        expect(progress[f.id], f.size);
        final received = File('${harness!.downloads.path}/${f.name}');
        expect(await received.length(), f.size);
        expect(await sha256OfFile(received), await sha256OfFile(f.file));
      }
    });
  });

  group('B2: off-UI-isolate upload', () {
    test('uploadInIsolate transfers mixed files intact and syncs session state', () async {
      harness = await TransferHarness.start();
      final files = [
        await makeFile('small1.bin', 8 * 1024, seed: 10),
        await makeFile('small2.bin', 8 * 1024, seed: 11),
        await makeFile('small3.bin', 8 * 1024, seed: 12),
        await makeFile('small4.bin', 8 * 1024, seed: 13),
        await makeFile('big1.bin', 3 * _mib + 77, seed: 14),
        await makeFile('big2.bin', 2 * _mib + 55, seed: 15),
      ];
      final session = await harness!.prepare(files);
      final progress = <String, int>{};

      await uploadInIsolate(
        self: harness!.sender.self,
        session: session,
        files: files,
        requestTimeout: const Duration(seconds: 20),
        prepareTimeout: const Duration(seconds: 30),
        options: const UploadOptions(chunkSize: 1 * _mib, parallel: 4),
        onProgress: (id, sent) => progress[id] = sent,
      );

      expect(session.uploadAttempts, 1);
      for (final f in files) {
        expect(session.delivered, contains(f.id));
        final received = File('${harness!.downloads.path}/${f.name}');
        expect(await received.length(), f.size);
        expect(await sha256OfFile(received), await sha256OfFile(f.file));
      }
      expect(progress['big1.bin'], files[4].size);
      expect(progress['big2.bin'], files[5].size);
    });
  });

  group('B2 + C2: native slice upload and content:// URIs', () {
    test('streams content:// URIs through NativeDataBridge without touching local File', () async {
      harness = await TransferHarness.start();
      final contentBytes = Uint8List.fromList(
        List<int>.generate(2 * _mib + 99, (i) => (i * 31 + 7) & 0xFF),
      );
      const fakeUri = 'content://com.android.providers.downloads/document/42';
      final contentFile = SendFile.fromContentUri(
        id: 'doc-42',
        uri: fakeUri,
        name: 'report.pdf',
        size: contentBytes.length,
        mimeType: 'application/pdf',
      );

      final nativeSend = _FakeNativeSendBridge({fakeUri: contentBytes});
      final sender = SendClient(self: harness!.sender.self, nativeData: nativeSend);

      final session = await sender.prepareUpload(
        address: InternetAddress.loopbackIPv4,
        port: harness!.server.port,
        files: [contentFile],
        expectedFingerprint: receiverIdentity.fingerprint,
      );

      final progress = <int>[];
      await sender.upload(
        session: session,
        files: [contentFile],
        options: const UploadOptions(chunkSize: 1 * _mib, parallel: 2),
        onProgress: (_, sent) => progress.add(sent),
      );

      expect(nativeSend.slicesUploaded, 3);
      expect(nativeSend.seenSources, everyElement(fakeUri));
      expect(progress.last, contentBytes.length);

      final received = File('${harness!.downloads.path}/report.pdf');
      expect(await received.readAsBytes(), contentBytes);
    });
  });

  group('B3: direct MediaStore write (zero double-write)', () {
    test('writes directly into pending content:// URI and skips ReceiveTracker copy', () async {
      final downloads = await createTestDir('zajel_b3_dl_');
      final mediaStoreDir = await createTestDir('zajel_b3_ms_');
      addTearDown(() async {
        await deleteTestDir(downloads);
        await deleteTestDir(mediaStoreDir);
      });

      final backingMap = <String, String>{};
      final finalized = <String, bool>{};
      final native = FakeNativeDataBridge(contentUriBacking: backingMap);

      final server = ReceiveServer(
        identity: receiverIdentity,
        device: DeviceInfo(alias: 'Receiver', fingerprint: receiverIdentity.fingerprint),
        downloadDirectory: downloads,
        nativeData: native,
        doubleSpaceForPublish: true,
        preparePublicFile: (displayName, mimeType, lastModifiedMs) async {
          final uri = 'content://media/external/downloads/${backingMap.length + 1}';
          backingMap[uri] = '${mediaStoreDir.path}/$displayName';
          return uri;
        },
        finishPublicFile: (uri, keep) async {
          finalized[uri] = keep;
          if (!keep) {
            final f = File(backingMap[uri]!);
            if (f.existsSync()) f.deleteSync();
          }
          return true;
        },
        onIncoming: (t) async => t.files.keys.toSet(),
      );
      await server.start(address: InternetAddress.loopbackIPv4, port: 0);
      addTearDown(server.stop);

      var publishCalls = 0;
      final tracker = ReceiveTracker(
        publish: (_, _, _) async {
          publishCalls++;
          return 'should-not-be-called';
        },
      );
      final sub = server.events.listen(tracker.handle);
      addTearDown(sub.cancel);

      final sent = await makeFile('video.mp4', 3 * _mib + 512, seed: 99);
      final sender = SendClient(
        self: DeviceInfo(alias: 'Sender', fingerprint: senderIdentity.fingerprint),
      );
      final session = await sender.prepareUpload(
        address: InternetAddress.loopbackIPv4,
        port: server.port,
        files: [sent],
        expectedFingerprint: receiverIdentity.fingerprint,
      );
      await sender.upload(
        session: session,
        files: [sent],
        options: const UploadOptions(chunkSize: 1 * _mib, parallel: 3),
      );
      await tracker.whenSaved();

      // Zero private .zajel-part files were ever created in downloads.
      expect(downloads.listSync(), isEmpty);
      expect(finalized.values.single, isTrue);
      // Backing file in MediaStore has exact bytes.
      final savedBacking = File(backingMap.values.single);
      expect(await sha256OfFile(savedBacking), await sha256OfFile(sent.file));
      // ReceiveTracker skipped publishFile() completely (zero double-write!).
      expect(publishCalls, 0);
      expect(tracker.current!.files.single.published, isTrue);
      expect(tracker.current!.files.single.location, finalized.keys.single);
      expect(tracker.current!.files.single.status, ReceiveFileStatus.saved);
    });

    test('deletes pending MediaStore entry if session is cancelled', () async {
      final downloads = await createTestDir('zajel_b3_cancel_dl_');
      final mediaStoreDir = await createTestDir('zajel_b3_cancel_ms_');
      addTearDown(() async {
        await deleteTestDir(downloads);
        await deleteTestDir(mediaStoreDir);
      });

      final backingMap = <String, String>{};
      final finalized = <String, bool>{};
      final native = FakeNativeDataBridge(contentUriBacking: backingMap);

      final server = ReceiveServer(
        identity: receiverIdentity,
        device: DeviceInfo(alias: 'Receiver', fingerprint: receiverIdentity.fingerprint),
        downloadDirectory: downloads,
        nativeData: native,
        preparePublicFile: (displayName, mimeType, lastModifiedMs) async {
          final uri = 'content://media/external/downloads/cancel-1';
          backingMap[uri] = '${mediaStoreDir.path}/$displayName';
          return uri;
        },
        finishPublicFile: (uri, keep) async {
          finalized[uri] = keep;
          if (!keep) {
            final f = File(backingMap[uri]!);
            if (f.existsSync()) f.deleteSync();
          }
          return true;
        },
        onIncoming: (t) async => t.files.keys.toSet(),
      );
      await server.start(address: InternetAddress.loopbackIPv4, port: 0);
      addTearDown(server.stop);

      final sent = await makeFile('abort.bin', 2 * _mib, seed: 42);
      final sender = SendClient(
        self: DeviceInfo(alias: 'Sender', fingerprint: senderIdentity.fingerprint),
      );
      final session = await sender.prepareUpload(
        address: InternetAddress.loopbackIPv4,
        port: server.port,
        files: [sent],
        expectedFingerprint: receiverIdentity.fingerprint,
      );
      await sender.cancel(session);

      expect(finalized['content://media/external/downloads/cancel-1'], isFalse);
    });
  });
}

class _FakeNativeSendBridge extends NativeDataBridge {
  _FakeNativeSendBridge(this._content);

  final Map<String, Uint8List> _content;
  int slicesUploaded = 0;
  final seenSources = <String>[];

  @override
  bool get supportsNativeSend => true;

  @override
  Future<int> start(DeviceIdentity identity) async => 0;

  @override
  Future<void> register({
    required String sessionId,
    required String fileId,
    required String token,
    required String path,
    required int size,
    required String senderAddress,
  }) async {}

  @override
  Future<void> unregisterSession(String sessionId) async {}

  @override
  Future<void> stop() async {}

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
  }) async {
    seenSources.add(source);
    final data = _content[source]!;
    final slice = Uint8List.sublistView(data, offset, offset + length);
    final client = HttpClient()
      ..badCertificateCallback = (cert, _, _) =>
          DeviceIdentity.fingerprintOfDer(cert.der) == expectedFingerprint.toLowerCase();
    try {
      final query = {
        'sessionId': sessionId,
        'fileId': fileId,
        'token': token,
        if (sendOffsetParam) 'offset': '$offset',
      };
      final req = await client.postUrl(
        Uri(
          scheme: 'https',
          host: host,
          port: port,
          path: '$localSendApiPrefix/upload',
          queryParameters: query,
        ),
      );
      req.headers
        ..contentType = ContentType.binary
        ..contentLength = slice.length;
      req.add(slice);
      onSendProgress?.call(transferId, fileId, slice.length);
      final resp = await req.close();
      await resp.drain<void>();
      slicesUploaded++;
      return resp.statusCode;
    } finally {
      client.close(force: true);
    }
  }
}
