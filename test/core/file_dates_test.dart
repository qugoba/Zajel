import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zajel/core/transfer/protocol_models.dart';
import 'package:zajel/core/transfer/send_client.dart';

import '../support/transfer_harness.dart';

/// Received files keep the date they had on the sender (AUDIT.md, E3).
void main() {
  late TransferHarness harness;
  late Directory source;

  setUp(() async {
    harness = await TransferHarness.start();
    source = await createTestDir('zajel_dates_src_');
  });

  tearDown(() async {
    await harness.dispose();
    await deleteTestDir(source);
  });

  Future<DateTime> receivedDate(String name) async =>
      File('${harness.downloads.path}/$name').lastModified();

  bool sameSecond(DateTime a, DateTime b) => (a.difference(b).inMilliseconds).abs() < 2000;

  test('the sender tells when each file was last changed', () async {
    final file = await writeTestFile(source, 'old.bin', 10);
    final then = DateTime(2019, 5, 17, 10, 30);
    await file.setLastModified(then);
    final meta = (await SendFile.fromPath(file.path, id: 'a')).toMetadata();
    expect(meta.modified, isNotNull);
    expect(sameSecond(meta.modified!, then), isTrue);
    expect(meta.toJson()['metadata'], isA<Map<String, dynamic>>(), reason: 'in the LocalSend field');
  });

  for (final (label, size) in [('small file (archive)', 10 * 1024), ('large file (pieces)', 3 * 1024 * 1024)]) {
    test('a $label arrives with its original date', () async {
      final file = await writeTestFile(source, 'trip.bin', size);
      final then = DateTime(2020, 1, 2, 3, 4, 5);
      await file.setLastModified(then);
      final send = await SendFile.fromPath(file.path, id: 'trip');
      final session = await harness.prepare([send]);
      await harness.sender.upload(session: session, files: [send]);
      await harness.server.stop(); // lets the finished file settle on Windows
      expect(sameSecond(await receivedDate('trip.bin'), then), isTrue);
    });
  }

  test('a file sent without a date (or with a broken one) keeps the receive time', () async {
    final before = DateTime.now().subtract(const Duration(seconds: 5));
    final noDate = FileMetadata(id: 'x', fileName: 'x.bin', size: 1, fileType: 'application/octet-stream');
    expect(noDate.toJson().containsKey('metadata'), isFalse);

    final file = await writeTestFile(source, 'future.bin', 10);
    await file.setLastModified(DateTime.now().add(const Duration(days: 400)));
    final send = await SendFile.fromPath(file.path, id: 'f');
    final session = await harness.prepare([send]);
    await harness.sender.upload(session: session, files: [send]);
    await harness.server.stop();
    expect((await receivedDate('future.bin')).isAfter(before), isTrue);
    expect((await receivedDate('future.bin')).isBefore(DateTime.now().add(const Duration(minutes: 1))), isTrue);
  });
}
