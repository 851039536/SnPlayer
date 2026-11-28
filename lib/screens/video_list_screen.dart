// lib/screens/video_list_screen.dart — 视频列表主页面（权限初始化/文件夹标签/卡片网格/批量加密导入/缓存清理）

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/video_list_provider.dart';
import '../providers/folder_provider.dart';
import '../services/permission_service.dart';
import '../widgets/folder_tabs.dart';
import '../theme/app_font_size.dart';
import '../theme/app_sizes.dart';
import '../theme/app_spacing.dart';
import '../utils/grid_geometry.dart';
import '../widgets/video_grid.dart';
import '../widgets/video_list_bottom_bar.dart';
import 'list_actions_handler.dart';
import 'video_actions_handler.dart';

/// 视频列表主页面
///
/// AppBar + 文件夹标签 + 视频卡片网格 + 底部状态栏
class VideoListScreen extends StatefulWidget {
  const VideoListScreen({super.key});

  @override
  State<VideoListScreen> createState() => _VideoListScreenState();
}

class _VideoListScreenState extends State<VideoListScreen> {
  bool _hasPermission = false;
  bool _isInitializing = true;

  final ScrollController _scrollController = ScrollController();
  static const int _preloadRows = 2; // 上下各预加载 2 行

  /// 滚动防抖计时器（避免每帧触发缩略图加载）
  Timer? _scrollDebounce;

  /// 上次已请求的区间与筛选条件，用于跳过重复请求
  int _lastRangeStart = -1;
  int _lastRangeEnd = -1;
  String? _lastFolderKey;
  bool _lastFolderKeySet = false;

  /// 卡片操作分发器（含第三方播放的流式代理，dispose 时停止）
  final VideoActionsHandler _actions = VideoActionsHandler();

