// test/s3_client_transfer_test.dart — S3 客户端与传输层集成测试（假 S3 服务：列表/降级/Range/PUT/分片/下载/重试/取消）

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/services/s3/s3_cancel_token.dart';
import 'package:sn_player/services/s3/s3_client.dart';
import 'package:sn_player/services/s3/s3_protocol.dart';
import 'package:sn_player/services/s3/s3_transfer.dart';

import 'support/fake_s3_server.dart';

void main() {
  late FakeS3Server server;
  late S3Client client;
  late Directory tempDir;

  Uint8List bytesOf(int length, {int seed = 0}) {
    return Uint8List.fromList(
      List<int>.generate(length, (i) => (i * 31 + seed) & 0xFF),
    );
  }

  setUp(() async {
    server = FakeS3Server();
    await server.start();
    client = S3Client(server.connection(prefix: 'videos/'));
    tempDir = await Directory.systemTemp.createTemp('s3_client_test_');
  });

  tearDown(() async {
    client.close();
    await server.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('testConnection：HEAD bucket 成功并携带 SigV4 头', () async {
    await client.testConnection();
    expect(server.requests, isNotEmpty);
    final request = server.requests.first;
    expect(request.method, 'HEAD');
    expect(request.headers['authorization'], startsWith('AWS4-HMAC-SHA256 '));
    expect(request.headers['x-amz-date'], isNotEmpty);
    expect(
      request.headers['x-amz-content-sha256'],
      'UNSIGNED-PAYLOAD',
    );
  });

  test('listDirectory：delimiter 分页聚合、过滤占位对象与签名查询', () async {
    server.putObjectDirect('videos/', Uint8List(0));
    server.putObjectDirect('videos/a.enc', bytesOf(10, seed: 1));
    server.putObjectDirect('videos/b.enc', bytesOf(20, seed: 2));
    server.putObjectDirect('videos/sub/c.enc', bytesOf(30, seed: 3));
    server.putObjectDirect('videos/sub/deep/d.enc', bytesOf(40, seed: 4));
    server.maxKeysPerPage = 1;

    final listing = await client.listDirectory('videos/');
    expect(listing.delimiterUnsupported, isFalse);
    expect(listing.files.map((f) => f.key).toList(), <String>[
      'videos/a.enc',
      'videos/b.enc',
    ]);
    expect(listing.folders, <String>['videos/sub/']);
    expect(server.requests.length, greaterThanOrEqualTo(3));
    for (final request in server.requests) {
      expect(request.headers['authorization'], startsWith('AWS4-HMAC-SHA256 '));
      expect(request.uri.queryParameters['delimiter'], '/');
    }
  });

  test('listDirectory：服务端不支持 delimiter 时降级全量列举并折叠', () async {
    server.delimiterUnsupported = true;
    server.putObjectDirect('videos/a.enc', bytesOf(10));
    server.putObjectDirect('videos/sub/b.enc', bytesOf(20));
    server.putObjectDirect('videos/sub/deep/c.enc', bytesOf(30));

    final listing = await client.listDirectory('videos/');
    expect(listing.delimiterUnsupported, isTrue);
    expect(listing.files.map((f) => f.key).toList(), <String>['videos/a.enc']);
    expect(listing.folders, <String>['videos/sub/']);
    expect(server.requests.first.uri.queryParameters['delimiter'], '/');
    expect(server.requests.last.uri.queryParameters.containsKey('delimiter'),
        isFalse);
  });

  test('listDirectory：服务端静默忽略 delimiter 时客户端折叠', () async {
    server.ignoreDelimiter = true;
    server.putObjectDirect('videos/a.enc', bytesOf(10));
    server.putObjectDirect('videos/sub/b.enc', bytesOf(20));

    final listing = await client.listDirectory('videos/');
    expect(listing.delimiterUnsupported, isFalse);
    expect(listing.files.map((f) => f.key).toList(), <String>['videos/a.enc']);
    expect(listing.folders, <String>['videos/sub/']);
  });

  test('getObjectRange：Range 头参与签名并精确返回字节', () async {
    final data = bytesOf(4000, seed: 7);
    server.putObjectDirect('videos/a.enc', data);
    final slice = await client.getObjectRange('videos/a.enc', 100, 1099);
    expect(slice, data.sublist(100, 1100));
    final request = server.requests.last;
    expect(request.headers['range'], 'bytes=100-1099');
    expect(request.headers['authorization'], startsWith('AWS4-HMAC-SHA256 '));
    expect(request.uri.path, '/test-bucket/videos/a.enc');
  });

  test('putObject：失败自动重试并上报进度', () async {
    server.failNextRequests = 1;
    final data = bytesOf(300 * 1024, seed: 9);
    final progress = <int>[];
    await client.putObject(
      'videos/put.enc',
      data,
      onProgress: (sent, total) {
        expect(total, data.length);
        progress.add(sent);
      },
    );
    expect(server.objects['videos/put.enc'], data);
    expect(server.requests.length, 2);
    expect(progress.last, data.length);
    expect(progress.any((sent) => sent > 0 && sent < data.length), isTrue);
  });

  test('取消令牌：已取消请求抛 S3CancelledException', () async {
    final token = S3CancelToken()..cancel();
    expect(
      () => client.getObjectRange('videos/a.enc', 0, 1, cancel: token),
      throwsA(isA<S3CancelledException>()),
    );
    expect(server.requests, isEmpty);
  });

  test('uploadFileSmart：大文件分片上传并合并为完整对象', () async {
    final data = bytesOf(200 * 1024, seed: 11);
    final file = File('${tempDir.path}/big.enc');
    await file.writeAsBytes(data, flush: true);
    final progress = <double>[];
    await uploadFileSmart(
      client,
      localPath: file.path,
      key: 'videos/big.enc',
      onProgress: progress.add,
      multipartThresholdBytes: 64 * 1024,
      partSizeBytes: 64 * 1024,
    );
    expect(server.objects['videos/big.enc'], data);
    expect(progress, isNotEmpty);
    expect(progress.last, 1.0);
    final partRequests = server.requests
        .where((r) =>
            r.method == 'PUT' &&
            r.uri.queryParameters.containsKey('partNumber'))
        .toList();
    expect(partRequests, hasLength(4));
    expect(server.requests.any((r) => r.uri.query.contains('uploads')), isTrue);
    expect(
        server.requests.any((r) =>
            r.uri.queryParameters.containsKey('uploadId') &&
            r.method == 'POST'),
        isTrue);
  });

  test('uploadFileSmart：服务端不支持分片时抛出明确错误', () async {
    server.multipartUnsupported = true;
    final file = File('${tempDir.path}/big2.enc');
    await file.writeAsBytes(bytesOf(100 * 1024), flush: true);
    await expectLater(
      uploadFileSmart(
        client,
        localPath: file.path,
        key: 'videos/big2.enc',
        multipartThresholdBytes: 64 * 1024,
        partSizeBytes: 64 * 1024,
      ),
      throwsA(isA<S3MultipartUnsupportedException>()),
    );
    expect(server.objects.containsKey('videos/big2.enc'), isFalse);
  });

  test('headObject 与 getObjectToFile：存在/缺失与长度校验', () async {
    final data = bytesOf(150 * 1024, seed: 5);
    server.putObjectDirect('videos/d.enc', data);
    final head = await client.headObject('videos/d.enc');
    expect(head, isNotNull);
    expect(head!.size, data.length);
    expect(await client.headObject('videos/missing.enc'), isNull);

    final target = '${tempDir.path}/downloaded.enc';
    final progress = <int>[];
    await client.getObjectToFile(
      'videos/d.enc',
      target,
      expectedSize: data.length,
      onProgress: (received, total) {
        expect(total, data.length);
        progress.add(received);
      },
    );
    expect(await File(target).readAsBytes(), data);
    expect(progress.last, data.length);

    final badTarget = '${tempDir.path}/bad.enc';
    await expectLater(
      client.getObjectToFile(
        'videos/d.enc',
        badTarget,
        expectedSize: data.length + 1,
      ),
      throwsA(isA<S3ProtocolException>()),
    );
    expect(await File(badTarget).exists(), isTrue);
  });

  test('404 对象读取抛出 S3RequestException', () async {
    await expectLater(
      client.getObjectRange('videos/none.enc', 0, 9),
      throwsA(
        isA<S3RequestException>().having(
          (e) => e.statusCode,
          'statusCode',
          404,
        ),
      ),
    );
  });
}
