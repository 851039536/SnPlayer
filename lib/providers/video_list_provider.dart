// lib/providers/video_list_provider.dart — 视频列表状态门面（列表/筛选/处理状态，导入导出与缩略图委托协作对象）

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../config/crypto.dart';
import '../models/storage_stats.dart';
import '../models/video_item.dart';
import '../models/video_metadata.dart';
import '../models/video_sort.dart';
import '../services/playback_cache_manager.dart';
import '../services/playback_position_store.dart';
import '../services/safe_delete_helper.dart';
import '../services/storage_service.dart';
import '../services/v3_access_cache.dart';
import '../services/v3_file_service.dart';
import '../services/video_export_service.dart';
import '../services/video_file_picker.dart';
import '../services/video_import_service.dart';
import '../services/video_metadata_store.dart';
import 'crypto_progress_controller.dart';
import 'thumbnail_loader.dart';

/// 视频列表状态门面
///
/// 保留列表状态、筛选缓存与处理状态；加密导入、解密导出、文件选择与
/// 缩略图队列分别委托给服务/协作对象，对外公开 API 保持不变。
class VideoListProvider extends ChangeNotifier {
  VideoListProvider() {
    _thumbnails.addListener(notifyListeners);
  }

  List<VideoItem> _videos = [];
  final Map<String, String> _processingState = {}; // id -> status text
  final ThumbnailLoader _thumbnails = ThumbnailLoader();

  /// 筛选结果缓存：folderName -> 该文件夹下的视频列表
  ///
  /// 避免每次 build 都 `.toList()` 产生新列表实例（会让 SliverGrid 每帧重建）。
  /// key 用 [String?] 表示根目录（null）。
  final Map<String?, List<VideoItem>> _folderCache = {};

  /// 缓存版本号：[_videos] 或视频的 folderName 变化时自增，用于让 [_folderCache] 失效
  int _folderCacheVersion = 0;
  int _folderCacheBuiltVersion = -1;

  /// 启动缓存清理是否已触发（仅首次 loadVideos 时执行一次）
  bool _startupCleanupDone = false;

  /// 当前视图模式（网格/列表）
  VideoViewMode _viewMode = VideoViewMode.grid;

  /// 当前排序规则（默认与扫描顺序一致：加密时间新→旧）
  VideoSortOption _sortOption = VideoSortOption.encryptedAtDesc;

  /// 搜索关键词（已 trim），空串表示未搜索
  String _searchQuery = '';

  /// 关键词小写形式，避免每次过滤都重复转换
  String _searchLower = '';

  // --- 公开 getters ---

  List<VideoItem> get videos => _videos;
  Map<String, String> get processingState => _processingState;
  VideoViewMode get viewMode => _viewMode;
  VideoSortOption get sortOption => _sortOption;
  String get searchQuery => _searchQuery;
  bool get isSearching => _searchQuery.isNotEmpty;

  /// 设置搜索关键词（按显示名过滤，忽略大小写；空串清除搜索）
  void setSearchQuery(String query) {
    final trimmed = query.trim();
    if (trimmed == _searchQuery) {
      return;
    }
    _searchQuery = trimmed;
    _searchLower = trimmed.toLowerCase();
    _invalidateFolderCache();
    notifyListeners();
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
    _invalidateFolderCache();
    notifyListeners();
  }

  void _applySort() {
    _videos.sort(_sortOption.compare);
  }

  /// 加载视频列表并扫描文件
  Future<void> loadVideos() async {
    await StorageService.initDirectories();

    // 启动时后台清理缓存（播放过期/LRU + 缩略图过期），不阻塞首屏
    if (!_startupCleanupDone) {
      _startupCleanupDone = true;
      unawaited(_runStartupCacheCleanup());
    }

    _videos = await StorageService.scanEncryptedVideos();
    // 扫描结果默认已按加密时间倒序，这里再按当前规则兜底一次
    _applySort();
    _invalidateFolderCache();
    notifyListeners();
  }

  /// 启动时的缓存清理（失败不影响主流程）
  ///
  /// 延迟 5 秒执行，避免与首屏扫描/缩略图批量加载竞争 IO
  Future<void> _runStartupCacheCleanup() async {
    try {
      await Future.delayed(const Duration(seconds: 5));
      await PlaybackCacheManager.performStartupCleanup();
    } catch (e) {
      debugPrint('[SnPlayer] VideoListProvider: 启动缓存清理失败: $e');
    }
  }

  /// 获取指定文件夹下（且匹配搜索关键词）的视频
  ///
  /// 结果按文件夹缓存，仅在 [_videos]、文件夹归属或搜索关键词变化后重建，
  /// 保证同一筛选条件下返回**同一列表实例**（SliverGrid 据此避免无谓重建）。
  List<VideoItem> getVideosInFolder(String? folderName) {
    if (_folderCacheBuiltVersion != _folderCacheVersion) {
      _folderCache.clear();
      _folderCacheBuiltVersion = _folderCacheVersion;
    }

    // 无搜索且为根目录：直接复用原列表，避免无谓复制
    if (_searchLower.isEmpty && folderName == null) {
      return _videos;
    }

    final cached = _folderCache[folderName];
    if (cached != null) {
      return cached;
    }

    final filtered = _videos.where((v) {
      if (folderName != null && v.folderName != folderName) {
        return false;
      }
      return _searchLower.isEmpty ||
          v.displayName.toLowerCase().contains(_searchLower);
    }).toList();
    _folderCache[folderName] = filtered;
    return filtered;
  }

