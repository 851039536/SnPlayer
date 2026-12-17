// lib/screens/video_player_screen.dart — 视频播放页面（三段式降级播放 + 全量解密百分比进度）

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../models/video_metadata.dart';
import '../theme/app_colors.dart';
import '../theme/app_duration.dart';
import '../widgets/player/player_controls.dart';
import '../widgets/player/player_gesture.dart';
import '../widgets/status_view.dart';
import 'player_page_actions.dart';
import 'player_session.dart';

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
  /// 播放会话（源解析/降级/续播/位置保存由会话承载）
  late final PlayerPlaybackSession _session;

  bool _isLoading = true;
  String? _error;

  bool _isFullscreen = false;

  /// 控制栏是否可见（播放中自动隐藏，单击视频区唤出）
  bool _controlsVisible = true;
  Timer? _hideControlsTimer;

  /// 控制栏自动隐藏延迟
  static const Duration _controlsAutoHideDelay = Duration(seconds: 3);

  /// 全量解密回退的进度（0.0~1.0），null = 未进入全量解密阶段
  double? _decryptProgress;

  @override
  void initState() {
    super.initState();
    _session = PlayerPlaybackSession(
      videoId: widget.videoId,
      encPath: widget.encPath,
      onDecryptProgress: _onDecryptProgress,
      onMetadata: (metadata) => widget.onMetadata?.call(metadata),
      onControllerChanged: _syncControlsPlaybackState,
    );
    _initPlayer();
  }

  Future<void> _initPlayer() async {
    try {
      final result = await _session.open();
      _setLoading(false);
      final resumedFrom = result.resumedFrom;
      if (resumedFrom != null && mounted) {
        showResumeSnackBar(context, resumedFrom, _session.restartFromBeginning);
      }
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

  /// 播放状态变化时同步控制栏：暂停常显，播放中 3 秒后自动隐藏
  void _syncControlsPlaybackState() {
    final controller = _session.controller;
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
    if (_session.controller?.value.isPlaying ?? false) {
      _scheduleControlsHide();
    }
  }

  void _scheduleControlsHide() {
    _hideControlsTimer?.cancel();
    _hideControlsTimer = Timer(_controlsAutoHideDelay, () {
      if (!mounted) { return; }
      if ((_session.controller?.value.isPlaying ?? false) && _controlsVisible) {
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

  // --- 全屏 ---

  /// 切换全屏：隐藏系统栏 + 横屏；退出时恢复系统栏 + 竖屏
  Future<void> _toggleFullscreen() async {
    final entering = !_isFullscreen;
    setState(() => _isFullscreen = entering);
    _showControlsTemporarily();
    if (entering) {
      await PlayerSystemUi.enterFullscreen();
    } else {
      await PlayerSystemUi.exitFullscreen();
    }
  }

  // --- 手势回调 ---

  void _onGestureTap() {
    final controller = _session.controller;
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
    unawaited(PlayerSystemUi.restore());

    _hideControlsTimer?.cancel();
    _session.dispose();

    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.playerBackground,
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
      backgroundColor: AppColors.playerBackground,
      foregroundColor: AppColors.playerOnAccent,
      elevation: 0,
      title: Text(
        widget.title,
        style: Theme.of(context).textTheme.titleMedium?.copyWith(
              color: AppColors.playerOnAccent,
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
    final controller = _session.controller;
    if (controller != null && controller.value.isInitialized) {
      return _buildPlayer(controller);
    }
    return const SizedBox.shrink();
  }

  /// 加载视图：无法预估进度时转圈，全量解密阶段显示百分比
  Widget _buildLoadingView() {
    final progress = _decryptProgress;
    return StatusView(
      loading: true,
      progress: progress,
      foregroundColor: AppColors.playerOnSurface,
      title: progress == null
          ? '准备播放...'
          : '正在解密 ${(progress * 100).floor()}%',
    );
  }

  /// 错误视图
  Widget _buildErrorView(String message) {
    return StatusView(
      icon: Icons.error_outline,
      foregroundColor: AppColors.playerOnSurface,
      title: message,
      action: FilledButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('返回'),
      ),
    );
  }

  Widget _buildPlayer(VideoPlayerController controller) {
    return PlayerGesture(
      controller: controller,
      onTap: _onGestureTap,
      controlsVisible: true,
      child: Stack(
        fit: StackFit.expand,
        alignment: Alignment.center,
        children: [
          // 视频画面
          Center(
            child: AspectRatio(
              aspectRatio: controller.value.aspectRatio,
              child: VideoPlayer(controller),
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
                  controller: controller,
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
