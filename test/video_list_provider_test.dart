// test/video_list_provider_test.dart — VideoListProvider 筛选与可见区索引逻辑单元测试
//
// 重点覆盖两个曾出错的点：
// 1. getVideosInFolder 的筛选正确性，以及同一筛选下返回同一列表实例（供 Selector 去重）
// 2. 可见区间索引必须基于筛选后的列表，避免缩略图加载错位

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sn_player/config/storage.dart';
import 'package:sn_player/models/video_item.dart';
import 'package:sn_player/models/video_metadata.dart';
import 'package:sn_player/models/video_sort.dart';
import 'package:sn_player/providers/thumbnail_loader.dart';
import 'package:sn_player/providers/video_list_provider.dart';

/// 构造测试用 VideoItem
VideoItem _video(
  String id, {
  String? folder,
  int size = 1024,
  DateTime? date,
}) {
  return VideoItem(
    id: id,
    encPath: '/tmp/$id.enc',
    displayName: id,
    folderName: folder,
    fileSize: size,
    encryptedAt: date ?? DateTime(2026, 1, 1),
  );
}

/// 记录 loadAll 调用的缩略图队列 fake（不启动真实后台生成/元信息补全）
class _FakeThumbnailLoader extends ThumbnailLoader {
  final List<List<VideoItem>> loadAllCalls = [];
  final List<List<VideoItem>> loadVisibleCalls = [];
  bool disposed = false;

  @override
  Future<void> loadAll(List<VideoItem> videos) async {
    loadAllCalls.add(List<VideoItem>.of(videos));
  }

  @override
  Future<void> loadVisible(
    List<VideoItem> visibleVideos,
    int startIndex,
    int endIndex,
  ) async {
    loadVisibleCalls.add(List<VideoItem>.of(visibleVideos));
  }

  @override
  void dispose() {
    disposed = true;
    super.dispose();
  }
}

