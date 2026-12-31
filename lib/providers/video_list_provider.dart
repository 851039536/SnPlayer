// lib/providers/video_list_provider.dart — 视频列表状态门面（代际守卫扫描/提交后刷新/缩略图与元信息恢复委托协作对象）

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/storage_stats.dart';
import '../models/video_item.dart';
import '../models/video_metadata.dart';
import '../models/video_sort.dart';
import '../services/path_provider_service.dart';
import '../services/playback_cache_manager.dart';
import '../services/playback_position_store.dart';
import '../services/safe_delete_helper.dart';
import '../services/storage_service.dart';
import '../services/thumbnail_service.dart';
import '../services/v3_access_cache.dart';
import '../services/v3_file_service.dart';
import '../services/video_file_picker.dart';
import '../services/video_metadata_store.dart';
import 'crypto_operations.dart';
import 'crypto_progress_controller.dart';
import 'thumbnail_loader.dart';
import 'video_tool_task_controller.dart';
import 'video_list_query.dart';
import 'video_tool_operations.dart';

/// 列表扫描函数（测试可注入 fake）
typedef VideoListScan = Future<List<VideoItem>> Function();

/// 列表扫描后孤儿缓存清理函数（测试可注入 fake）
typedef VideoListOrphanCleanup = Future<void> Function(
  Set<String> liveVideoIds,
  bool Function() isCurrent,
);

/// 视频列表状态门面
///
/// 保留列表状态、筛选缓存与处理状态；加密导入/解密导出委托
/// [CryptoOperations]，查询/筛选/排序缓存委托 [VideoListQuery]，缩略图队列
/// 委托 [ThumbnailLoader]，对外公开 API 保持不变。
class VideoListProvider extends ChangeNotifier {
  VideoListProvider({
    VideoListScan? scanVideos,
    Future<void> Function()? initDirectories,
    VideoListOrphanCleanup? cleanupOrphanCaches,
    ThumbnailLoader? thumbnails,
  })  : _scanVideos = scanVideos ?? StorageService.scanEncryptedVideos,
        _initDirectories = initDirectories ?? StorageService.initDirectories,
        _cleanupOrphanCaches =
            cleanupOrphanCaches ?? _defaultCleanupOrphanCaches,
        _thumbnails = thumbnails ?? ThumbnailLoader() {
    _thumbnails.addListener(notifyListeners);
  }

  static Future<void> _defaultCleanupOrphanCaches(
    Set<String> liveVideoIds,
    bool Function() isCurrent,
  ) async {
    try {
      await StorageService.cleanupOrphanCaches(
        liveVideoIds,
        shouldContinue: isCurrent,
      );
    } catch (e) {
      debugPrint('[SnPlayer] VideoListProvider: 清理孤儿缓存失败: $e');
    }
  }

  final VideoListScan _scanVideos;
  final Future<void> Function() _initDirectories;
  final VideoListOrphanCleanup _cleanupOrphanCaches;
  final ThumbnailLoader _thumbnails;

  List<VideoItem> _videos = [];
  final Map<String, String> _processingState = {}; // id -> status text
  final VideoListQuery _query = VideoListQuery();

  /// 扫描代际：每次 [loadVideos] 递增；过期扫描结果/错误一律丢弃
  int _loadGeneration = 0;
  bool _disposed = false;

  late final CryptoOperations _cryptoOperations = CryptoOperations(
    setProcessingState: _setProcessingState,
    removeProcessingState: _removeProcessingState,
    reloadVideos: loadVideos,
  );

  late final VideoToolOperations _videoTools = VideoToolOperations(
    setProcessingState: _setProcessingState,
    removeProcessingState: _removeProcessingState,
    reloadVideos: loadVideos,
  );

  late final VideoToolTaskController _videoToolTask = VideoToolTaskController();

  /// 视频工具（裁剪/合并/压缩）操作门面
  VideoToolOperations get videoTools => _videoTools;

  /// 视频工具后台任务状态（非模态进度横幅数据源）
  VideoToolTaskController get videoToolTask => _videoToolTask;

  /// 启动缓存清理是否已触发（仅首次成功初始化目录后执行一次）
  bool _startupCleanupDone = false;

