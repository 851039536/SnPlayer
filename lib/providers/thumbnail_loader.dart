// lib/providers/thumbnail_loader.dart — 缩略图加载器（可见区懒加载 + 缺失缩略图后台队列 + 并发去重）

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../config/media.dart';
import '../models/video_item.dart';
import '../models/video_metadata.dart';
import '../services/path_provider_service.dart';
import '../services/thumbnail_service.dart';
import '../services/video_metadata_service.dart';
import '../services/video_metadata_store.dart';
import '../utils/cancellable.dart';

/// 缩略图加载器
///
/// 负责"解密 .tenc 到磁盘缓存"与"缺失缩略图的后台生成队列"，
/// 以 ChangeNotifier 对外通知进度，由 VideoListProvider 门面转发。
class ThumbnailLoader extends ChangeNotifier {
  final CancellationToken _token = CancellationToken();

  /// 后台缩略图生成队列
  final List<VideoItem> _missing = [];
  bool _isBackgroundGenRunning = false;

  /// 后台任务链（缩略图生成 → 元信息补全），避免重复 loadAll 时并发解密同一视频
  Future<void>? _backgroundWork;

  /// 正在解密中的缩略图 id 集合（可见区加载与后台队列共享）
  ///
  /// 滚动会高频重复请求同一区间，无此去重会导致同一视频被并发重复解密。
  final Set<String> _inFlight = {};

  bool _disposed = false;