  /// 缓存的 Provider 引用
  ///
  /// dispose() 中不能再通过 context 查找祖先 Provider（元素树已失活，会抛
  /// "Looking up a deactivated widget's ancestor is unsafe"），故在此预先缓存。
  VideoListProvider? _videoProvider;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _initApp();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _videoProvider = context.read<VideoListProvider>();
  }

  /// 滚动监听：防抖后计算可见区间并请求缩略图
  ///
  /// 每帧直接触发会让同一区间被重复请求（导致同一视频并发重复解密），
  /// 故用 [_scrollDebounce] 合并连续滚动事件。
  void _onScroll() {
    _scrollDebounce?.cancel();
    _scrollDebounce = Timer(
      const Duration(milliseconds: 80),
      _loadThumbnailsForVisibleRange,
    );
  }

  /// 重置可见区间跟踪（列表内容变化后必须调用，否则去重会跳过应有的加载）
  void _resetVisibleRangeTracking() {
    _lastRangeStart = -1;
    _lastRangeEnd = -1;
    _lastFolderKeySet = false;
    _lastFolderKey = null;
  }

  /// 计算可见区间并请求缩略图
  ///
  /// 关键：区间索引必须基于**网格实际渲染的列表**（[getVideosInFolder]），
  /// 否则选中文件夹时索引会与全量列表错位，导致加载到错误的视频缩略图。
  void _loadThumbnailsForVisibleRange() {
    if (!mounted) { return; }
    final provider = context.read<VideoListProvider>();
    final folderProvider = context.read<FolderProvider>();
    final selectedFolder = folderProvider.selectedFolder;
    final videos = provider.getVideosInFolder(selectedFolder);
    if (videos.isEmpty) { return; }

    final range = GridGeometry.visibleRange(
      viewportWidth: MediaQuery.of(context).size.width,
      scrollOffset: _scrollController.offset,
      viewportHeight: _scrollController.position.viewportDimension,
      itemCount: videos.length,
      preloadRows: _preloadRows,
    );
    if (range.first >= range.last) { return; }

    // 区间与筛选条件均未变化：跳过重复请求
    if (_lastFolderKeySet &&
        _lastFolderKey == selectedFolder &&
        _lastRangeStart == range.first &&
        _lastRangeEnd == range.last) {
      return;
    }
    _lastFolderKeySet = true;
    _lastFolderKey = selectedFolder;
    _lastRangeStart = range.first;
    _lastRangeEnd = range.last;

    unawaited(provider.loadVisibleThumbnails(videos, range.first, range.last));
  }

  Future<void> _initApp() async {
    // 1. 请求权限
    final hasPerm = await PermissionService.requestStoragePermission();
    if (mounted) {
      setState(() { _hasPermission = hasPerm; });
    }

    if (!hasPerm) {
      setState(() { _isInitializing = false; });
      return;
    }

    // 2. 加载数据
    if (!mounted) { return; }
    final folderProvider = context.read<FolderProvider>();
    final videoProvider = context.read<VideoListProvider>();

    await folderProvider.loadFolders();
    await videoProvider.loadVideos();

    // 先展示网格（含占位图），缩略图后台异步加载
    if (mounted) {
      setState(() { _isInitializing = false; });
    }
    unawaited(videoProvider.loadThumbnails());

    // 首屏可见区缩略图（loadThumbnails 之外的兜底，确保当前视口优先）
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) { _loadThumbnailsForVisibleRange(); }
    });
  }

  @override
  void dispose() {
    _scrollDebounce?.cancel();
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    // 用缓存的引用，避免在 dispose 中查找已失活的祖先 Provider
    _videoProvider?.cancelThumbnailLoading();
    // 停止第三方播放器的流式解密代理
    unawaited(_actions.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    if (_isInitializing) {
      return Scaffold(
        backgroundColor: colorScheme.surface,
        body: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: AppSpacing.spacing5),
              Text('正在初始化...',
                style: TextStyle(color: colorScheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      );
    }

    if (!_hasPermission) {
      return Scaffold(
        backgroundColor: colorScheme.surface,
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.spacing8),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.folder_off_rounded, size: 72,
                  color: colorScheme.onSurfaceVariant.withValues(alpha: 0.5)),
                const SizedBox(height: AppSpacing.spacing7),
                Text('需要存储权限才能访问视频文件',
                  style: Theme.of(context).textTheme.titleMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: AppSpacing.spacing3),
                Text('请在设置中授予存储权限',
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: AppSpacing.spacing7),
                FilledButton.icon(
                  onPressed: _initApp,
                  icon: const Icon(Icons.security_rounded),
                  label: const Text('授予权限'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      // 不用 extendBody：内容不再绘制到底部栏之下，避免末尾卡片被遮挡
      appBar: _buildAppBar(),
      body: RefreshIndicator(
        onRefresh: () async {
          await context.read<VideoListProvider>().loadVideos();
          // 列表内容已变，重置区间跟踪并重新加载可见区缩略图
          _resetVisibleRangeTracking();
          if (mounted) { _loadThumbnailsForVisibleRange(); }
        },
        child: CustomScrollView(
          controller: _scrollController,
          slivers: [
            // 文件夹标签栏
            SliverToBoxAdapter(child: _buildFolderTabs()),
            // 视频列表
            _buildVideoGrid(),
            // 底部留白（给状态栏本身留呼吸空间，不依赖猜测的高度）
            SliverPadding(
              padding: EdgeInsets.only(
                bottom: AppSpacing.spacing4 +
                    MediaQuery.viewPaddingOf(context).bottom,
              ),
            ),
          ],
        ),
      ),
      floatingActionButton: null,
      bottomNavigationBar: VideoListBottomBar(
        onTap: () => ListActionsHandler.showStorageStats(context),
      ),
    );
  }

  PreferredSizeWidget _buildAppBar() {
    return AppBar(
      title: const Text(
        'SnPlayer',
        style: TextStyle(
          fontWeight: FontWeight.w700,
          fontSize: AppFontSize.xl,
          letterSpacing: -0.5,
        ),
      ),
      actions: [
        IconButton(
          icon: const Icon(Icons.add_rounded, size: AppSizes.iconSm),
          tooltip: '安全访问添加',
          onPressed: () => ListActionsHandler.pickAndEncryptVideos(context),
        ),
        IconButton(
          icon: const Icon(Icons.cleaning_services_rounded, size: AppSizes.iconSm),
          tooltip: '清理缓存',
          onPressed: () => ListActionsHandler.cleanupCache(
            context,
            onVisibleRangeReset: _resetVisibleRangeTracking,
          ),
        ),
        IconButton(
          icon: const Icon(Icons.storage_rounded, size: AppSizes.iconSm),
          tooltip: '存储统计',
          onPressed: () => ListActionsHandler.showStorageStats(context),
        ),
      ],
    );
  }

  Widget _buildFolderTabs() {
    return Consumer<FolderProvider>(
      builder: (context, folderProvider, _) {
        return FolderTabs(
          folders: folderProvider.folders,
          selectedFolder: folderProvider.selectedFolder,
          onSelect: (folderName) {
            folderProvider.selectFolder(folderName);
            // 切换筛选后列表内容变化，需重新计算可见区间缩略图
            _resetVisibleRangeTracking();
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) { _loadThumbnailsForVisibleRange(); }
            });
          },
          onManage: () => ListActionsHandler.showFolderManagement(
              context, folderProvider),
        );
      },
    );
  }

  Widget _buildVideoGrid() {
    return VideoGrid(
      onTap: (video) => _actions.showActions(
        context,
        video,
        context.read<VideoListProvider>(),
      ),
    );
  }

}
