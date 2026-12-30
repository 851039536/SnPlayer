// test/remote_video_service_test.dart — 云空间目录读头解析/显示名/锁定占位/密码解锁/播放信息（真实 v3 向量 + 假 S3）

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/config/crypto.dart';
import 'package:sn_player/models/remote_video.dart';
import 'package:sn_player/models/video_item.dart';
import 'package:sn_player/services/remote_video_service.dart';
import 'package:sn_player/services/v3_access_cache.dart';
import 'package:sn_player/services/v3_credential_verifier.dart';

import 'support/fake_s3_server.dart';

void main() {
  late Map<String, dynamic> vectors;
  late FakeS3Server server;
  late RemoteVideoService service;
  late String defaultKey;
  late String customKey;

  Map<String, dynamic> vec(String label) =>
      vectors[label] as Map<String, dynamic>;

  Uint8List containerOf(String label) =>
      Uint8List.fromList(base64Decode(vec(label)['containerBase64'] as String));

  setUpAll(() async {
    vectors = jsonDecode(
      await File('test/fixtures/v3_vectors.json').readAsString(),
    ) as Map<String, dynamic>;
  });

  setUp(() async {
    V3AccessCache.clear();
    server = FakeS3Server();
    await server.start();
    defaultKey = 'videos/sn3_${vec('default')['fileIdHex']}.enc';
    customKey = 'videos/sn3_${vec('custom')['fileIdHex']}.enc';
    server.putObjectDirect(defaultKey, containerOf('default'));
    server.putObjectDirect(customKey, containerOf('custom'));
    server.putObjectDirect(
        'videos/bad.enc', Uint8List.fromList(List.filled(5000, 7)));
    server.putObjectDirect(
        'videos/tiny.enc', Uint8List.fromList(<int>[1, 2, 3]));
    server.putObjectDirect('videos/sub/inside.enc', containerOf('default'));
    service = RemoteVideoService(server.connection(prefix: 'videos/'));
  });

  tearDown(() async {
    service.close();
    V3AccessCache.clear();
    await server.close();
  });

  test('列目录 + 并发读头：默认密钥解码名称、自定义密码锁定、非法文件标记不支持', () async {
    final directory = await service.listDirectory('videos/');
    expect(
      directory.entries.map((e) => e.key).toList(),
      <String>[
        'videos/sub/',
        'videos/bad.enc',
        'videos/sn3_${vec('default')['fileIdHex']}.enc',
        'videos/sn3_${vec('custom')['fileIdHex']}.enc',
        'videos/tiny.enc',
      ],
    );
    final resolved = <String, RemoteEntry>{};
    await service.resolveHeaders(
      directory.entries,
      onResolved: (entry) => resolved[entry.key] = entry,
    );
    final defaultEntry = resolved[defaultKey]!;
    expect(defaultEntry.kind, RemoteEntryKind.video);
    expect(defaultEntry.headerResolved, isTrue);
    expect(defaultEntry.nameLocked, isFalse);
    expect(defaultEntry.displayName, vec('default')['renamedName']);
    expect(defaultEntry.header!.fileIdHex, vec('default')['fileIdHex']);

    final customEntry = resolved[customKey]!;
    expect(customEntry.kind, RemoteEntryKind.video);
    expect(customEntry.nameLocked, isTrue);
    expect(customEntry.displayName, VideoItem.lockedDisplayName);

    final bad = resolved['videos/bad.enc']!;
    expect(bad.kind, RemoteEntryKind.unsupported);
    expect(bad.headerError, isNotNull);
    expect(bad.headerResolved, isTrue);

    final tiny = resolved['videos/tiny.enc']!;
    expect(tiny.kind, RemoteEntryKind.unsupported);
    expect(tiny.headerError, contains('过短'));

    final rangeRequests = server.requests
        .where((r) =>
            r.uri.path.endsWith('bad.enc') ||
            r.uri.path.endsWith('${vec('default')['fileIdHex']}.enc') ||
            r.uri.path.endsWith('${vec('custom')['fileIdHex']}.enc'))
        .toList();
    expect(rangeRequests, isNotEmpty);
    for (final request in rangeRequests) {
      expect(request.headers['range'], 'bytes=0-4095');
    }
  });

  test('自定义密码解锁：错误密码失败、正确密码解锁并缓存名称；新服务实例复用解锁缓存', () async {
    final directory = await service.listDirectory('videos/');
    final resolved = <String, RemoteEntry>{};
    await service.resolveHeaders(
      directory.entries.where((e) => e.key == customKey).toList(),
      onResolved: (entry) => resolved[entry.key] = entry,
    );
    final locked = resolved[customKey]!;
    expect(
      () => service.unlockEntry(locked, 'wrong-password'),
      throwsA(isA<V3PasswordException>()),
    );
    final unlocked = service.unlockEntry(
      locked,
      vec('custom')['password'] as String,
    );
    expect(unlocked.nameLocked, isFalse);
    expect(unlocked.displayName, vec('custom')['renamedName']);
    expect(V3AccessCache.lookup(unlocked.header!), isNotNull);

    // 默认密钥文件的播放信息
    final defaultEntry = await service.resolveSingle(
      RemoteEntry(
        key: defaultKey,
        kind: RemoteEntryKind.unsupported,
        displayName: 'raw',
        size: containerOf('default').length,
        headerResolved: false,
      ),
    );
    expect(defaultEntry, isNotNull);
    final info = service.playbackInfo(defaultEntry!);
    expect(info.decryptedSize, vec('default')['plaintextSize']);
    expect(info.mediaExtension, vec('default')['mediaExtension']);
    expect(info.key.length, keyLength);
    expect(info.iv.length, ivLength);

    // 新服务实例同样能从全局解锁缓存恢复自定义密码文件的名称
    final another = RemoteVideoService(server.connection(prefix: 'videos/'));
    try {
      final listing = await another.listDirectory('videos/');
      final refreshed = <String, RemoteEntry>{};
      await another.resolveHeaders(
        listing.entries.where((e) => e.key == customKey).toList(),
        onResolved: (entry) => refreshed[entry.key] = entry,
      );
      expect(refreshed[customKey]!.nameLocked, isFalse);
      expect(refreshed[customKey]!.displayName, vec('custom')['renamedName']);
    } finally {
      another.close();
    }
  });

  test('普通视频按扩展名识别：可播放/可下载且不报读取错误，非白名单文件仍不支持', () async {
    server.putObjectDirect(
      'plain/clip.mp4',
      Uint8List.fromList(List.filled(5000, 1)),
    );
    server.putObjectDirect(
      'plain/HOLIDAY.MOV',
      Uint8List.fromList(List.filled(100, 2)),
    );
    server.putObjectDirect('plain/note.txt', Uint8List.fromList(List.filled(5000, 3)));
    final plainService = RemoteVideoService(server.connection(prefix: 'plain/'));
    try {
      final directory = await plainService.listDirectory('plain/');
      final resolved = <String, RemoteEntry>{};
      await plainService.resolveHeaders(
        directory.entries,
        onResolved: (entry) => resolved[entry.key] = entry,
      );

      final clip = resolved['plain/clip.mp4']!;
      expect(clip.kind, RemoteEntryKind.plainVideo);
      expect(clip.isMedia, isTrue);
      expect(clip.header, isNull);
      expect(clip.headerError, isNull);
      expect(clip.headerResolved, isTrue);

      final holiday = resolved['plain/HOLIDAY.MOV']!;
      expect(holiday.kind, RemoteEntryKind.plainVideo);
      expect(holiday.headerError, isNull);

      final note = resolved['plain/note.txt']!;
      expect(note.kind, RemoteEntryKind.unsupported);
      expect(note.isMedia, isFalse);
      expect(note.headerError, isNotNull);

      // 小于头长度的普通视频不发 Range 读头请求
      final holidayRanges = server.requests
          .where((r) => r.uri.path.endsWith('HOLIDAY.MOV'))
          .toList();
      expect(holidayRanges, isEmpty);
    } finally {
      plainService.close();
    }
  });

  test('未解锁自定义密码文件的播放信息抛出 V3PasswordRequiredException', () async {
    final entry = await service.resolveSingle(
      RemoteEntry(
        key: customKey,
        kind: RemoteEntryKind.unsupported,
        displayName: 'raw',
        size: containerOf('custom').length,
        headerResolved: false,
      ),
    );
    expect(entry!.nameLocked, isTrue);
    expect(
      () => service.playbackInfo(entry),
      throwsA(isA<V3PasswordRequiredException>()),
    );
  });
}
