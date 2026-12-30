// test/remote_videos_provider_test.dart — 云空间 Provider：加载配置/目录与读头补全/面包屑导航/解锁/保存校验

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/models/s3_connection.dart';
import 'package:sn_player/providers/remote_videos_provider.dart';
import 'package:sn_player/services/json_map_store.dart';
import 'package:sn_player/services/s3_connection_store.dart';
import 'package:sn_player/services/v3_access_cache.dart';

import 'support/fake_s3_server.dart';

class _MemorySecretStore implements S3SecretStore {
  Map<String, String> values = <String, String>{};

  @override
  Future<Map<String, String>?> read() async =>
      values.isEmpty ? null : Map<String, String>.of(values);

  @override
  Future<void> write(Map<String, String> secrets) async {
    values = Map<String, String>.of(secrets);
  }

  @override
  Future<void> clear() async {
    values = <String, String>{};
  }
}

void main() {
  late Map<String, dynamic> vectors;
  late Directory dir;
  late FakeS3Server server;
  late S3ConnectionStore store;
  late RemoteVideosProvider provider;
  late String defaultKey;
  late String customKey;

  Map<String, dynamic> vec(String label) =>
      vectors[label] as Map<String, dynamic>;
  Uint8List bytesOf(String label) =>
      Uint8List.fromList(base64Decode(vec(label)['containerBase64'] as String));

  setUpAll(() async {
    vectors = jsonDecode(
      await File('test/fixtures/v3_vectors.json').readAsString(),
    ) as Map<String, dynamic>;
  });

  setUp(() async {
    V3AccessCache.clear();
    dir = await Directory.systemTemp.createTemp('remote_provider_test_');
    server = FakeS3Server();
    await server.start();
    defaultKey = 'videos/sn3_${vec('default')['fileIdHex']}.enc';
    customKey = 'videos/sn3_${vec('custom')['fileIdHex']}.enc';
    server.putObjectDirect(defaultKey, bytesOf('default'));
    server.putObjectDirect(customKey, bytesOf('custom'));
    server.putObjectDirect('videos/sub/inside.enc', bytesOf('default'));
    store = S3ConnectionStore(
      configStore: JsonMapStore<S3Connection>(
        fileName: 's3_connection.json',
        tryParse: (raw) => raw is Map
            ? S3Connection.fromJson(Map<String, dynamic>.from(raw))
            : null,
        serialize: (value) => value.toJson(),
        logTag: 'TestRemoteProviderStore',
        directoryProvider: () => dir,
      ),
      secretStore: _MemorySecretStore(),
    );
    final connection = server.connection(prefix: 'videos/');
    await store.save(connection);
    provider = RemoteVideosProvider(store: store);
  });

  tearDown(() async {
    provider.dispose();
    await server.close();
    V3AccessCache.clear();
    try {
      await dir.delete(recursive: true);
    } catch (_) {
      // 忽略清理失败
    }
  });

  test('init 后加载配置、列举根目录并补全显示名（含锁定占位）', () async {
    await provider.init();
    expect(provider.initialized, isTrue);
    expect(provider.isConfigured, isTrue);
    expect(provider.connection!.normalizedPrefix, 'videos/');
    expect(provider.currentPrefix, 'videos/');
    expect(provider.breadcrumbs.single.label, 'videos');
    expect(
      provider.entries.map((e) => e.isFolder ? e.key : e.displayName).toList(),
      containsAll(<String>[
        'videos/sub/',
        vec('default')['renamedName'],
        '加密视频（需要密码）',
      ]),
    );
    final folder = provider.entries.firstWhere((e) => e.isFolder);
    await provider.openFolder(folder);
    expect(provider.currentPrefix, 'videos/sub/');
    expect(provider.breadcrumbs.map((c) => c.label).toList(),
        <String>['videos', 'sub']);
    await provider.goUp();
    expect(provider.currentPrefix, 'videos/');
    await provider.goUp();
    expect(provider.currentPrefix, 'videos/', reason: '不越过连接根前缀');
  });

  test('解锁：错误密码返回错误文案，正确密码更新条目', () async {
    await provider.init();
    var entry = provider.entryForKey(customKey)!;
    expect(entry.nameLocked, isTrue);
    final wrong = await provider.unlock(entry, 'wrong-password');
    expect(wrong, isNotNull);
    expect(provider.entryForKey(customKey)!.nameLocked, isTrue);

    final ok =
        await provider.unlock(entry, vec('custom')['password'] as String);
    expect(ok, isNull);
    entry = provider.entryForKey(customKey)!;
    expect(entry.nameLocked, isFalse);
    expect(entry.displayName, vec('custom')['renamedName']);
  });

  test('保存非法配置抛 FormatException；合法配置刷新客户端并加载目录', () async {
    await provider.init();
    await expectLater(
      provider.saveConnection(const S3Connection()),
      throwsA(isA<FormatException>()),
    );
    final updated = server.connection(prefix: 'videos/sub/');
    await provider.saveConnection(updated);
    expect(provider.connection!.prefix, 'videos/sub/');
    expect(provider.currentPrefix, 'videos/sub/');
    expect(provider.loadError, isNull);
    expect(provider.entries, isNotEmpty);
  });

  test('播放占用互斥且只释放自己持有的 key；操作租约切换会通知监听', () async {
    await provider.init();
    var notified = 0;
    provider.addListener(() => notified++);

    expect(provider.beginPlayback('videos/a.mp4'), isTrue);
    expect(provider.activePlaybackKey, 'videos/a.mp4');
    expect(provider.beginPlayback('videos/b.mp4'), isFalse);
    expect(provider.activePlaybackKey, 'videos/a.mp4');
    provider.releasePlayback('videos/b.mp4');
    expect(provider.activePlaybackKey, 'videos/a.mp4',
        reason: '非持有者释放不影响当前占用');
    provider.releasePlayback('videos/a.mp4');
    expect(provider.activePlaybackKey, isNull);
    expect(provider.beginPlayback('videos/b.mp4'), isTrue);
    provider.releasePlayback('videos/b.mp4');

    notified = 0;
    await provider.runRemoteOperation(() async {});
    expect(notified, greaterThanOrEqualTo(2), reason: '进入与退出操作租约都应通知');
  });

  test('局域网端点可用时自动切换，断开后回退默认端点', () async {
    final lanServer = FakeS3Server();
    await lanServer.start();
    lanServer.putObjectDirect(defaultKey, bytesOf('default'));
    lanServer.putObjectDirect(customKey, bytesOf('custom'));
    final lanProvider = RemoteVideosProvider(store: store);
    try {
      final base = server.connection(prefix: 'videos/');
      await store.save(base.copyWith(lanEndpoint: lanServer.endpoint));
      await lanProvider.init();
      expect(lanProvider.loadError, isNull);
      expect(lanProvider.activeKind, S3EndpointKind.lan);
      expect(
        lanProvider.activeConnection!.endpoint,
        lanServer.endpoint.replaceFirst(RegExp(r'/$'), ''),
      );

      await lanServer.close();
      await lanProvider.recheckEndpoint(force: true);
      expect(lanProvider.activeKind, S3EndpointKind.external);
      expect(
        lanProvider.activeConnection!.endpoint,
        server.endpoint.replaceFirst(RegExp(r'/$'), ''),
      );
      expect(lanProvider.loadError, isNull);
    } finally {
      lanProvider.dispose();
      await lanServer.close();
    }
  });
}
