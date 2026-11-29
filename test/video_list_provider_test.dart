// test/video_list_provider_test.dart — VideoListProvider 筛选与可见区索引逻辑单元测试
//
// 重点覆盖两个曾出错的点：
// 1. getVideosInFolder 的筛选正确性，以及同一筛选下返回同一列表实例（供 Selector 去重）
// 2. 可见区间索引必须基于筛选后的列表，避免缩略图加载错位

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/models/video_item.dart';
import 'package:sn_player/models/video_metadata.dart';
import 'package:sn_player/models/video_sort.dart';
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
    thumbPath: '/tmp/$id.tenc',
    displayName: id,
    folderName: folder,
    fileSize: size,
    encryptedAt: date ?? DateTime(2026, 1, 1),
  );
}

void main() {
  // applyVideoMetadata 会触发元信息持久化（path_provider 平台通道），
  // 需要初始化测试绑定，否则会打印 binding 未初始化的告警
  TestWidgetsFlutterBinding.ensureInitialized();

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

      expect(provider.getVideosInFolder('f1').map((v) => v.id), ['big', 'small']);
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
    test('applyVideoMetadata 写入模型、格式化时长并通知', () {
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
}