  /// 当前视图模式（网格/列表）
  VideoViewMode _viewMode = VideoViewMode.grid;

  /// 当前排序规则（默认与扫描顺序一致：加密时间新→旧）
  VideoSortOption _sortOption = VideoSortOption.encryptedAtDesc;

  // --- 公开 getters ---

  List<VideoItem> get videos => _videos;
  Map<String, String> get processingState => _processingState;
  VideoViewMode get viewMode => _viewMode;
  VideoSortOption get sortOption => _sortOption;
  String get searchQuery => _query.searchQuery;
  bool get isSearching => _query.isSearching;

  /// 列表内容/筛选版本号：原地删除/移动后 Selector 仍能感知需要重建
  int get listRevision => _query.revision;

  /// 设置搜索关键词（按显示名过滤，忽略大小写；空串清除搜索）
  void setSearchQuery(String query) {
    if (_query.setSearchQuery(query)) {
      notifyListeners();
    }
  }

  /// 切换网格/列表视图
  void toggleViewMode() {
    _viewMode = _viewMode == VideoViewMode.grid
        ? VideoViewMode.list
        : VideoViewMode.grid;
    notifyListeners();
  }

  /// 设置排序规则并重排全量列表（筛选缓存随之失效）
  void setSortOption(VideoSortOption option) {
    if (_sortOption == option) {
      return;
    }
    _sortOption = option;
    _applySort();
    _query.invalidate();
    notifyListeners();
  }

  void _applySort() {
    _videos.sort(_sortOption.compare);
  }

  bool _isCurrentLoad(int generation) =>
      !_disposed && generation == _loadGeneration;

  /// 加载视频列表并扫描文件
  ///
  /// - 代际守卫：并发/重叠的多次扫描只有最后一次结果会提交；过期扫描的成功或失败
  ///   都不会覆盖新列表或抛给调用方
  /// - 扫描提交后自动触发全量缩略图 + 元信息恢复（[ThumbnailLoader.loadAll]），
  ///   因此刷新/导入/工具提交后的刷新都能恢复缺失缩略图与元信息
  /// - 提交后按存活 id 清理孤儿缩略图/元信息（best-effort，不阻断列表）
  Future<void> loadVideos() async {
    if (_disposed) {
      return;
    }
    final generation = ++_loadGeneration;
    try {
      await _initDirectories();
      if (!_isCurrentLoad(generation)) {
        return;
      }

      // 启动时后台清理缓存（播放过期/LRU + 缩略图过期），不阻塞首屏
      if (!_startupCleanupDone) {
        _startupCleanupDone = true;
        unawaited(_runStartupCacheCleanup());
      }

      final scanned = await _scanVideos();
      if (!_isCurrentLoad(generation)) {
        return;
      }
      _videos = scanned;
      // 扫描结果默认已按加密时间倒序，这里再按当前规则兜底一次
      _applySort();
      _query.invalidate();
      notifyListeners();

      final liveIds = _videos.map((v) => v.id).toSet();
      // 全量恢复：缩略图队列 + 元信息补全（与缺失缩略图数量无关）
      unawaited(_restoreThumbnailsSafely(generation, List<VideoItem>.of(_videos)));
      await _runOrphanCleanup(liveIds, generation);
    } catch (e) {
      if (!_isCurrentLoad(generation)) {
        debugPrint('[SnPlayer] VideoListProvider.loadVideos: 过期扫描失败已忽略: $e');
        return;
      }
      rethrow;
    }
  }

  Future<void> _restoreThumbnailsSafely(
    int generation,
    List<VideoItem> videos,
  ) async {
    try {
      if (!_isCurrentLoad(generation)) {
        return;
      }
      await _thumbnails.loadAll(videos);
    } catch (e) {
      debugPrint('[SnPlayer] VideoListProvider: 恢复缩略图队列失败: $e');
    }
  }

  Future<void> _runOrphanCleanup(Set<String> liveIds, int generation) async {
    try {
      await _cleanupOrphanCaches(
        liveIds,
        () => _isCurrentLoad(generation),
      );
    } catch (e) {
      debugPrint('[SnPlayer] VideoListProvider: 清理孤儿缓存失败: $e');
    }
  }

