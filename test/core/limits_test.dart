import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:zajel/core/transfer/protocol_models.dart';
import 'package:zajel/core/transfer/receive_server.dart';
import 'package:zajel/core/transfer/send_client.dart';

import '../support/transfer_harness.dart';

/// Limits a peer cannot push past (AUDIT.md, D4).
void main() {
  late Directory downloads;
  late Directory source;
  ReceiveServer? server;

  setUp(() async {
    downloads = await createTestDir('zajel_limits_dl_');
    source = await createTestDir('zajel_limits_src_');
  });

  tearDown(() async {
    await server?.stop();
    server = null;
    await deleteTestDir(downloads);
    await deleteTestDir(source);
  });

  Future<ReceiveServer> start({int? free}) async {
    final s = ReceiveServer(
      identity: receiverIdentity,
      device: DeviceInfo(alias: 'Receiver', fingerprint: receiverIdentity.fingerprint),
      downloadDirectory: downloads,
      onIncoming: (t) async => t.files.keys.toSet(),
      freeSpace: free == null ? null : () async => free,
    );
    await s.start(port: 0, address: InternetAddress.loopbackIPv4);
    return server = s;
  }

  SendClient sender() =>
      SendClient(self: DeviceInfo(alias: 'Sender', fingerprint: senderIdentity.fingerprint));

  test('a transfer larger than the free space is refused before it starts', () async {
    final s = await start(free: 1000);
    final big = await SendFile.fromPath((await writeTestFile(source, 'big.bin', 5000)).path, id: 'big');

    await expectLater(
      sender().prepareUpload(
        address: InternetAddress.loopbackIPv4,
        port: s.port,
        files: [big],
        expectedFingerprint: receiverIdentity.fingerprint,
      ),
      throwsA(isA<SendException>().having((e) => e.noSpace, 'noSpace', isTrue)),
    );
    expect(downloads.listSync(), isEmpty);

    // One that fits goes through, and the receiver is not left busy.
    final small = await SendFile.fromPath((await writeTestFile(source, 'small.bin', 500)).path, id: 'small');
    final session = await sender().prepareUpload(
      address: InternetAddress.loopbackIPv4,
      port: s.port,
      files: [small],
      expectedFingerprint: receiverIdentity.fingerprint,
    );
    expect(session.tokens, isNotEmpty);
  });

  test('an oversized request body is cut off', () async {
    final s = await start();
    final client = HttpClient()..badCertificateCallback = (_, _, _) => true;
    addTearDown(() => client.close(force: true));

    Future<int> post(List<int> body, {bool chunked = false}) async {
      final request = await client.postUrl(
        Uri.parse('https://127.0.0.1:${s.port}$localSendApiPrefix/prepare-upload'),
      );
      request.headers.contentType = ContentType.json;
      if (chunked) {
        request.headers.chunkedTransferEncoding = true;
      } else {
        request.contentLength = body.length;
      }
      request.add(body);
      final response = await request.close();
      await response.drain<void>();
      return response.statusCode;
    }

    final tooBig = utf8.encode('{"padding":"${'a' * ReceiveServer.maxJsonBytes}"}');
    expect(await post(tooBig), 413, reason: 'refused from the announced size');
    expect(await post(tooBig, chunked: true), 413, reason: 'refused while reading, when no size is announced');
    expect(await post(utf8.encode('{"info":{"alias":"x","fingerprint":"x"},"files":{}}')), 204);
  });
}
