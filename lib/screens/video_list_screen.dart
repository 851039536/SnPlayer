// lib/screens/video_list_screen.dart — 视频列表主页面（启动状态机/单飞初始化/生命周期恢复/权限单次导航/文件夹标签/卡片网格/导入/缓存清理）

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/video_sort.dart';
import '../providers/folder_provider.dart';
import '../providers/video_list_provider.dart';
import '../services/permission_service.dart';
import '../theme/app_spacing.dart';
import '../widgets/app_snack_bar.dart';
import '../widgets/folder_tabs.dart';
import '../widgets/status_view.dart';
import '../widgets/video_collection.dart';
import '../widgets/video_dialogs.dart';
import '../widgets/video_list_app_bar.dart';
import '../widgets/video_list_bottom_bar.dart';
import '../widgets/video_list_toolbar.dart';
import 'list_actions_handler.dart';
import 'video_actions_handler.dart';
import 'visible_thumbnail_scheduler.dart';

enum _StartupPhase { loading, permissionRequired, error, ready }

class VideoListScreen extends StatefulWidget {
  const VideoListScreen({super.key});

  @override
  State<VideoListScreen> createState() => _VideoListScreenState();
}

class _VideoListScreenState extends State<VideoListScreen>
    with WidgetsBindingObserver {
  _StartupPhase _phase = _StartupPhase.loading;
  String? _startupError;
  StoragePermissionRequirement? _permissionRequirement;

  Future<void>? _initInFlight;
  bool _permissionRequestInFlight = false;
  bool _pendingImportAfterPermission = false;
  bool _importFlowInFlight = false;

  final ScrollController _scrollController = ScrollController();
  late final VisibleThumbnailScheduler _thumbnailScheduler;
  final VideoActionsHandler _actions = VideoActionsHandler();

  VideoListProvider? _videoProvider;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _thumbnailScheduler = VisibleThumbnailScheduler(
      scrollController: _scrollController,
      isMounted: () => mounted,
      trigger: () {
        if (mounted) {
          _thumbnailScheduler.loadVisibleForContext(context);
        }
      },
    )..attach();
    unawaited(_initApp());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _videoProvider = context.read<VideoListProvider>();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      unawaited(_onAppResumed());
    }
  }

  void _resetVisibleRangeTracking() => _thumbnailScheduler.resetTracking();

  void _loadThumbnailsForVisibleRange() {
    _thumbnailScheduler.loadVisibleForContext(context);
  }

  Future<void> _initApp() {
    final inFlight = _initInFlight;
    if (inFlight != null) {
      return inFlight;
    }
    late final Future<void> tracked;
    tracked = _runInitApp().whenComplete(() {
      if (identical(_initInFlight, tracked)) {
        _initInFlight = null;
      }
    });
    _initInFlight = tracked;
    return tracked;
  }

  Future<void> _runInitApp() async {
    if (!mounted) {
      return;
    }
    setState(() {
      _phase = _StartupPhase.loading;
      _startupError = null;
    });
    try {
      final status = await PermissionService.checkStoragePermission();
      if (!mounted) {
        return;
      }
      _permissionRequirement = status.requirement;
      if (!status.granted) {
        setState(() => _phase = _StartupPhase.permissionRequired);
        return;
      }
      final folderProvider = context.read<FolderProvider>();
      final videoProvider = context.read<VideoListProvider>();
      await folderProvider.loadFolders();
      if (!mounted) {
        return;
      }
      // loadVideos 提交后自动触发全量缩略图/元信息恢复
      await videoProvider.loadVideos();
      if (!mounted) {
        return;
      }
      setState(() {
        _phase = _StartupPhase.ready;
        _startupError = null;
      });
      _resetVisibleRangeTracking();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _phase == _StartupPhase.ready) {
          _loadThumbnailsForVisibleRange();
        }
      });
    } catch (e) {
      debugPrint('[SnPlayer] VideoListScreen 初始化失败: $e');
      if (!mounted) {
        return;
      }
      setState(() {
        _phase = _StartupPhase.error;
        _startupError = '初始化失败，请检查存储权限后重试\n$e';
      });
    } finally {
      // 任何提前返回路径都不得停留在 loading 态
      if (mounted && _phase == _StartupPhase.loading) {
        setState(() {
          _phase = _StartupPhase.error;
          _startupError ??= '初始化未完成，请重试';
        });
      }
    }
  }

  Future<StoragePermissionStatus?> _checkPermissionSafely() async {
    try {
      return await PermissionService.checkStoragePermission();
    } catch (e) {
      debugPrint('[SnPlayer] VideoListScreen 检查权限失败: $e');
      return null;
    }
  }

  Future<void> _onAppResumed() async {
    if (!mounted || _initInFlight != null) {
      return;
    }
    if (_phase == _StartupPhase.ready) {
      if (!_pendingImportAfterPermission) {
        return;
      }
      final status = await _checkPermissionSafely();
      if (!mounted) {
        return;
      }
      if (status == null || !status.granted) {
        _pendingImportAfterPermission = false;
        return;
      }
      _permissionRequirement = status.requirement;
      await _resumePendingImport();
      return;
    }
    if (_phase == _StartupPhase.loading) {
      return;
    }
    final status = await _checkPermissionSafely();
    if (!mounted || status == null) {
      return;
    }
    _permissionRequirement = status.requirement;
    if (status.granted) {
      await _initApp();
    }
  }

  Future<void> _onGrantPermission() async {
    if (_permissionRequestInFlight) {
      return;
    }
    setState(() {
      _permissionRequestInFlight = true;
      _startupError = null;
    });
    try {
      final granted = await PermissionService.requestStoragePermission();
      if (!mounted) {
        return;
      }
      if (granted) {
        await _initApp();
        return;
      }
      final status = await _checkPermissionSafely();
      if (!mounted) {
        return;
      }
      if (status != null) {
        _permissionRequirement = status.requirement;
        if (status.granted) {
          await _initApp();
          return;
        }
      }
      if (_phase == _StartupPhase.loading || _phase == _StartupPhase.ready) {
        return;
      }
      final isManage = _permissionRequirement !=
          StoragePermissionRequirement.legacyStorage;
      setState(() {
        _phase = _StartupPhase.permissionRequired;
        _startupError = isManage
            ? '尚未获得「所有文件访问」权限，请授权后返回应用'
            : '尚未授予存储权限，请重试';
      });
    } catch (e) {
      debugPrint('[SnPlayer] VideoListScreen 请求权限失败: $e');
      if (!mounted) {
        return;
      }
      setState(() {
        _phase = _StartupPhase.error;
        _startupError = '打开权限设置失败，请重试\n$e';
      });
    } finally {
      if (mounted) {
        setState(() => _permissionRequestInFlight = false);
      } else {
        _permissionRequestInFlight = false;
      }
    }
  }

  Future<void> _startImport() async {
    if (_importFlowInFlight) {
      return;
    }
    _importFlowInFlight = true;
    try {
      final status = await _checkPermissionSafely();
      if (!mounted) {
        return;
      }
      if (status == null) {
        AppSnackBar.show(context, '无法检查存储权限，请重试', isError: true);
        return;
      }
      _permissionRequirement = status.requirement;
      if (status.granted) {
        await _runImportFlow();
        return;
      }
      if (status.requirement == StoragePermissionRequirement.legacyStorage) {
        final granted = await PermissionService.requestStoragePermission();
        if (!mounted) {
          return;
        }
        if (granted) {
          await _runImportFlow();
        } else {
          AppSnackBar.show(context, '未授予存储权限，无法导入视频', isError: true);
        }
        return;
      }
      // Android 11+：告知用户后单次跳转「所有文件访问」设置；返回后由生命周期恢复导入
      final goSettings = await VideoDialogs.showFullAccessGuide(context);
      if (goSettings == true && mounted) {
        _pendingImportAfterPermission = true;
        await PermissionService.openPermissionSettings();
      }
    } catch (e) {
      debugPrint('[SnPlayer] VideoListScreen 导入入口失败: $e');
      if (mounted) {
        AppSnackBar.show(context, '导入失败，请重试', isError: true);
      }
    } finally {
      _importFlowInFlight = false;
    }
  }

  Future<void> _resumePendingImport() async {
    if (!_pendingImportAfterPermission || _importFlowInFlight || !mounted) {
      return;
    }
    _pendingImportAfterPermission = false;
    _importFlowInFlight = true;
    try {
      await _runImportFlow();
    } finally {
      _importFlowInFlight = false;
    }
  }

  Future<void> _runImportFlow() async {
    try {
      await ListActionsHandler.importVideos(context);
    } catch (e) {
      debugPrint('[SnPlayer] VideoListScreen 导入失败: $e');
      if (mounted) {
        AppSnackBar.show(context, '导入失败，请重试', isError: true);
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _thumbnailScheduler.dispose();
    _scrollController.dispose();
    _videoProvider?.cancelThumbnailLoading();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    if (_phase != _StartupPhase.ready) {
      return _buildStartupScaffold(colorScheme);
    }
    return Scaffold(
      appBar: _buildAppBar(),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: CustomScrollView(
          controller: _scrollController,
          slivers: [
            SliverToBoxAdapter(
              child: VideoListToolbar(
                onSearchChanged: _onSearchChanged,
                onSortSelected: _applySort,
                onToggleViewMode: _toggleViewMode,
              ),
            ),
            SliverToBoxAdapter(child: _buildFolderTabs()),
            _buildVideoCollection(),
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

  Widget _buildStartupScaffold(ColorScheme colorScheme) {
    final Widget body;
    if (_phase == _StartupPhase.loading) {
      body = const StatusView(loading: true, title: '正在初始化...');
    } else if (_phase == _StartupPhase.permissionRequired) {
      body = _buildPermissionView();
    } else {
      body = StatusView(
        icon: Icons.error_outline_rounded,
        title: '加载失败',
        message: _startupError ?? '初始化失败，请重试',
        action: FilledButton.icon(
          onPressed: () => unawaited(_initApp()),
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('重试'),
        ),
      );
    }
    return Scaffold(backgroundColor: colorScheme.surface, body: body);
  }

  Widget _buildPermissionView() {
    final isManage =
        _permissionRequirement != StoragePermissionRequirement.legacyStorage;
    final title = isManage
        ? '需要「所有文件访问」权限才能访问视频文件'
        : '需要存储权限才能访问视频文件';
    final message = isManage
        ? 'Android 11 及以上必须开启「允许管理所有文件」权限，\n'
            '否则无法完整访问视频目录。授权后返回应用会自动继续加载。'
        : '请授予存储权限以访问视频文件。';
    return StatusView(
      icon: Icons.folder_off_rounded,
      title: title,
      message: _startupError == null ? message : '$message\n\n$_startupError',
      action: FilledButton.icon(
        onPressed: _permissionRequestInFlight
            ? null
            : () => unawaited(_onGrantPermission()),
        icon: const Icon(Icons.security_rounded),
        label: Text(isManage ? '前往授权' : '授予权限'),
      ),
    );
  }

  Future<void> _refresh() async {
    try {
      await context.read<VideoListProvider>().loadVideos();
    } catch (e) {
      debugPrint('[SnPlayer] VideoListScreen 刷新失败: $e');
      if (mounted) {
        AppSnackBar.show(context, '刷新失败，请重试', isError: true);
      }
    }
    if (!mounted) {
      return;
    }
    _resetVisibleRangeTracking();
    _loadThumbnailsForVisibleRange();
  }

  PreferredSizeWidget _buildAppBar() {
    return VideoListAppBar(
      onRefresh: _refresh,
      onImport: () => unawaited(_startImport()),
      onCleanupCache: () => ListActionsHandler.cleanupCache(
        context,
        onVisibleRangeReset: _resetVisibleRangeTracking,
      ),
      onStorageStats: () => ListActionsHandler.showStorageStats(context),
      onCloud: () => ListActionsHandler.openCloud(context),
    );
  }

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

  void _reloadVisibleThumbnails() {
    _resetVisibleRangeTracking();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _phase == _StartupPhase.ready) {
        _loadThumbnailsForVisibleRange();
      }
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
            _reloadVisibleThumbnails();
          },
          onManage: () =>
              ListActionsHandler.showFolderManagement(context, folderProvider),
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