  /// 通知 UI；dispose 后后台队列可能仍有残留回调，需静默丢弃
  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _token.cancel();
    super.dispose();
  }

  /// 分批加载缩略图到磁盘缓存（不阻塞 UI）
  Future<void> loadAll(List<VideoItem> videos) async {
    _token.reset();

    final cacheDir = await PathProviderService.getThumbCacheDir();
    final videosWithoutCache =
        videos.where((v) => v.thumbCachePath == null).toList();

    for (int i = 0; i < videosWithoutCache.length; i += thumbnailBatchSize) {
      if (_token.isCancelled) {
        break;
      }

      final end = (i + thumbnailBatchSize).clamp(0, videosWithoutCache.length);
      final batch = videosWithoutCache.sublist(i, end);

      await Future.wait(
        batch.map((video) async {
          try {
            await _decryptDeduped(video, cacheDir);

            // 收集缺失 .tenc 的视频，稍后后台逐条生成
            if (video.thumbCachePath == null &&
                !await ThumbnailService.hasEncryptedThumb(video.thumbPath)) {
              _missing.add(video);
            }
          } catch (e) {
            debugPrint('[SnPlayer] ThumbnailLoader.loadAll: $e');
          }
        }),
      );

      _notify();

      // 让出主线程给 UI 渲染
      await Future.delayed(Duration.zero);
    }

    // 启动后台任务链：先补齐缺失缩略图（顺带提取元信息），再补全其余视频的元信息
    if (_missing.isNotEmpty) {
      debugPrint(
          '[SnPlayer] ThumbnailLoader: 发现 ${_missing.length} 个视频缺少缩略图，启动后台生成队列');
    } else {
      debugPrint('[SnPlayer] ThumbnailLoader: 所有视频缩略图已就绪');
    }
    _ensureBackgroundWork(videos, cacheDir);
  }

  void _ensureBackgroundWork(List<VideoItem> videos, String cacheDir) {
    if (_backgroundWork != null) {
      return;
    }
    _backgroundWork = _runBackgroundWork(videos, cacheDir).whenComplete(() {
      _backgroundWork = null;
    });
    unawaited(_backgroundWork);
  }

  Future<void> _runBackgroundWork(
    List<VideoItem> videos,
    String cacheDir,
  ) async {
    if (_missing.isNotEmpty) {
      await _startBackgroundGeneration(cacheDir);
    }
    await _startMetadataBackfill(videos);
  }

  /// 取消缩略图加载（含后台生成队列）
  void cancel() {
    _token.cancel();
    _missing.clear();
  }

  /// 按可见范围加载缩略图（可视区懒加载）
  ///
  /// [visibleVideos] 必须是网格**实际渲染**的那份列表（即
  /// `getVideosInFolder` 的结果），不能传入全量列表：
  /// 选中文件夹时全量列表与筛选列表索引不一致，会导致加载错位。
  /// Flutter 内置 ImageCache 负责离屏缩略图的 LRU 淘汰。
  Future<void> loadVisible(
    List<VideoItem> visibleVideos,
    int startIndex,
    int endIndex,
  ) async {
    final cacheDir = await PathProviderService.getThumbCacheDir();
    final start = startIndex.clamp(0, visibleVideos.length);
    final end = endIndex.clamp(0, visibleVideos.length);
    bool changed = false;

    for (int i = start; i < end; i++) {
      if (_token.isCancelled) {
        break;
      }
      final video = visibleVideos[i];
      if (video.thumbCachePath != null) {
        continue;
      }

      try {
        final path = await _decryptDeduped(video, cacheDir);
        if (path != null) {
          changed = true;
        }
      } catch (e) {
        debugPrint('[SnPlayer] ThumbnailLoader.loadVisible: $e');
      }

      if (i % thumbnailBatchSize == 0) {
        if (changed) {
          _notify();
          changed = false;
        }
        await Future.delayed(Duration.zero);
      }
    }

    if (changed) {
      _notify();
    }
  }

  /// 清空全部缩略图缓存引用（用户清理缓存后调用）
  void invalidateAll(List<VideoItem> videos) {
    for (final video in videos) {
      video.thumbCachePath = null;
    }
    _inFlight.clear();
  }

  /// 移除单个视频的在途标记并删除其磁盘缩略图缓存（删除视频时调用）
  Future<void> forgetVideo(VideoItem video) async {
    _inFlight.remove(video.id);
    final cachePath = video.thumbCachePath;
    video.thumbCachePath = null;
    if (cachePath == null) {
      return;
    }
    await ThumbnailService.deleteCachedThumbnail(cachePath);
  }

  /// 解密单个视频的缩略图到磁盘缓存（带去重与超时）
  ///
  /// 同一视频并发调用时只有第一个会真正解密，其余直接复用其结果。
  /// 返回解密后的缓存路径（失败返回 null）。
  Future<String?> _decryptDeduped(
    VideoItem video,
    String cacheDir,
  ) {
    // 已就绪：直接返回
    if (video.thumbCachePath != null) {
      return Future.value(video.thumbCachePath);
    }
    // 已在解密中：跳过，避免重复解密同一视频
    if (!_inFlight.add(video.id)) {
      return Future.value(null);
    }

    return Future.any([
      ThumbnailService.decryptThumbnailToCache(
        video.id,
        video.thumbPath,
        cacheDir,
      ),
      Future.delayed(const Duration(seconds: 5), () => null),
    ]).then((path) {
      video.thumbCachePath = path;
      return path;
    }).whenComplete(() {
      _inFlight.remove(video.id);
    });
  }

  /// 后台生成缺失的缩略图（不阻塞 UI）
  ///
  /// 在 [loadAll] 完成后自动调用；逐条处理队列，每条完成后立即通知 UI 刷新。
  Future<void> _startBackgroundGeneration(String cacheDir) async {
    if (_isBackgroundGenRunning) {
      return;
    }
    _isBackgroundGenRunning = true;
    final total = _missing.length;
    debugPrint('[SnPlayer] ThumbnailLoader: 后台生成 $total 张缺失缩略图');
    _notify();

    final queue = List<VideoItem>.from(_missing);
    int completedCount = 0;

    try {
      for (final video in queue) {
        if (_token.isCancelled) {
          break;
        }

        // 可见区加载可能已就绪或正在解密同一视频：跳过，避免重复重解密
        if (video.thumbCachePath != null || !_inFlight.add(video.id)) {
          completedCount++;
          continue;
        }

        try {
          final outcome =
              await ThumbnailService.generateThumbnailFromEncryptedPartial(
            video.encPath,
            video.thumbPath,
            cacheDir,
            video.id,
          );
          video.thumbCachePath = outcome.cachePath;
          await _applyMetadata(video, outcome.metadata);
        } catch (e) {
          debugPrint('[SnPlayer] ThumbnailLoader: 后台缩略图生成异常 ${video.id}: $e');
        } finally {
          _inFlight.remove(video.id);
        }

        completedCount++;
        _notify();

        // 让出主线程给 UI 刷新
        await Future.delayed(const Duration(milliseconds: 50));
      }
    } finally {
      _missing.clear();
      _isBackgroundGenRunning = false;
      debugPrint('[SnPlayer] ThumbnailLoader: 后台缩略图生成队列完成（共 $completedCount 张）');
      _notify();
    }
  }

  /// 写入解出的元信息并持久化（video 字段与存储保持一致）
  Future<void> _applyMetadata(VideoItem video, VideoMetadata? metadata) async {
    if (metadata == null) {
      return;
    }
    video.applyMetadata(metadata);
    await VideoMetadataStore.save(video.id, metadata);
  }

  /// 补全元信息（缺少时长/分辨率的视频，后台逐条部分解密提取）
  ///
  /// 在缩略图队列之后串行执行，避免与缩略图生成重复部分解密同一视频；
  /// 部分解密无法解析（moov 在尾部）时留空，交由播放时补全。
  Future<void> _startMetadataBackfill(List<VideoItem> videos) async {
    final pending = videos.where((v) => v.durationMs == null).toList();
    if (pending.isEmpty) {
      return;
    }
    debugPrint('[SnPlayer] ThumbnailLoader: 补全 ${pending.length} 个视频的元信息');

    for (final video in pending) {
      if (_token.isCancelled) {
        break;
      }
      // 元信息已就绪或正在被缩略图队列处理：跳过
      if (video.durationMs != null || _inFlight.contains(video.id)) {
        continue;
      }
      final metadata = await VideoMetadataService.extractFromEncrypted(
        video.encPath,
        video.id,
      );
      if (metadata != null) {
        video.applyMetadata(metadata);
        await VideoMetadataStore.save(video.id, metadata);
        _notify();
      }
      // 让出主线程，避免连续解密抢占 UI/IO
      await Future.delayed(const Duration(milliseconds: 50));
    }
  }
}