  /// 启动时的缓存清理（失败不影响主流程）
  ///
  /// 延迟 5 秒执行，避免与首屏扫描/缩略图批量加载竞争 IO。
  /// 编排在此层完成：播放缓存清理 + 缩略图缓存过期清理。
  Future<void> _runStartupCacheCleanup() async {
    try {
      await Future.delayed(const Duration(seconds: 5));
      await PlaybackCacheManager.cleanupPlayCache();
      final thumbCacheDir = await PathProviderService.getThumbCacheDir();
      await ThumbnailService.cleanupExpiredCache(thumbCacheDir);
    } catch (e) {
      debugPrint('[SnPlayer] VideoListProvider: 启动缓存清理失败: $e');
    }
  }

  /// 获取指定文件夹下（且匹配搜索关键词）的视频
  ///
  /// 结果按文件夹缓存，仅在列表内容、文件夹归属或搜索关键词变化后重建，
  /// 保证同一筛选条件下返回**同一列表实例**（SliverGrid 据此避免无谓重建）。
  List<VideoItem> getVideosInFolder(String? folderName) {
    return _query.filter(_videos, folderName);
  }

  /// 直接注入视频列表（仅供单元测试使用）
  @visibleForTesting
  void debugSetVideos(List<VideoItem> videos) {
    _videos = videos;
    _query.invalidate();
  }

  /// 选择要加密的视频文件，返回读取路径与原始 URI（空列表 = 用户取消）
  Future<List<PickedVideo>> pickVideoFiles() =>
      _cryptoOperations.pickVideoFiles();

  /// 批量加密视频文件，返回成功/失败/删除计数
  ///
  /// 进度通过 [controller] 上报给模态进度对话框。
  /// 加密期间视频尚未出现在列表中，不写 processingState（卡片徽章无处渲染）。
  /// [deleteSourceOnSuccess] 为 true 时仅在单个文件导入成功后删除其源文件。
  Future<({int success, int failed, int deleted, int deleteFailed})>
      encryptVideos(
    List<PickedVideo> sources, {
    String? targetFolder,
    String? password,
    bool deleteSourceOnSuccess = false,
    CryptoProgressController? controller,
  }) =>
      _cryptoOperations.encryptVideos(
        sources,
        targetFolder: targetFolder,
        password: password,
        deleteSourceOnSuccess: deleteSourceOnSuccess,
        controller: controller,
      );

  /// 解密视频到导出目录
  ///
  /// 进度双通道：卡片徽章（processingState 文本）+ 模态进度对话框（[controller]）
  Future<bool> decryptAndExport(
    VideoItem video, {
    CryptoProgressController? controller,
  }) =>
      _cryptoOperations.decryptAndExport(video, controller: controller);

  /// 删除视频
  Future<bool> deleteVideo(VideoItem video) async {
    final success = await SafeDeleteHelper.safeDeleteVideo(video);
    if (success) {
      V3AccessCache.forget(video.id);
      // 同步清理磁盘缩略图缓存与在途标记
      await _thumbnails.forgetVideo(video);
      // 续播记录与元信息随视频一起失效（JSON 瞬态错误不影响删除结果）
      _runGuarded('删除视频时清理续播记录', () => PlaybackPositionStore.remove(video.id));
      _runGuarded('删除视频时清理元信息', () => VideoMetadataStore.remove(video.id));
      _videos.removeWhere((v) => v.id == video.id);
      _query.invalidate();
      notifyListeners();
    }
    return success;
  }

  /// 重命名视频
  Future<bool> renameVideo(VideoItem video, String newName) async {
    final success = await StorageService.renameVideo(video, newName);
    if (success) {
      // 直接更新现有对象，避免全量重扫
      video.displayName = newName;
      // 搜索按显示名过滤，改名后筛选缓存必须失效
      _query.invalidate();
      notifyListeners();
    }
    return success;
  }

