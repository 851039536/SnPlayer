// lib/screens/video_player_screen.dart — 视频播放页面（三段式降级播放 + 全量解密百分比进度）

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import '../models/playback_source.dart';
import '../models/video_metadata.dart';
import '../services/playback_position_store.dart';
import '../services/playback_source_resolver.dart';
import '../theme/app_duration.dart';
import '../utils/file_utils.dart';
import '../widgets/player/player_gesture.dart';
import '../widgets/player/player_controls.dart';
import '../widgets/status_view.dart';

/// 视频播放页面
///
/// 播放策略（三段式，逐级降级）：
/// 1. 磁盘缓存命中 → 直接播放缓存文件（零解密等待）
/// 2. 流式解密代理 → 按需 Range 解密，秒级起播（首次播放）
/// 3. 全量解密回退 → 代理异常时使用 PlaybackCacheWriter 路径
///
/// 支持手势控制（双击跳过、滑动 seek）、控制按钮、倍速、断点续播等功能。
class VideoPlayerScreen extends StatefulWidget {
  /// 视频唯一标识（续播位置按此键持久化）
  final String videoId;
  final String encPath;
  final String title;

  /// 初始化完成后上报时长/分辨率（播放时是唯一能保证拿到真实元信息的时机）
  final ValueChanged<VideoMetadata>? onMetadata;

  const VideoPlayerScreen({
    super.key,
    required this.videoId,
    required this.encPath,
    required this.title,
    this.onMetadata,
  });

  @override
  State<VideoPlayerScreen> createState() => _VideoPlayerScreenState();
}

class _VideoPlayerScreenState extends State<VideoPlayerScreen> {
  VideoPlayerController? _controller;
  bool _isLoading = true;
  String? _error;

  /// 当前播放源（代理播放时持有需停止的代理实例）
  PlaybackSource? _source;

  /// 三段式播放源解析器
  final PlaybackSourceResolver _resolver = PlaybackSourceResolver();

  bool _isFullscreen = false;

  /// 控制栏是否可见（播放中自动隐藏，单击视频区唤出）
  bool _controlsVisible = true;
  Timer? _hideControlsTimer;

  /// 控制栏自动隐藏延迟
  static const Duration _controlsAutoHideDelay = Duration(seconds: 3);

  /// 全量解密回退的进度（0.0~1.0），null = 未进入全量解密阶段
  double? _decryptProgress;

  /// 播放位置定时保存（断点续播用）
  Timer? _positionSaveTimer;
  static const Duration _positionSaveInterval = Duration(seconds: 5);

  @override
  void initState() {
    super.initState();
    _initPlayer();
  }

  Future<void> _initPlayer() async {
    try {
      await _openSource(skipCache: false, skipProxy: false);
    } catch (e) {
      debugPrint('[SnPlayer] VideoPlayerScreen._initPlayer: $e');
      if (mounted) {
        setState(() {
          _isLoading = false;
          _error = '播放失败: $e';
        });
      }
    }
  }

  /// 解析并打开播放源
  ///
  /// 打开失败时按"跳过缓存 → 跳过代理"逐级降级；全量解密失败则向上抛出。
  Future<void> _openSource({
    required bool skipCache,
    required bool skipProxy,
  }) async {
    final source = await _resolver.resolve(
      widget.encPath,
      skipCache: skipCache,
      skipProxy: skipProxy,
      onProgress: _onDecryptProgress,
    );
    _source = source;

    debugPrint('[SnPlayer] VideoPlayerScreen: 播放源 ${source.kind.name}');
    final controller = _createController(source);
    _controller = controller;

    try {
      await controller.initialize();
      _publishMetadata(controller);
      await _applyResumePosition(controller);
      await controller.play();
      _startPositionAutoSave();
      _setLoading(false);
    } catch (e) {
      // initialize/play 失败时必须 dispose controller，避免 ExoPlayer 原生资源泄露
      controller.dispose();
      _controller = null;
      await _resolver.discard(source);
      _source = null;

      if (source.kind == PlaybackSourceKind.cache && !skipCache) {
        // 缓存文件损坏（如磁盘异常/半成品残留），删除并降级到流式代理
        debugPrint('[SnPlayer] VideoPlayerScreen: 缓存播放失败，跳过缓存重试: $e');
        await _openSource(skipCache: true, skipProxy: skipProxy);
        return;
      }
      if (source.kind == PlaybackSourceKind.proxy && !skipProxy) {
        debugPrint('[SnPlayer] VideoPlayerScreen: 代理播放失败，降级全量解密: $e');
        await _openSource(skipCache: skipCache, skipProxy: true);
        return;
      }
      rethrow;
    }
  }

