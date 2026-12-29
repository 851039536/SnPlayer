// lib/providers/thumbnail_loader.dart — 缩略图加载器（单一后台循环串行排空最新代际：缓存校验→生成→元信息补全，按代际/身份提交）

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../config/media.dart';
import '../models/video_item.dart';
import '../models/video_metadata.dart';
import '../services/path_provider_service.dart';
import '../services/thumbnail_generator.dart';
import '../services/thumbnail_service.dart';
import '../services/video_metadata_store.dart';
import 'metadata_backfill_loader.dart';

/// 缩略图生成任务（测试可注入 fake）
typedef ThumbnailGenerateTask = Future<ThumbnailOutcome> Function(
  String encPath,
  String cacheDir,
  String videoId,
);

/// 缩略图缓存目录提供者（测试可注入）
typedef ThumbCacheDirProvider = Future<String> Function();

/// 缩略图加载器
///
/// 后台工作模型：
/// - 每次 [loadAll] 同步推进代际并替换为最新视频列表；无论旧代际是否有任务在跑，
///   唯一的后台循环都会在「当前任务结束」后立刻按最新代际继续排空，不会丢掉新待办
/// - 每个任务串行执行：先校验已有缓存，再生成缺失缩略图，最后无论缺失缩略图数量
///   如何都会对当前列表补全缺失/无效元信息
/// - 提交结果前校验代际与对象身份：过期任务/已删除对象不会写回缩略图路径或元信息
/// - 取消/失效/遗忘只推进代际与移除对象，绝不清空共享在途集合（避免同一视频被
///   并发重复解密）；在途任务仍会正常释放自己的 id
class ThumbnailLoader extends ChangeNotifier {
  ThumbnailLoader({
    ThumbnailGenerateTask? generateThumbnail,
    MetadataExtractTask? extractMetadata,
    ThumbCacheDirProvider? cacheDirProvider,
  })  : _generateThumbnail = generateThumbnail ??
            ThumbnailGenerator.generateThumbnailFromEncryptedPartial,
        _extractMetadata = extractMetadata,
        _cacheDirProvider =
            cacheDirProvider ?? PathProviderService.getThumbCacheDir {
    _metadataBackfill = MetadataBackfillLoader(
      extractMetadata: _extractMetadata,
      isInFlight: _inFlight.contains,
      beginInFlight: _beginInFlight,
      endInFlight: _endInFlight,
      waitForInFlight: _waitForInFlightRelease,
      onChanged: _notify,
    );
  }

  final ThumbnailGenerateTask _generateThumbnail;
  final MetadataExtractTask? _extractMetadata;
  final ThumbCacheDirProvider _cacheDirProvider;
  late final MetadataBackfillLoader _metadataBackfill;

  bool _disposed = false;
  int _generation = 0;
  bool _hasActiveGeneration = false;
  List<VideoItem> _currentVideos = const [];
  Set<VideoItem> _currentVideoSet = Set<VideoItem>.identity();
  String? _currentCacheDir;

  /// 正在解密/生成/校验的缩略图 id 集合（可见区加载、后台循环、元信息补全共享）
  final Set<String> _inFlight = {};
  final List<Completer<void>> _inFlightWaiters = [];

  bool _workerRunning = false;
  final List<Completer<void>> _idleWaiters = [];

  /// 通知 UI；dispose 后后台任务可能仍有残留回调，需静默丢弃
  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  bool _beginInFlight(String videoId) => _inFlight.add(videoId);

  void _endInFlight(String videoId) {
    _inFlight.remove(videoId);
    _signalInFlightRelease();
  }

  /// 等待任意在途任务释放（调用方随后会重新检查最新代际/在途状态）
  Future<void> _waitForInFlightRelease() {
    final completer = Completer<void>();
    _inFlightWaiters.add(completer);
    return completer.future;
  }

  void _signalInFlightRelease() {
    if (_inFlightWaiters.isEmpty) {
      return;
    }
    final waiters = List<Completer<void>>.of(_inFlightWaiters);
    _inFlightWaiters.clear();
    for (final waiter in waiters) {
      if (!waiter.isCompleted) {
        waiter.complete();
      }
    }
  }

  bool _isCurrent(int generation) =>
      !_disposed && _hasActiveGeneration && generation == _generation;

  bool _isCurrentLive(VideoItem video, int generation) =>
      _isCurrent(generation) && _currentVideoSet.contains(video);

  /// 等待当前代际的后台缩略图/元信息队列排空（测试用；不改变任何状态）
  Future<void> get backgroundIdle {
    if (!_workerRunning) {
      return Future<void>.value();
    }
    final completer = Completer<void>();
    _idleWaiters.add(completer);
    return completer.future;
  }