void main() {
  // applyVideoMetadata 会触发元信息持久化（path_provider 平台通道），
  // 测试绑定初始化后把应用支持目录指向临时目录，验证真实落盘且不污染用户目录
  TestWidgetsFlutterBinding.ensureInitialized();

  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory supportDir;

  setUp(() async {
    supportDir = await Directory.systemTemp.createTemp('sn_provider_support_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (call) async {
      if (call.method == 'getApplicationSupportDirectory') {
        return supportDir.path;
      }
      return null;
    });
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
    try {
      await supportDir.delete(recursive: true);
    } catch (_) {
      // 忽略清理失败
    }
  });

  group('getVideosInFolder', () {
    test('根目录返回全量列表且为同一实例', () {
      final provider = VideoListProvider();
      final videos = [_video('a', folder: 'f1'), _video('b')];
      provider.debugSetVideos(videos);

      final result = provider.getVideosInFolder(null);

      expect(result, same(videos), reason: '根目录应直接复用 _videos，避免无谓复制');
    });

    test('按 folderName 正确筛选', () {
      final provider = VideoListProvider();
      provider.debugSetVideos([
        _video('a', folder: 'f1'),
        _video('b', folder: 'f2'),
        _video('c', folder: 'f1'),
      ]);

      final f1 = provider.getVideosInFolder('f1');

      expect(f1.map((v) => v.id), ['a', 'c']);
    });

    test('同一筛选条件重复调用返回同一实例（Selector 去重依赖此性质）', () {
      final provider = VideoListProvider();
      provider.debugSetVideos([_video('a', folder: 'f1')]);

      final first = provider.getVideosInFolder('f1');
      final second = provider.getVideosInFolder('f1');

      expect(second, same(first), reason: '同一筛选下必须是同一列表实例，否则 sliver 每次都会重建');
    });

    test('列表变更后缓存失效，返回新内容', () {
      final provider = VideoListProvider();
      provider.debugSetVideos([_video('a', folder: 'f1')]);
      expect(provider.getVideosInFolder('f1').length, 1);

      // 模拟重新扫描后内容变化
      provider.debugSetVideos([
        _video('a', folder: 'f1'),
        _video('b', folder: 'f1'),
      ]);

      expect(provider.getVideosInFolder('f1').length, 2);
    });
  });

  group('排序', () {
    test('切换规则重排全量列表，根目录仍返回同一实例', () {
      final provider = VideoListProvider();
      provider.debugSetVideos([
        _video('b', size: 300, date: DateTime(2026, 1, 1)),
        _video('a', size: 100, date: DateTime(2026, 1, 3)),
        _video('c', size: 200, date: DateTime(2026, 1, 2)),
      ]);
      final root = provider.getVideosInFolder(null);

      provider.setSortOption(VideoSortOption.nameAsc);
      expect(root.map((v) => v.id), ['a', 'b', 'c']);

      provider.setSortOption(VideoSortOption.sizeDesc);
      expect(root.map((v) => v.id), ['b', 'c', 'a']);

      provider.setSortOption(VideoSortOption.encryptedAtDesc);
      expect(root.map((v) => v.id), ['a', 'c', 'b']);

      expect(provider.getVideosInFolder(null), same(root),
          reason: '排序应原地重排，根目录继续复用同一列表实例');
    });

    test('排序后筛选结果保持排序顺序', () {
      final provider = VideoListProvider();
      provider.debugSetVideos([
        _video('small', folder: 'f1', size: 100),
        _video('big', folder: 'f1', size: 900),
        _video('other', folder: 'f2', size: 500),
      ]);

      provider.setSortOption(VideoSortOption.sizeDesc);

      expect(
          provider.getVideosInFolder('f1').map((v) => v.id), ['big', 'small']);
    });
  });

  group('搜索筛选', () {
    test('按显示名忽略大小写过滤，且与文件夹筛选叠加', () {
      final provider = VideoListProvider();
      provider.debugSetVideos([
        _video('Holiday', folder: 'f1'),
        _video('holiday2', folder: 'f2'),
        _video('work', folder: 'f1'),
      ]);

      provider.setSearchQuery('HOLI');

      expect(provider.getVideosInFolder(null).map((v) => v.id),
          ['Holiday', 'holiday2']);
      expect(provider.getVideosInFolder('f1').map((v) => v.id), ['Holiday']);
    });

    test('根目录搜索返回过滤副本，清空搜索后恢复原列表实例', () {
      final provider = VideoListProvider();
      final videos = [_video('a'), _video('b')];
      provider.debugSetVideos(videos);

      provider.setSearchQuery('a');
      final filtered = provider.getVideosInFolder(null);
      expect(filtered.map((v) => v.id), ['a']);
      expect(filtered, isNot(same(videos)));

      provider.setSearchQuery('');
      expect(provider.getVideosInFolder(null), same(videos));
    });

    test('相同关键词重复取用返回同一实例，换关键词后失效', () {
      final provider = VideoListProvider();
      provider.debugSetVideos([_video('alpha'), _video('beta')]);

      provider.setSearchQuery('a');
      final first = provider.getVideosInFolder(null);
      expect(provider.getVideosInFolder(null), same(first));

      provider.setSearchQuery('b');
      expect(provider.getVideosInFolder(null).map((v) => v.id), ['beta']);
    });

    test('无匹配时返回空列表', () {
      final provider = VideoListProvider();
      provider.debugSetVideos([_video('alpha')]);

      provider.setSearchQuery('zzz');

      expect(provider.isSearching, isTrue);
      expect(provider.getVideosInFolder(null), isEmpty);
    });

    test('关键词首尾空白被忽略', () {
      final provider = VideoListProvider();
      provider.debugSetVideos([_video('alpha')]);

      provider.setSearchQuery('  alpha  ');

      expect(provider.searchQuery, 'alpha');
      expect(provider.getVideosInFolder(null).length, 1);
    });
  });

  group('视频元信息', () {
    test('applyVideoMetadata 写入模型、格式化时长、通知并持久化', () async {
      final provider = VideoListProvider();
      final video = _video('a');
      provider.debugSetVideos([video]);
      var notified = 0;
      provider.addListener(() => notified++);

      provider.applyVideoMetadata(
        video,
        const VideoMetadata(
          duration: Duration(seconds: 754),
          width: 1920,
          height: 1080,
        ),
      );

      expect(video.durationLabel, '12:34');
      expect(video.resolutionLabel, '1920×1080');
      expect(notified, 1);

      // 等待后台元信息持久化完成，确认写盘成功且测试结束前无异步错误
      final metadataFile =
          File(p.join(supportDir.path, videoMetadataJsonFileName));
      for (int i = 0; i < 100 && !await metadataFile.exists(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(await metadataFile.exists(), isTrue);
    });

    test('未提取元信息时显示为 null', () {
      final video = _video('a');
      expect(video.durationLabel, isNull);
      expect(video.resolutionLabel, isNull);
    });
  });

  group('可见区索引（P0 回归防护）', () {
    test('筛选后的列表索引与全量列表索引不同 —— 证明必须传筛选列表', () {
      final provider = VideoListProvider();
      // 全量：f1 的 'b' 在全量中索引为 3
      provider.debugSetVideos([
        _video('a', folder: 'f2'),
        _video('b', folder: 'f1'),
        _video('c', folder: 'f2'),
        _video('d', folder: 'f1'),
      ]);

      final all = provider.getVideosInFolder(null);
      final f1 = provider.getVideosInFolder('f1');

      // 全量中 'd' 在索引 3；筛选后 'd' 在索引 1
      expect(all.indexWhere((v) => v.id == 'd'), 3);
      expect(f1.indexWhere((v) => v.id == 'd'), 1);

      // 这正是原实现传全量列表导致加载错位的根因：
      // 以筛选列表算出的索引 1 去索引全量列表会取到 'b'，属于另一个文件夹的视频
      expect(all[1].id, 'b');
      expect(f1[1].id, 'd');
    });

    test('筛选列表是子序列且保持原有相对顺序', () {
      final provider = VideoListProvider();
      provider.debugSetVideos([
        _video('a', folder: 'f1'),
        _video('b', folder: 'f2'),
        _video('c', folder: 'f1'),
      ]);

      final all = provider.getVideosInFolder(null);
      final f1 = provider.getVideosInFolder('f1');

      expect(f1.map((v) => v.id), ['a', 'c']);
      // 相对顺序与全量一致
      final allIds = all.map((v) => v.id).toList();
      final f1Ids = f1.map((v) => v.id).toList();
      expect(f1Ids, allIds.where(f1Ids.contains).toList());
    });
  });

  group('loadVideos 代际守卫与提交后恢复', () {
    test('并发扫描只有最新代际结果提交，旧代际不得覆盖列表或触发缩略图队列', () async {
      final loader = _FakeThumbnailLoader();
      final scans = <Completer<List<VideoItem>>>[
        Completer<List<VideoItem>>(),
        Completer<List<VideoItem>>(),
      ];
      var scanIndex = 0;
      final cleanupCalls = <Set<String>>[];
      final provider = VideoListProvider(
        initDirectories: () async {},
        scanVideos: () {
          final current = scans[scanIndex++];
          return current.future;
        },
        cleanupOrphanCaches: (liveIds, isCurrent) async {
          if (isCurrent()) {
            cleanupCalls.add(Set<String>.of(liveIds));
          }
        },
        thumbnails: loader,
      );
      addTearDown(provider.dispose);

      final first = provider.loadVideos();
      await Future<void>.delayed(Duration.zero);
      final second = provider.loadVideos();
      await Future<void>.delayed(Duration.zero);

      scans[1].complete([_video('new')]);
      await second;
      expect(provider.videos.map((v) => v.id), ['new']);
      expect(loader.loadAllCalls.length, 1);
      expect(loader.loadAllCalls.single.map((v) => v.id), ['new']);
      expect(cleanupCalls, [
        {'new'},
      ]);

      // 旧扫描晚到：结果必须被丢弃
      scans[0].complete([_video('old')]);
      await first;
      expect(provider.videos.map((v) => v.id), ['new']);
      expect(loader.loadAllCalls.length, 1, reason: '过期代际不得触发全量缩略图恢复');
      expect(cleanupCalls.length, 1, reason: '过期代际不得清理孤儿缓存');
    });

    test('当前代际扫描失败向上抛出；被更新代际取代的失败被静默忽略', () async {
      final loader = _FakeThumbnailLoader();
      var failNext = true;
      final provider = VideoListProvider(
        initDirectories: () async {},
        scanVideos: () async {
          if (failNext) {
            failNext = false;
            throw StateError('scan failed');
          }
          return [_video('ok')];
        },
        cleanupOrphanCaches: (_, __) async {},
        thumbnails: loader,
      );
      addTearDown(provider.dispose);

      await expectLater(provider.loadVideos(), throwsA(isA<StateError>()));
      expect(provider.videos, isEmpty);
      expect(loader.loadAllCalls, isEmpty);

      await provider.loadVideos();
      expect(provider.videos.map((v) => v.id), ['ok']);
      expect(loader.loadAllCalls.length, 1);

      // 过期代际的扫描失败不得抛给调用方，也不得覆盖新列表
      final scans = <Completer<List<VideoItem>>>[
        Completer<List<VideoItem>>(),
        Completer<List<VideoItem>>(),
      ];
      var scanIndex = 0;
      final slowProvider = VideoListProvider(
        initDirectories: () async {},
        scanVideos: () => scans[scanIndex++].future,
        cleanupOrphanCaches: (_, __) async {},
        thumbnails: _FakeThumbnailLoader(),
      );
      addTearDown(slowProvider.dispose);
      final staleLoad = slowProvider.loadVideos();
      await Future<void>.delayed(Duration.zero);
      final freshLoad = slowProvider.loadVideos();
      await Future<void>.delayed(Duration.zero);
      scans[1].complete([_video('fresh')]);
      await freshLoad;
      expect(slowProvider.videos.map((v) => v.id), ['fresh']);
      scans[0].completeError(StateError('late scan failed'));
      await expectLater(staleLoad, completes);
      expect(slowProvider.videos.map((v) => v.id), ['fresh']);
    });

    test('扫描提交后触发全量缩略图恢复与孤儿缓存清理（按存活 id）', () async {
      final loader = _FakeThumbnailLoader();
      final cleanupCalls = <Set<String>>[];
      final provider = VideoListProvider(
        initDirectories: () async {},
        scanVideos: () async => [
          _video('a', folder: 'f1'),
          _video('b'),
        ],
        cleanupOrphanCaches: (liveIds, isCurrent) async {
          expect(isCurrent(), isTrue);
          cleanupCalls.add(Set<String>.of(liveIds));
        },
        thumbnails: loader,
      );
      addTearDown(provider.dispose);

      await provider.loadVideos();

      expect(loader.loadAllCalls.length, 1);
      expect(loader.loadAllCalls.single.map((v) => v.id), ['a', 'b']);
      expect(cleanupCalls, [
        {'a', 'b'},
      ]);
    });

    test('metadata/sort 状态在刷新后保持：排序规则重新应用', () async {
      final provider = VideoListProvider(
        initDirectories: () async {},
        scanVideos: () async => [
          _video('small', size: 100),
          _video('big', size: 900),
        ],
        cleanupOrphanCaches: (_, __) async {},
        thumbnails: _FakeThumbnailLoader(),
      );
      addTearDown(provider.dispose);
      provider.setSortOption(VideoSortOption.sizeDesc);

      await provider.loadVideos();

      expect(provider.videos.map((v) => v.id), ['big', 'small']);
    });
  });

  group('applyVideoMetadata 守卫', () {
    test('0×0 无效元信息被忽略：不写入、不通知', () {
      final provider = VideoListProvider(
        initDirectories: () async {},
        scanVideos: () async => [],
        cleanupOrphanCaches: (_, __) async {},
        thumbnails: _FakeThumbnailLoader(),
      );
      addTearDown(provider.dispose);
      final video = _video('invalid');
      provider.debugSetVideos([video]);
      var notified = 0;
      provider.addListener(() => notified++);

      provider.applyVideoMetadata(
        video,
        const VideoMetadata(
          duration: Duration(seconds: 10),
          width: 0,
          height: 0,
        ),
      );

      expect(video.durationMs, isNull);
      expect(video.resolutionLabel, isNull);
      expect(notified, 0);
    });
  });
}
