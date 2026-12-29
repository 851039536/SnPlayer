// lib/screens/video_list_screen.dart — 视频列表主页面（权限初始化/文件夹标签/卡片网格/批量加密导入/缓存清理）

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/video_sort.dart';
import '../providers/folder_provider.dart';
import '../providers/video_list_provider.dart';
import '../services/permission_service.dart';
import '../theme/app_spacing.dart';
import '../widgets/folder_tabs.dart';
import '../widgets/status_view.dart';
import '../widgets/video_collection.dart';
import '../widgets/video_list_app_bar.dart';
import '../widgets/video_list_bottom_bar.dart';
import '../widgets/video_list_toolbar.dart';
import 'list_actions_handler.dart';
import 'video_actions_handler.dart';
import 'visible_thumbnail_scheduler.dart';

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

  /// 可见区缩略图调度器（滚动防抖 + 区间计算 + 去重请求）
  late final VisibleThumbnailScheduler _thumbnailScheduler;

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
    _thumbnailScheduler = VisibleThumbnailScheduler(
      scrollController: _scrollController,
      isMounted: () => mounted,
      trigger: () {
        if (mounted) {
          _thumbnailScheduler.loadVisibleForContext(context);
        }
      },
    )..attach();
    _initApp();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _videoProvider = context.read<VideoListProvider>();
  }

  /// 重置可见区间跟踪（列表内容变化后必须调用，否则去重会跳过应有的加载）
  void _resetVisibleRangeTracking() {
    _thumbnailScheduler.resetTracking();
  }

  /// 计算可见区间并请求缩略图
  void _loadThumbnailsForVisibleRange() {
    _thumbnailScheduler.loadVisibleForContext(context);
  }

  Future<void> _initApp() async {
    // 1. 请求权限
    final hasPerm = await PermissionService.requestStoragePermission();
    if (mounted) {
      setState(() { _hasPermission = hasPerm; });
    }

    if (!hasPerm) {
      if (mounted) {
        setState(() { _isInitializing = false; });
      }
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
    _thumbnailScheduler.dispose();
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
        body: const StatusView(loading: true, title: '正在初始化...'),
      );
    }

    if (!_hasPermission) {
      return Scaffold(
        backgroundColor: colorScheme.surface,
        body: StatusView(
          icon: Icons.folder_off_rounded,
          title: '需要存储权限才能访问视频文件',
          message: '请在设置中授予存储权限',
          action: FilledButton.icon(
            onPressed: _initApp,
            icon: const Icon(Icons.security_rounded),
            label: const Text('授予权限'),
          ),
        ),
      );
    }

    return Scaffold(
      // 不用 extendBody：内容不再绘制到底部栏之下，避免末尾卡片被遮挡
      appBar: _buildAppBar(),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: CustomScrollView(
          controller: _scrollController,
          slivers: [
            // 工具条（搜索 / 排序 / 卡片·紧凑视图切换）
            SliverToBoxAdapter(
              child: VideoListToolbar(
                onSearchChanged: _onSearchChanged,
                onSortSelected: _applySort,
                onToggleViewMode: _toggleViewMode,
              ),
            ),
            // 文件夹标签栏
            SliverToBoxAdapter(child: _buildFolderTabs()),
            // 视频列表（网格/列表视图）
            _buildVideoCollection(),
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
      bottomNavigationBar: VideoListBottomBar(
        onTap: () => ListActionsHandler.showStorageStats(context),
      ),
    );
  }

  /// 下拉/顶栏刷新：重扫列表并重新加载可见区缩略图
  Future<void> _refresh() async {
    await context.read<VideoListProvider>().loadVideos();
    _resetVisibleRangeTracking();
    if (mounted) {
      _loadThumbnailsForVisibleRange();
    }
  }

  PreferredSizeWidget _buildAppBar() {
    return VideoListAppBar(
      onRefresh: _refresh,
      onImport: () => ListActionsHandler.pickAndEncryptVideos(context),
      onCleanupCache: () => ListActionsHandler.cleanupCache(
        context,
        onVisibleRangeReset: _resetVisibleRangeTracking,
      ),
      onStorageStats: () => ListActionsHandler.showStorageStats(context),
    );
  }

  /// 搜索关键词变化：更新筛选并重新加载可见区缩略图
  void _onSearchChanged(String query) {
    context.read<VideoListProvider>().setSearchQuery(query);
    _reloadVisibleThumbnails();
  }

  void _toggleViewMode() {
    context.read<VideoListProvider>().toggleViewMode();
    _reloadVisibleThumbnails();
  }

  void _applySort(VideoSortOption option) {
    context.read<VideoListProvider>().setSortOption(option);
    _reloadVisibleThumbnails();
  }

  /// 视图/排序变化后：重置区间跟踪，下一帧按新布局重新加载可见缩略图
  void _reloadVisibleThumbnails() {
    _resetVisibleRangeTracking();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) { _loadThumbnailsForVisibleRange(); }
    });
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
            _reloadVisibleThumbnails();
          },
          onManage: () => ListActionsHandler.showFolderManagement(
              context, folderProvider),
        );
      },
    );
  }

  Widget _buildVideoCollection() {
    return VideoCollection(
      onTap: (video) => _actions.showActions(
        context,
        video,
        context.read<VideoListProvider>(),
      ),
    );
  }
}
