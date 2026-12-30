// test/remote_object_service_test.dart — 云空间对象移动/删除：两阶段复制、冲突、回滚、部分失败与分片复制

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/models/remote_video.dart';
import 'package:sn_player/services/remote_object_service.dart';
import 'package:sn_player/services/s3/s3_cancel_token.dart';
import 'package:sn_player/services/s3/s3_client.dart';
import 'package:sn_player/services/s3/s3_copy.dart';

import 'support/fake_s3_server.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeS3Server server;
  late S3Client client;
  late RemoteObjectService service;

  setUpAll(() {
    HttpOverrides.global = null;
  });

  setUp(() async {
    server = FakeS3Server();
    await server.start();
    client = S3Client(server.connection(prefix: 'videos/'));
    service = RemoteObjectService(client.connection, client);
  });

  tearDown(() async {
    client.close();
    await server.close();
  });

  RemoteEntry fileEntry(String key) {
    return RemoteEntry(
      key: key,
      kind: RemoteEntryKind.video,
      displayName: key.split('/').last,
      size: server.objects[key]?.length ?? 0,
      headerResolved: true,
    );
  }

  RemoteEntry folderEntry(String key) {
    return RemoteEntry(
      key: key,
      kind: RemoteEntryKind.folder,
      displayName: key.split('/').where((s) => s.isNotEmpty).last,
      headerResolved: true,
    );
  }

  void put(String key, List<int> bytes) {
    server.putObjectDirect(key, Uint8List.fromList(bytes));
  }

  test('移动文件：复制校验后删除源，目标字节一致', () async {
    put('videos/a.bin', [1, 2, 3, 4]);
    final plan = await service.prepareMove(
      fileEntry('videos/a.bin'),
      'videos/archive/',
    );
    expect(plan.entries.single.targetKey, 'videos/archive/a.bin');
    final outcome = await service.executeMove(plan);
    expect(outcome.success, isTrue);
    expect(outcome.deleted, 1);
    expect(server.objects.containsKey('videos/a.bin'), isFalse);
    expect(server.objects['videos/archive/a.bin'], [1, 2, 3, 4]);
    final copyRequest = server.requests.lastWhere(
      (r) => r.headers.containsKey('x-amz-copy-source'),
    );
    expect(copyRequest.headers['if-none-match'], '*');
    expect(copyRequest.headers['x-amz-copy-source'], contains('/test-bucket/'));
  });

  test('移动文件夹：保留层级和前缀占位对象', () async {
    put('videos/dir/', <int>[]);
    put('videos/dir/a.bin', [1]);
    put('videos/dir/sub/b.bin', [2, 3]);
    final plan = await service.prepareMove(
      folderEntry('videos/dir/'),
      'videos/archive/',
    );
    expect(plan.entries.length, 3);
    expect(
      plan.entries.map((e) => e.targetKey),
      containsAll(<String>[
        'videos/archive/dir/',
        'videos/archive/dir/a.bin',
        'videos/archive/dir/sub/b.bin',
      ]),
    );
    final outcome = await service.executeMove(plan);
    expect(outcome.success, isTrue);
    expect(server.objects.containsKey('videos/dir/a.bin'), isFalse);
    expect(server.objects['videos/archive/dir/a.bin'], [1]);
    expect(server.objects['videos/archive/dir/sub/b.bin'], [2, 3]);
  });

  test('目标冲突/自身子孙/根保护：在复制前拒绝', () async {
    put('videos/a.bin', [1]);
    put('videos/archive/a.bin', [9]);
    await expectLater(
      service.prepareMove(fileEntry('videos/a.bin'), 'videos/archive/'),
      throwsA(isA<RemoteObjectException>()),
    );
    expect(server.objects['videos/archive/a.bin'], [9]);

    put('videos/dir/a.bin', [1]);
    put('videos/archive/dir/existing.bin', [2]);
    await expectLater(
      service.prepareMove(folderEntry('videos/dir/'), 'videos/archive/'),
      throwsA(isA<RemoteObjectException>()),
    );
    await expectLater(
      service.prepareMove(folderEntry('videos/dir/'), 'videos/dir/sub/'),
      throwsA(isA<RemoteObjectException>()),
    );
    await expectLater(
      service.prepareDelete(folderEntry('videos/')),
      throwsA(isA<RemoteObjectException>()),
    );
  });

  test('复制失败：回滚已复制目标，源对象全部保留', () async {
    put('videos/dir/a.bin', [1]);
    put('videos/dir/b.bin', [2]);
    final plan = await service.prepareMove(
      folderEntry('videos/dir/'),
      'videos/archive/',
    );
    server.failCopyDestKey = 'videos/archive/dir/b.bin';
    final outcome = await service.executeMove(plan);
    expect(outcome.success, isFalse);
    expect(outcome.error, isNotNull);
    expect(outcome.deleted, 0);
    expect(outcome.rollbackFailures, 0);
    expect(server.objects.containsKey('videos/dir/a.bin'), isTrue);
    expect(server.objects.containsKey('videos/dir/b.bin'), isTrue);
    expect(server.objects.containsKey('videos/archive/dir/a.bin'), isFalse);
    expect(server.objects.containsKey('videos/archive/dir/b.bin'), isFalse);
  });

  test('删除阶段失败：目标完整保留，报告剩余源对象数量', () async {
    put('videos/dir/a.bin', [1]);
    put('videos/dir/b.bin', [2]);
    final plan = await service.prepareMove(
      folderEntry('videos/dir/'),
      'videos/archive/',
    );
    server.failDeleteKey = 'videos/dir/b.bin';
    final outcome = await service.executeMove(plan);
    expect(outcome.success, isFalse);
    expect(outcome.copied, 2);
    expect(outcome.deleted, 1);
    expect(outcome.remaining, 1);
    expect(server.objects.containsKey('videos/dir/a.bin'), isFalse);
    expect(server.objects.containsKey('videos/dir/b.bin'), isTrue);
    expect(server.objects.containsKey('videos/archive/dir/a.bin'), isTrue);
    expect(server.objects.containsKey('videos/archive/dir/b.bin'), isTrue);
  });

  test('递归删除：前缀占位对象也纳入统计，部分失败报告实际数量', () async {
    put('videos/dir/', <int>[]);
    put('videos/dir/a.bin', [1]);
    put('videos/dir/sub/b.bin', [2]);
    final plan = await service.prepareDelete(folderEntry('videos/dir/'));
    expect(plan.objectCount, 3);
    final outcome = await service.executeDelete(plan);
    expect(outcome.success, isTrue);
    expect(
        server.objects.keys.where((k) => k.startsWith('videos/dir/')), isEmpty);

    put('videos/dir/a.bin', [1]);
    put('videos/dir/b.bin', [2]);
    final second = await service.prepareDelete(folderEntry('videos/dir/'));
    server.failDeleteKey = 'videos/dir/b.bin';
    final partial = await service.executeDelete(second);
    expect(partial.success, isFalse);
    expect(partial.deleted, 1);
    expect(partial.remaining, 1);
    expect(server.objects.containsKey('videos/dir/b.bin'), isTrue);
  });

  test('取消发生在复制前：不复制、不删除', () async {
    put('videos/dir/a.bin', [1]);
    final plan = await service.prepareMove(
      folderEntry('videos/dir/'),
      'videos/archive/',
    );
    final token = S3CancelToken()..cancel();
    final outcome = await service.executeMove(plan, cancel: token);
    expect(outcome.cancelled, isTrue);
    expect(outcome.copied, 0);
    expect(outcome.deleted, 0);
    expect(server.objects.containsKey('videos/dir/a.bin'), isTrue);
    expect(server.objects.containsKey('videos/archive/dir/a.bin'), isFalse);
  });

  test('大对象分片复制与目标条件写入', () async {
    put('videos/big.bin', List<int>.generate(10, (i) => i));
    await copyObjectSmart(
      client,
      sourceKey: 'videos/big.bin',
      destKey: 'videos/copy.bin',
      sourceSize: 10,
      singleLimitBytes: 8,
      partSizeBytes: 4,
    );
    expect(server.objects['videos/copy.bin'], List<int>.generate(10, (i) => i));
    await expectLater(
      copyObjectSmart(
        client,
        sourceKey: 'videos/big.bin',
        destKey: 'videos/copy.bin',
        sourceSize: 10,
        singleLimitBytes: 8,
        partSizeBytes: 4,
      ),
      throwsA(anything),
    );
    expect(server.objects['videos/copy.bin'], List<int>.generate(10, (i) => i));
  });
}