  /// 按播放源类型创建控制器：代理走 HTTP，其余读本地文件
  VideoPlayerController _createController(PlaybackSource source) {
    final controller = source.kind == PlaybackSourceKind.proxy
        ? VideoPlayerController.networkUrl(Uri.parse(source.url!))
        : VideoPlayerController.file(File(source.filePath!));
    controller.addListener(_syncControlsPlaybackState);
    return controller;
  }

  /// 播放状态变化时同步控制栏：暂停常显，播放中 3 秒后自动隐藏
  void _syncControlsPlaybackState() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) { return; }

    if (!controller.value.isPlaying) {
      _hideControlsTimer?.cancel();
      _hideControlsTimer = null;
      if (!_controlsVisible && mounted) {
        setState(() => _controlsVisible = true);
      }
      return;
    }
    // 监听器随播放进度高频触发，仅在没有在途隐藏计时时补一次
    if (_controlsVisible && !(_hideControlsTimer?.isActive ?? false)) {
      _scheduleControlsHide();
    }
  }

  /// 立即显示控制栏；播放中则重新开始自动隐藏倒计时
  void _showControlsTemporarily() {
    setState(() => _controlsVisible = true);
    if (_controller?.value.isPlaying ?? false) {
      _scheduleControlsHide();
    }
  }

  void _scheduleControlsHide() {
    _hideControlsTimer?.cancel();
    _hideControlsTimer = Timer(_controlsAutoHideDelay, () {
      if (!mounted) { return; }
      if ((_controller?.value.isPlaying ?? false) && _controlsVisible) {
        setState(() => _controlsVisible = false);
      }
    });
  }

  /// 解密进度回调（整数百分比变化才 setState，避免高频重建）
  void _onDecryptProgress(double value) {
    final oldPercent =
        _decryptProgress == null ? -1 : (_decryptProgress! * 100).floor();
    if ((value * 100).floor() == oldPercent) { return; }
    if (mounted) {
      setState(() {
        _decryptProgress = value;
      });
    }
  }

  void _setLoading(bool loading) {
    if (mounted) {
      setState(() {
        _isLoading = loading;
      });
    }
  }

  // --- 断点续播 ---

  /// 上报初始化后的时长/分辨率（回调丢失或时长无效时跳过）
  void _publishMetadata(VideoPlayerController controller) {
    final callback = widget.onMetadata;
    if (callback == null) {
      return;
    }
    final duration = controller.value.duration;
    if (duration <= Duration.zero) {
      return;
    }
    final size = controller.value.size;
    callback(VideoMetadata(
      duration: duration,
      width: size.width.round(),
      height: size.height.round(),
    ));
  }

  /// 跳转到上次播放位置（无记录或读取失败时静默跳过）
  Future<void> _applyResumePosition(VideoPlayerController controller) async {
    final Duration? saved;
    try {
      saved = await PlaybackPositionStore.load(widget.videoId);
    } catch (e) {
      debugPrint('[SnPlayer] VideoPlayerScreen: 读取续播位置失败: $e');
      return;
    }
    if (saved == null || !mounted) {
      return;
    }

    try {
      await controller.seekTo(saved);
    } catch (e) {
      debugPrint('[SnPlayer] VideoPlayerScreen: 续播跳转失败: $e');
      return;
    }
    if (!mounted) {
      return;
    }

    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text('已从 ${FileUtils.formatDuration(saved)} 继续播放'),
        duration: const Duration(seconds: 4),
        action: SnackBarAction(
          label: '从头开始',
          onPressed: () {
            unawaited(controller.seekTo(Duration.zero));
            unawaited(PlaybackPositionStore.remove(widget.videoId));
          },
        ),
      ),
    );
  }

  void _startPositionAutoSave() {
    _positionSaveTimer ??= Timer.periodic(
      _positionSaveInterval,
      (_) => _persistPosition(),
    );
  }

  /// 保存当前播放位置（定时与退出时调用；规则过滤在 Store 内部完成）
  void _persistPosition() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return;
    }
    unawaited(PlaybackPositionStore.save(
      widget.videoId,
      controller.value.position,
      controller.value.duration,
    ));
  }

  // --- 全屏 ---

  /// 切换全屏：隐藏系统栏 + 横屏；退出时恢复系统栏 + 竖屏
  Future<void> _toggleFullscreen() async {
    final entering = !_isFullscreen;
    setState(() => _isFullscreen = entering);
    _showControlsTemporarily();

    if (entering) {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      await SystemChrome.setEnabledSystemUIMode(
        SystemUiMode.edgeToEdge,
        overlays: SystemUiOverlay.values,
      );
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
      ]);
    }
  }

  /// 恢复系统 UI 与方向（dispose 时必须调用，否则退出页面后仍停留在全屏态）
  Future<void> _restoreSystemUi() async {
    await SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.edgeToEdge,
      overlays: SystemUiOverlay.values,
    );
    await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
  }

  // --- 手势回调 ---

  void _onGestureTap() {
    final controller = _controller;
    if (controller == null) { return; }

    // 控制栏隐藏时，单击先唤出控制栏，不改变播放状态
    if (!_controlsVisible) {
      _showControlsTemporarily();
      return;
    }

    if (controller.value.isPlaying) {
      controller.pause();
    } else {
      controller.play();
    }
    setState(() {});
  }

  @override
  void dispose() {
    // 退出页面时务必恢复系统栏与方向，否则会残留全屏态影响列表页
    unawaited(_restoreSystemUi());

    _hideControlsTimer?.cancel();
    // 退出前保存最后位置（须在 controller.dispose 之前读取 value）
    _positionSaveTimer?.cancel();
    _persistPosition();
    _controller?.removeListener(_syncControlsPlaybackState);
    _controller?.dispose();

    // 停止流式解密代理（如果在用）
    // stop() 内部首行即设置 _stopped=true 阻止新请求，
    // 后续异步清理（server close、文件 flush）可以 fire-and-forget
    final source = _source;
    if (source != null) {
      unawaited(_resolver.release(source));
      _source = null;
    }

    // 磁盘缓存文件（缓存命中/全量解密产物）均保留供二次播放，
    // 由 PlaybackCacheManager 的过期/LRU 清理管理生命周期；
    // 代理播放纯内存解密不落盘，无需清理

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      // 全屏时隐藏 AppBar，把整屏交给视频
      appBar: _isFullscreen ? null : _buildAppBar(),
      body: SafeArea(
        // 非全屏时 AppBar 已占据顶部，无需再让出安全区
        top: _isFullscreen,
        child: Center(
          child: _buildContent(),
        ),
      ),
    );
  }

  PreferredSizeWidget? _buildAppBar() {
    return AppBar(
      backgroundColor: Colors.black,
      foregroundColor: Colors.white,
      elevation: 0,
      title: Text(
        widget.title,
        style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: Colors.white,
            ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }

  Widget _buildContent() {
    if (_isLoading) {
      return _buildLoadingView();
    }
    if (_error != null) {
      return _buildErrorView(_error!);
    }
    if (_controller != null && _controller!.value.isInitialized) {
      return _buildPlayer();
    }
    return const SizedBox.shrink();
  }

  /// 加载视图：无法预估进度时转圈，全量解密阶段显示百分比
  Widget _buildLoadingView() {
    final progress = _decryptProgress;
    return StatusView(
      loading: true,
      progress: progress,
      foregroundColor: Colors.white70,
      title: progress == null
          ? '准备播放...'
          : '正在解密 ${(progress * 100).floor()}%',
    );
  }

  /// 错误视图
  Widget _buildErrorView(String message) {
    return StatusView(
      icon: Icons.error_outline,
      foregroundColor: Colors.white70,
      title: message,
      action: FilledButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('返回'),
      ),
    );
  }

  Widget _buildPlayer() {
    return PlayerGesture(
      controller: _controller!,
      onTap: _onGestureTap,
      controlsVisible: true,
      child: Stack(
        fit: StackFit.expand,
        alignment: Alignment.center,
        children: [
          // 视频画面
          Center(
            child: AspectRatio(
              aspectRatio: _controller!.value.aspectRatio,
              child: VideoPlayer(_controller!),
            ),
          ),

          // 底部控制栏（播放中自动隐藏，隐藏时不拦截手势）
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: IgnorePointer(
              ignoring: !_controlsVisible,
              child: AnimatedOpacity(
                opacity: _controlsVisible ? 1.0 : 0.0,
                duration: AppDuration.standard,
                child: PlayerControls(
                  controller: _controller!,
                  onToggleFullscreen: _toggleFullscreen,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