  /// 指定视频当前是否仍被在途任务占用（测试用）
  @visibleForTesting
  bool debugIsInFlight(String videoId) => _inFlight.contains(videoId);

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    _hasActiveGeneration = false;
    _currentVideos = const [];
    _currentVideoSet = Set<VideoItem>.identity();
    _currentCacheDir = null;
    _wakeIdleWaiters();
    super.dispose();
  }

  void _wakeIdleWaiters() {
    if (_idleWaiters.isEmpty) {
      return;
    }
    final waiters = List<Completer<void>>.of(_idleWaiters);
    _idleWaiters.clear();
    for (final waiter in waiters) {
      if (!waiter.isCompleted) {
        waiter.complete();
      }
    }
  }

  /// 全量恢复：校验/生成缺失缩略图并补全元信息（不阻塞调用方）
  ///
  /// 同步推进代际后异步获取缓存目录；期间若又有更新的 [loadAll]，本次直接放弃。
  Future<void> loadAll(List<VideoItem> videos) async {
    if (_disposed) {
      return;
    }
    final generation = ++_generation;
    String cacheDir;
    try {
      cacheDir = await _cacheDirProvider();
    } catch (e) {
      debugPrint('[SnPlayer] ThumbnailLoader.loadAll: 获取缓存目录失败: $e');
      return;
    }
    // 此处尚未置 _hasActiveGeneration=true，只校验代际是否仍是最新
    if (_disposed || generation != _generation) {
      return;
    }
    _currentVideos = List<VideoItem>.unmodifiable(videos);
    _currentVideoSet = Set<VideoItem>.identity()..addAll(videos);
    _currentCacheDir = cacheDir;
    _hasActiveGeneration = true;
    _ensureWorker();
  }

  void _ensureWorker() {
    if (_workerRunning || _disposed) {
      return;
    }
    _workerRunning = true;
    unawaited(_drainLoop());
  }

  /// 唯一后台循环：始终基于最新代际串行执行，直到当前代际的缩略图与元信息都处理完
  Future<void> _drainLoop() async {
    int? loopGeneration;
    var attemptedThumbs = <String>{};
    var metadataDone = false;
    try {
      while (!_disposed) {
        if (!_hasActiveGeneration) {
          break;
        }
        if (loopGeneration != _generation) {
          loopGeneration = _generation;
          attemptedThumbs = <String>{};
          metadataDone = false;
        }
        final generation = loopGeneration!;
        final current = _selectThumbTask(attemptedThumbs);
        if (current.video != null) {
          await _processThumbTask(
            current.video!,
            generation,
            attemptedThumbs,
          );
          continue;
        }
        if (current.blockedByInFlight) {
          await _waitForInFlightRelease();
          continue;
        }
        if (!metadataDone) {
          metadataDone = true;
          await _metadataBackfill.backfill(
            _currentVideos,
            isCurrent: () => _isCurrent(generation),
            isLive: (video) => _isCurrentLive(video, generation),
          );
          continue;
        }
        // 当前代际所有缩略图与元信息均处理完，退出循环
        break;
      }
    } catch (e) {
      debugPrint('[SnPlayer] ThumbnailLoader: 后台任务异常: $e');
    } finally {
      _workerRunning = false;
      _wakeIdleWaiters();
    }
  }

  /// 选择下一个待校验/生成的缩略图任务（不改状态，由调用方同步决定是否等待）
  ({VideoItem? video, bool blockedByInFlight}) _selectThumbTask(
    Set<String> attempted,
  ) {
    var blocked = false;
    for (final video in _currentVideos) {
      if (video.nameLocked || video.thumbCachePath != null) {
        continue;
      }
      if (attempted.contains(video.id)) {
        continue;
      }
      if (_inFlight.contains(video.id)) {
        blocked = true;
        continue;
      }
      return (video: video, blockedByInFlight: false);
    }
    return (video: null, blockedByInFlight: blocked);
  }

  /// 串行处理一个缩略图任务：缓存命中直接复用，否则后台生成；提交前校验代际/身份
  Future<void> _processThumbTask(
    VideoItem video,
    int generation,
    Set<String> attempted,
  ) async {
    final id = video.id;
    if (!_isCurrent(generation)) {
      return;
    }
    if (!_beginInFlight(id)) {
      // 可见区加载抢先处理同一视频：本轮不标记 attempted，等其结束后重试
      return;
    }
    final cacheDir = _currentCacheDir;
    bool changed = false;
    try {
      if (cacheDir == null) {
        return;
      }
      final cachedPath = await ThumbnailService.loadCachedThumbnail(cacheDir, id);
      if (_isCurrentLive(video, generation)) {
        if (cachedPath != null) {
          video.thumbCachePath = cachedPath;
          changed = true;
        } else {
          final outcome =
              await _generateThumbnail(video.encPath, cacheDir, id);
          if (!_isCurrentLive(video, generation)) {
            // 生成期间可能已删视频或切换了列表代际：新产物不再有归属，
            // 立即删除而不是留给下一次扫描，避免留下无主缩略图。
            final orphanPath = outcome.cachePath;
            if (orphanPath != null) {
              await ThumbnailService.deleteCachedThumbnail(orphanPath);
            }
            return;
          }
          final cachePath = outcome.cachePath;
          if (cachePath != null) {
            video.thumbCachePath = cachePath;
            changed = true;
          }
          final metadata = outcome.metadata;
          if (metadata != null && metadata.isValid) {
            final applied = await _applyGeneratedMetadata(
              video,
              metadata,
              generation,
            );
            changed = changed || applied;
          }
        }
      }
    } catch (e) {
      debugPrint('[SnPlayer] ThumbnailLoader: 缩略图任务失败 $id: $e');
    } finally {
      attempted.add(id);
      _endInFlight(id);
    }
    if (changed) {
      _notify();
    }
    // 让出主线程给 UI 渲染
    await Future<void>.delayed(Duration.zero);
  }

  /// 将生成时顺带提取的元信息写入模型并持久化（持久化失败只记录日志）
  Future<bool> _applyGeneratedMetadata(
    VideoItem video,
    VideoMetadata metadata,
    int generation,
  ) async {
    if (!metadata.isValid || !_isCurrentLive(video, generation)) {
      return false;
    }
    video.applyMetadata(metadata);
    try {
      await VideoMetadataStore.applyTo(video, metadata);
    } catch (e) {
      debugPrint('[SnPlayer] ThumbnailLoader: 元信息持久化失败 ${video.id}: $e');
    }
    return true;
  }

  /// 取消缩略图加载（含后台队列）；不清空共享在途集合
  void cancel() {
    _generation++;
    _hasActiveGeneration = false;
    _currentVideos = const [];
    _currentVideoSet = Set<VideoItem>.identity();
  }

  /// 按可见范围加载缩略图（可视区懒加载）
  ///
  /// [visibleVideos] 必须是网格**实际渲染**的那份列表（即
  /// `getVideosInFolder` 的结果），不能传入全量列表：
  /// 选中文件夹时全量列表与筛选列表索引不一致，会导致加载错位。
  /// 后台循环已经覆盖全量校验/生成，这里只对可见区优先做缓存命中校验。
  Future<void> loadVisible(
    List<VideoItem> visibleVideos,
    int startIndex,
    int endIndex,
  ) async {
    if (_disposed || !_hasActiveGeneration) {
      return;
    }
    final generation = _generation;
    String cacheDir;
    try {
      cacheDir = await _cacheDirProvider();
    } catch (e) {
      debugPrint('[SnPlayer] ThumbnailLoader.loadVisible: 获取缓存目录失败: $e');
      return;
    }
    final start = startIndex.clamp(0, visibleVideos.length);
    final end = endIndex.clamp(0, visibleVideos.length);
    bool changed = false;

    for (int i = start; i < end; i++) {
      if (!_isCurrent(generation)) {
        break;
      }
      final video = visibleVideos[i];
      if (video.thumbCachePath != null || video.nameLocked) {
        continue;
      }
      if (!_currentVideoSet.contains(video)) {
        continue;
      }
      if (!_beginInFlight(video.id)) {
        continue;
      }
      try {
        final path =
            await ThumbnailService.loadCachedThumbnail(cacheDir, video.id);
        if (path != null && _isCurrentLive(video, generation)) {
          video.thumbCachePath = path;
          changed = true;
        }
      } catch (e) {
        debugPrint('[SnPlayer] ThumbnailLoader.loadVisible: $e');
      } finally {
        _endInFlight(video.id);
      }

      if (i % thumbnailBatchSize == 0) {
        if (changed) {
          _notify();
          changed = false;
        }
        await Future<void>.delayed(Duration.zero);
      }
    }

    if (changed) {
      _notify();
    }
  }

  /// 清空全部缩略图缓存引用（用户清理缓存后调用）
  ///
  /// 推进代际使旧任务提交失效，但**不清空**共享在途集合：在途任务仍占用自己的
  /// id 直到结束，避免新一轮重复解密同一视频；随后应调用 [loadAll] 重新恢复。
  void invalidateAll(List<VideoItem> videos) {
    for (final video in videos) {
      video.thumbCachePath = null;
    }
    _generation++;
    _hasActiveGeneration = false;
    _currentVideos = List<VideoItem>.unmodifiable(videos);
    _currentVideoSet = Set<VideoItem>.identity()..addAll(videos);
  }

  /// 移除单个视频并删除其磁盘缩略图缓存（删除视频时调用）
  ///
  /// 只移除该视频对象，不触碰共享在途集合：仍在执行的旧任务因对象已不在当前
  /// 列表而在提交前被身份校验拦截，结束后自行释放 id。
  Future<void> forgetVideo(VideoItem video) async {
    _currentVideos = List<VideoItem>.unmodifiable(
      _currentVideos.where(
        (item) => !identical(item, video) && item.id != video.id,
      ),
    );
    _currentVideoSet = Set<VideoItem>.identity()..addAll(_currentVideos);
    final cachePath = video.thumbCachePath;
    video.thumbCachePath = null;
    if (cachePath == null) {
      return;
    }
    await ThumbnailService.deleteCachedThumbnail(cachePath);
  }
}
