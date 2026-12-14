import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zajel/core/logging/app_log.dart';
import 'package:zajel/core/transfer/receive_server.dart';
import 'package:zajel/core/transfer/send_client.dart';

import '../support/transfer_harness.dart';

/// Small costs on the hot path of a transfer (AUDIT.md, B4, B6, B9).
void main() {
  late Directory dir;

  setUp(() async {
    dir = await createTestDir('zajel_speed_');
  });

  tearDown(() => deleteTestDir(dir));

  group('log (B4)', () {
    test('lines are written together a moment later, not one disk write each', () async {
      final log = AppLog(File('${dir.path}/zajel.log'));
      log
        ..info('a', 'first')
        ..info('a', 'second');
      expect(log.file.existsSync(), isFalse, reason: 'nothing has touched the disk yet');

      await Future<void>.delayed(const Duration(milliseconds: 600));
      final text = log.file.readAsStringSync();
      expect(text, contains('first'));
      expect(text, contains('second'));
    });

    test('reading the log includes lines that were still waiting', () {
      final log = AppLog(File('${dir.path}/zajel.log'))..info('a', 'just now');
      expect(log.readAll(), contains('just now'));
    });
  });

  group('receiving through Dart', () {
    late TransferHarness harness;

    tearDown(() => harness.dispose());

    test('progress is reported a few times, not once per socket read (B9)', () async {
      harness = await TransferHarness.start(enableChunking: false); // a stock LocalSend receiver
      final file = await SendFile.fromPath((await writeTestFile(dir, 'a.bin', 4 * 1024 * 1024)).path, id: 'a');
      final progress = <int>[];
      harness.server.events.listen((e) {
        if (e is FileProgress) progress.add(e.received);
      });

      final session = await harness.prepare([file]);
      await harness.sender.upload(session: session, files: [file]);
      await Future<void>.delayed(Duration.zero);

      expect(progress.last, file.size, reason: 'the event that completes the file always goes out');
      expect(progress.length, lessThan(40), reason: '4 MB arrives in far more reads than that');
    });

    test('a file sent without a checksum still arrives intact (B6)', () async {
      harness = await TransferHarness.start(enableChunking: false);
      final file = await SendFile.fromPath((await writeTestFile(dir, 'b.bin', 300 * 1024)).path, id: 'b');
      final session = await harness.prepare([file]);
      await harness.sender.upload(session: session, files: [file]);
      expect(
        await sha256OfFile(File('${harness.downloads.path}/b.bin')),
        await sha256OfFile(file.file),
      );
    });
  });

  group('before the first byte (B7, B8)', () {
    late TransferHarness harness;

    tearDown(() => harness.dispose());

    test('accepting a batch creates no files; two files with one name still get two names', () async {
      harness = await TransferHarness.start();
      final a = await SendFile.fromPath((await writeTestFile(dir, 'one.bin', 2000)).path, id: 'a', name: 'IMG.jpg');
      final b = await SendFile.fromPath(
        (await writeTestFile(dir, 'two.bin', 3000, seed: 2)).path,
        id: 'b',
        name: 'IMG.jpg',
      );
      final session = await harness.prepare([a, b]);
      expect(harness.downloads.listSync(), isEmpty, reason: 'nothing on disk until data arrives');

      await harness.sender.upload(session: session, files: [a, b]);
      final saved = {
        for (final f in harness.downloads.listSync().whereType<File>()) f.uri.pathSegments.last: f.lengthSync(),
      };
      expect(saved, {'IMG.jpg': 2000, 'IMG (1).jpg': 3000});
    });

    test('the first attempt does not ask what the receiver already has; a resume does', () async {
      harness = await TransferHarness.start();
      final file = await SendFile.fromPath((await writeTestFile(dir, 'big.bin', 3 * 1024 * 1024)).path, id: 'big');
      final session = await harness.prepare([file]);
      expect(session.uploadAttempts, 0);

      var cancel = true;
      var sent = 0;
      await harness.sender.upload(
        session: session,
        files: [file],
        options: const UploadOptions(chunkSize: 1024 * 1024, parallel: 1),
        onProgress: (_, n) => sent = n,
        isCancelled: () => cancel && sent >= 1024 * 1024,
      );
      cancel = false;

      // The resume starts from what the receiver holds, not from zero.
      final reports = <int>[];
      await harness.sender.upload(session: session, files: [file], onProgress: (_, n) => reports.add(n));
      expect(session.uploadAttempts, 2);
      expect(reports.first, greaterThan(0), reason: 'the resume asked the receiver');
      expect(reports.last, file.size);
    });
  });
}