  /// 用自定义密码解锁文件名称槽（GCM 校验），成功后在本次运行列表显示真实名称
  ///
  /// 返回 null 表示成功；否则返回用户可见的错误文本（如密码错误）。
  /// 仅内存缓存派生密钥与名称，不持久化。
  Future<String?> unlockVideo(VideoItem video, String password) async {
    final error = await V3FileService.unlockVideo(video, password);
    if (error == null) {
      _query.invalidate();
      notifyListeners();
    }
    return error;
  }

  /// 移动视频到文件夹
  Future<bool> moveVideo(VideoItem video, String? targetFolder) async {
    bool success;
    try {
      success = await StorageService.moveVideo(video, targetFolder);
    } catch (e) {
      debugPrint('[SnPlayer] VideoListProvider.moveVideo: $e');
      return false;
    }
    if (success) {
      // 归属变化影响筛选结果
      _query.invalidate();
      notifyListeners();
    }
    return success;
  }

  /// 应用播放时获取的元信息（写入模型 + 持久化 + 刷新 UI）
  ///
  /// 无效元信息（时长 <= 0 或宽高 0×0 等）直接忽略，保持缺失状态以便后台重试；
  /// 持久化失败（如 JSON 瞬态读取错误）只记录日志，不影响内存显示，也不会产生
  /// 未处理的异步异常。
  void applyVideoMetadata(VideoItem video, VideoMetadata metadata) {
    if (!metadata.isValid) {
      debugPrint('[SnPlayer] VideoListProvider.applyVideoMetadata: '
          '忽略无效元信息 ${video.id}');
      return;
    }
    video.applyMetadata(metadata);
    notifyListeners();
    _runGuarded(
      '元信息持久化',
      () => VideoMetadataStore.applyTo(video, metadata),
    );
  }

  /// 分批加载缩略图到磁盘缓存（不阻塞 UI）
  Future<void> loadThumbnails() async {
    try {
      await _thumbnails.loadAll(_videos);
    } catch (e) {
      debugPrint('[SnPlayer] VideoListProvider.loadThumbnails: $e');
    }
  }

  /// 取消缩略图加载（含后台生成队列）
  void cancelThumbnailLoading() => _thumbnails.cancel();

  /// 按可见范围加载缩略图（可视区懒加载）
  Future<void> loadVisibleThumbnails(
    List<VideoItem> visibleVideos,
    int startIndex,
    int endIndex,
  ) async {
    try {
      await _thumbnails.loadVisible(visibleVideos, startIndex, endIndex);
    } catch (e) {
      debugPrint('[SnPlayer] VideoListProvider.loadVisibleThumbnails: $e');
    }
  }

  // --- 存储统计 ---

  /// 获取存储统计
  Future<StorageStats> getStorageStats() => StorageService.getStorageStats();

  /// 清空全部缓存（播放缓存 + 缩略图磁盘缓存）
  ///
  /// 删除动作统一由 PlaybackCacheManager 执行（含 2 分钟在途护栏）；
  /// 这里负责清空视频对象的缩略图缓存引用并通知 UI 重新加载。
  Future<int> clearAllCache() async {
    final result = await PlaybackCacheManager.clearAllUserCache();
    final deleted =
        result.playDeleted + result.thumbDeleted + result.otherDeleted;

    _thumbnails.invalidateAll(_videos);

    if (deleted > 0) {
      debugPrint(
          '[SnPlayer] VideoListProvider.clearAllCache: 清空 $deleted 个缓存文件');
      notifyListeners();
    }

    return deleted;
  }

  // --- 内部方法 ---

  /// 异步任务静默执行：失败只记录日志，避免未处理异步异常
  void _runGuarded(String label, Future<void> Function() task) {
    unawaited(_runGuardedAsync(label, task));
  }

  Future<void> _runGuardedAsync(
    String label,
    Future<void> Function() task,
  ) async {
    try {
      await task();
    } catch (e) {
      debugPrint('[SnPlayer] VideoListProvider.$label: $e');
    }
  }

  void _setProcessingState(String videoId, String state) {
    _processingState[videoId] = state;
    notifyListeners();
  }

  void _removeProcessingState(String videoId) {
    _processingState.remove(videoId);
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _loadGeneration++;
    _thumbnails.removeListener(notifyListeners);
    _thumbnails.dispose();
    _videoToolTask.dispose();
    super.dispose();
  }
}
