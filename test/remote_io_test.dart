import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/backup/backup_remote.dart';
import 'package:paradise/data/ai/image_gen.dart';
import 'package:paradise/data/ai/errors.dart';

void main() {
  late HttpServer server;
  late S3Backup remote;
  final requests = <HttpRequest>[];
  setUp(() async {
    requests.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    remote = S3Backup(
        endpoint: 'http://127.0.0.1:${server.port}',
        region: 'test',
        bucket: 'b',
        accessKey: 'key',
        secretKey: 'secret',
        prefix: '/docs/',
        forcePathStyle: true);
    server.listen((req) async {
      await req.drain<void>();
      requests.add(req);
      if (req.uri.path == '/image') {
        req.response.write('bytes');
      } else if (req.method == 'GET') {
        final next = req.uri.queryParameters['continuation-token'] == 'a+b=';
        req.response.write(
            '<ListBucketResult><Contents><Key>docs-old/wrong</Key></Contents>'
            '<Contents><Key>docs/${next ? "two" : "one"}.zip</Key></Contents>'
            '${next ? "" : "<IsTruncated>true</IsTruncated><NextContinuationToken>a+b=</NextContinuationToken>"}</ListBucketResult>');
      }
      await req.response.close();
    });
  });
  test('S3 lists the bucket with exact prefix and opaque continuation',
      () async {
    expect((await remote.list()).map((e) => e.name), ['one.zip', 'two.zip']);
    expect(requests, hasLength(2));
    expect(requests.first.uri.path, '/b');
    expect(requests.first.uri.queryParameters['prefix'], 'docs/');
  });
  test('S3 verifies write permissions and removes the probe', () async {
    expect((await remote.test()).ok, isTrue);
    expect(requests.map((r) => r.method), ['PUT', 'DELETE']);
    expect(requests.last.uri.path, requests.first.uri.path);
  });
  test('image URLs must be public HTTP endpoints', () async {
    await expectLater(downloadImage('http://127.0.0.1:${server.port}/image'),
        throwsA(isA<AiError>()));
    await expectLater(
        downloadImage('file://host/image'), throwsA(isA<AiError>()));
    expect(requests, isEmpty);
  });
}