  /// 让筛选缓存失效（列表内容或视频归属变化后必须调用）
  void _invalidateFolderCache() {
    _folderCacheVersion++;
  }

  /// 直接注入视频列表（仅供单元测试使用）
  @visibleForTesting
  void debugSetVideos(List<VideoItem> videos) {
    _videos = videos;
    _invalidateFolderCache();
  }

  /// 选择要加密的视频文件，返回路径列表（空列表 = 用户取消）
  Future<List<String>> pickVideoFiles() => VideoFilePicker.pickVideos();

  /// 批量加密视频文件，返回成功/失败计数
  ///
  /// 进度通过 [controller] 上报给模态进度对话框。
  /// 加密期间视频尚未出现在列表中，不写 processingState（卡片徽章无处渲染）。
  Future<({int success, int failed})> encryptVideos(
    List<String> paths, {
    String? targetFolder,
    String? password,
    CryptoProgressController? controller,
  }) async {
    final result = await VideoImportService.importVideos(
      paths,
      targetFolder: targetFolder,
      password: password ?? defaultPassword,
      onFileStart: ({
        required String fileName,
        required int current,
        required int total,
      }) {
        controller?.nextFile(
          fileName: fileName,
          current: current,
          total: total,
        );
      },
      onProgress: (progress) => controller?.updateProgress(progress),
    );

    // 循环结束后只扫描一次
    await loadVideos();
    // 立即加载缩略图，让新添加的视频可见时就有封面
    unawaited(loadThumbnails());

    return result;
  }

  /// 解密视频到导出目录
  ///
  /// 进度双通道：卡片徽章（processingState 文本）+ 模态进度对话框（[controller]）
  Future<bool> decryptAndExport(
    VideoItem video, {
    CryptoProgressController? controller,
  }) async {
    final videoId = video.id;
    _setProcessingState(videoId, '正在解密...');

    try {
      final success = await VideoExportService.exportDecrypted(
        video,
        onProgress: (progress) {
          controller?.updateProgress(progress);
          _setProcessingState(
              videoId, '解密中 ${(progress * 100).toStringAsFixed(0)}%');
        },
      );
      if (!success) {
        _setProcessingState(videoId, '解密失败');
        await Future.delayed(const Duration(seconds: 3));
      }
      return success;
    } finally {
      _removeProcessingState(videoId);
    }
  }

  /// 删除视频
  Future<bool> deleteVideo(VideoItem video) async {
    final success = await SafeDeleteHelper.safeDeleteVideo(video);
    if (success) {
      V3AccessCache.forget(video.id);
      // 同步清理磁盘缩略图缓存与在途标记
      await _thumbnails.forgetVideo(video);
      // 续播记录与元信息随视频一起失效
      unawaited(PlaybackPositionStore.remove(video.id));
      unawaited(VideoMetadataStore.remove(video.id));
      _videos.removeWhere((v) => v.id == video.id);
      _invalidateFolderCache();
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
      _invalidateFolderCache();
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
      _invalidateFolderCache();
      notifyListeners();
    }
    return error;
  }

  /// 移动视频到文件夹
  Future<bool> moveVideo(VideoItem video, String? targetFolder) async {
    final success = await StorageService.moveVideo(video, targetFolder);
    if (success) {
      video.folderName = targetFolder;
      // 归属变化影响筛选结果
      _invalidateFolderCache();
      notifyListeners();
    }
    return success;
  }

  /// 应用播放时获取的元信息（写入模型 + 持久化 + 刷新 UI）
  void applyVideoMetadata(VideoItem video, VideoMetadata metadata) {
    unawaited(VideoMetadataStore.applyTo(video, metadata));
    notifyListeners();
  }

  /// 分批加载缩略图到磁盘缓存（不阻塞 UI）
  Future<void> loadThumbnails() => _thumbnails.loadAll(_videos);

  /// 取消缩略图加载（含后台生成队列）
  void cancelThumbnailLoading() => _thumbnails.cancel();

  /// 按可见范围加载缩略图（可视区懒加载）
  Future<void> loadVisibleThumbnails(
    List<VideoItem> visibleVideos,
    int startIndex,
    int endIndex,
  ) =>
      _thumbnails.loadVisible(visibleVideos, startIndex, endIndex);

  // --- 存储统计 ---

  /// 获取存储统计
  Future<StorageStats> getStorageStats() => StorageService.getStorageStats();

  /// 清空全部缓存（播放缓存 + 缩略图磁盘缓存）
  ///
  /// 删除动作统一由 PlaybackCacheManager 执行（含 2 分钟在途护栏）；
  /// 这里负责清空视频对象的缩略图缓存引用并通知 UI 重新加载。
  Future<int> clearAllCache() async {
    final result = await PlaybackCacheManager.clearAllUserCache();
    final deleted = result.playDeleted + result.thumbDeleted;

    _thumbnails.invalidateAll(_videos);

    if (deleted > 0) {
      debugPrint(
          '[SnPlayer] VideoListProvider.clearAllCache: 清空 $deleted 个缓存文件');
      notifyListeners();
    }

    return deleted;
  }

  /// 清理孤儿缩略图
  Future<int> cleanOrphanThumbnails() async {
    return await StorageService.cleanOrphanThumbnails();
  }

  // --- 内部方法 ---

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
    _thumbnails.removeListener(notifyListeners);
    _thumbnails.dispose();
    super.dispose();
  }
}
