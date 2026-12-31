// lib/screens/video_player_screen.dart — 视频播放页面（深色 GitHub 风格，对齐 fnEncryptedPlayer）

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import '../models/video_metadata.dart';
import '../services/file_intent_gateway.dart';
import '../services/playback_preference_store.dart';
import '../services/playback_session_context.dart';
import '../theme/app_colors.dart';
import '../utils/percent.dart';
import '../utils/playback_cache_naming.dart';
import '../widgets/app_snack_bar.dart';
import '../widgets/player/player_buffering_indicator.dart';
import '../widgets/player/player_controls.dart';
import '../widgets/player/player_error_view.dart';
import '../widgets/player/player_gesture.dart';
import '../widgets/player/player_loading_view.dart';
import '../widgets/player/player_lock_overlay.dart';
import '../widgets/player/player_top_bar.dart';
import '../widgets/video_dialogs.dart';
import 'player_error_guard.dart';
import 'player_page_actions.dart';
import 'player_session.dart';

/// 视频播放页面：三段式播放（磁盘缓存 → 流式解密代理 → 全量解密回退）。
///
/// 视觉与核心交互对齐 fnEncryptedPlayer：深色底 + 顶栏 + 常驻控制栏、
/// 长按 1s 3x 快进、横滑 seek；保留解密进度、密码解锁与 PiP。
class VideoPlayerScreen extends StatefulWidget {
  /// 视频唯一标识（续播位置按此键持久化）
  final String videoId;
  final String encPath;
  final PlaybackCacheKey cacheKey;
  final String title;

  /// 初始化完成后上报时长/分辨率（播放时是唯一能保证拿到真实元信息的时机）
  final ValueChanged<VideoMetadata>? onMetadata;

  /// 可选播放上下文（远端流式播放传入）；为空时按 [encPath] 使用本地上下文
  final PlaybackSessionContext? sessionContext;

  const VideoPlayerScreen({
    super.key,
    required this.videoId,
    required this.encPath,
    required this.cacheKey,
    required this.title,
    this.onMetadata,
    this.sessionContext,
  });

  @override
  State<VideoPlayerScreen> createState() => _VideoPlayerScreenState();
}

class _VideoPlayerScreenState extends State<VideoPlayerScreen>
    with WidgetsBindingObserver {
  static const SystemUiOverlayStyle _overlayStyle = SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    statusBarBrightness: Brightness.dark,
    systemNavigationBarColor: AppColors.playerBackground,
    systemNavigationBarIconBrightness: Brightness.light,
  );

  /// 播放会话（源解析/降级/续播/位置保存由会话承载）
  late final PlayerPlaybackSession _session;

  bool _isLoading = true;
  String? _error;
  bool _isFullscreen = false;
  bool _isDefaultKey = true;
  bool _inPip = false;
  bool _locked = false;

  /// 播放中途错误监听守卫
  late final PlaybackErrorGuard _errorGuard;

  /// 全量解密回退的进度（0.0~1.0），null = 未进入全量解密阶段
  double? _decryptProgress;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _errorGuard = PlaybackErrorGuard(onError: _onPlaybackError);
    _session = PlayerPlaybackSession(
      videoId: widget.videoId,
      encPath: widget.encPath,
      cacheKey: widget.cacheKey,
      context: widget.sessionContext,
      onDecryptProgress: _onDecryptProgress,
      onMetadata: (metadata) => widget.onMetadata?.call(metadata),
    );
    FileIntentGateway.setPipModeListener(_onPipModeChanged);
    _initPlayer();
  }

  Future<void> _initPlayer() async {
    try {
      final result = await _session.open();
      if (!mounted || _session.isDisposed) {
        return;
      }
      setState(() {
        _isLoading = false;
        _isDefaultKey = _session.isDefaultKey;
      });
      _errorGuard.attach(result.controller);
      unawaited(_applySavedSpeed(result.controller));
      final resumedFrom = result.resumedFrom;
      if (resumedFrom != null) {
        showResumeSnackBar(context, resumedFrom, () {
          unawaited(_session.restartFromBeginning());
        });
      }
    } on PlayerSessionCancelledException {
      // 页面在打开完成前退出：会话已销毁并释放资源，无需展示错误
      return;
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

  /// 播放中途出错（如流式代理断开）：展示错误页并可重试
  void _onPlaybackError(String message) {
    if (!mounted || _error != null || _isLoading) {
      return;
    }
    setState(() {
      _error = '播放失败: $message';
    });
  }

  /// 应用上次保存的倍速（读取失败回退 1.0x，不阻断播放）
  Future<void> _applySavedSpeed(VideoPlayerController controller) async {
    final speedBeforeLoad = controller.value.playbackSpeed;
    final speed = await PlaybackPreferenceStore.loadSpeed();
    if (!mounted || !identical(_session.controller, controller)) {
      return;
    }
    // 读取期间用户已手动调整倍速：以用户选择为准，不回写旧偏好
    if ((controller.value.playbackSpeed - speedBeforeLoad).abs() > 0.001) {
      return;
    }
    if ((speedBeforeLoad - speed).abs() < 0.001) {
      return;
    }
    try {
      await controller.setPlaybackSpeed(speed);
    } catch (e) {
      debugPrint('[SnPlayer] VideoPlayerScreen._applySavedSpeed: $e');
    }
  }

  /// 更换密码：校验并更新本次运行解锁缓存后重建播放源
  Future<void> _changePassword() async {
    final unlocked = await VideoDialogs.showPasswordDialog(
      context,
      onSubmit: (password) => _session.context.unlock(password),
    );
    if (!unlocked || !mounted) {
      return;
    }
    await _reloadPlayback();
  }

  /// 重建播放源（更换密码与错误重试共用）
  Future<void> _reloadPlayback() async {
    _errorGuard.detach();
    setState(() {
      _isLoading = true;
      _error = null;
      _decryptProgress = null;
    });
    try {
      await _session.reload();
      if (!mounted || _session.isDisposed) {
        return;
      }
      setState(() {
        _isLoading = false;
        _isDefaultKey = _session.isDefaultKey;
      });
      final controller = _session.controller;
      if (controller != null) {
        _errorGuard.attach(controller);
        unawaited(_applySavedSpeed(controller));
      }
    } on PlayerSessionCancelledException {
      return;
    } catch (e) {
      debugPrint('[SnPlayer] VideoPlayerScreen._reloadPlayback: $e');
      if (mounted) {
        setState(() {
          _isLoading = false;
          _error = '播放失败: $e';
        });
      }
    }
  }

  /// 错误页重试：按同一三段式流程重新初始化
  Future<void> _retryPlayback() {
    if (_isLoading) {
      return Future<void>.value();
    }
    return _reloadPlayback();
  }

  /// 解密进度回调（整数百分比变化才 setState，避免高频重建）
  void _onDecryptProgress(double value) {
    if (!PercentFormat.changedAtIntegerPercent(_decryptProgress, value)) {
      return;
    }
    if (mounted) {
      setState(() {
        _decryptProgress = value;
      });
    }
  }

  void _onPipModeChanged(bool inPip) {
    if (!mounted || _inPip == inPip) {
      return;
    }
    setState(() => _inPip = inPip);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (PlayerLifecyclePolicy.shouldPauseForLifecycle(state, inPip: _inPip)) {
      unawaited(_pauseForBackground());
    }
  }

  /// 退后台/被锁屏覆盖时暂停播放（回来的前台不自动续播）。
  ///
  /// 进入画中画时系统也会先发 `paused`、随后才回调 `pipModeChanged`，
  /// 因此延后一拍再按最新 `_inPip` 判断，避免误暂停画中画。
  Future<void> _pauseForBackground() async {
    await Future<void>.delayed(Duration.zero);
    if (!mounted || _inPip) {
      return;
    }
    final coordinator = _session.seekCoordinator;
    if (coordinator == null) {
      return;
    }
    try {
      await coordinator.pause();
    } catch (e) {
      debugPrint('[SnPlayer] VideoPlayerScreen._pauseForBackground: $e');
    }
  }

  Future<void> _enterPip() async {
    final value = _session.controller?.value;
    final width =
        value != null && value.size.width > 0 ? value.size.width.round() : 16;
    final height =
        value != null && value.size.height > 0 ? value.size.height.round() : 9;
    try {
      await FileIntentGateway.enterPip(width: width, height: height);
    } catch (e) {
      debugPrint('[SnPlayer] VideoPlayerScreen._enterPip: $e');
      if (mounted) {
        AppSnackBar.showError(context, '进入画中画失败');
      }
    }
  }

  /// 切换全屏：隐藏系统栏 + 横屏；退出时恢复系统栏 + 竖屏
  Future<void> _setFullscreen(bool entering) async {
    if (_isFullscreen == entering) {
      return;
    }
    setState(() => _isFullscreen = entering);
    try {
      if (entering) {
        await PlayerSystemUi.enterFullscreen();
      } else {
        await PlayerSystemUi.exitFullscreen();
      }
    } catch (e) {
      debugPrint('[SnPlayer] VideoPlayerScreen._setFullscreen: $e');
      if (mounted) {
        setState(() => _isFullscreen = !entering);
        AppSnackBar.showError(context, '切换全屏失败');
      }
    }
  }

  Future<void> _toggleFullscreen() => _setFullscreen(!_isFullscreen);

  void _setLocked(bool locked) {
    if (_locked == locked) {
      return;
    }
    setState(() => _locked = locked);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    FileIntentGateway.setPipModeListener(null);
    _errorGuard.detach();
    // 退出页面时务必恢复系统栏与方向，否则会残留全屏态影响列表页
    unawaited(PlayerSystemUi.restore());
    // 会话销毁：持久化目标位置、await 控制器 dispose、finally 停代理/释放租约
    unawaited(_session.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_inPip) {
      return Scaffold(
        backgroundColor: AppColors.playerStage,
        body: _buildPipContent(),
      );
    }

    final controller = _session.controller;
    final seekCoordinator = _session.seekCoordinator;
    final showControls = !_isLoading &&
        _error == null &&
        !_locked &&
        controller != null &&
        controller.value.isInitialized &&
        seekCoordinator != null;
    final canChangePassword = !_isDefaultKey && !_isLoading && _error == null;

    return PopScope(
      canPop: !_isFullscreen && !_locked,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          return;
        }
        if (_locked) {
          _setLocked(false);
          return;
        }
        if (_isFullscreen) {
          unawaited(_setFullscreen(false));
        }
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: _overlayStyle,
        child: Scaffold(
          backgroundColor: AppColors.playerBackground,
          body: SafeArea(
            top: !_isFullscreen,
            bottom: false,
            child: Column(
              children: [
                if (!_isFullscreen && !_locked)
                  PlayerTopBar(
                    title: widget.title,
                    onBack: () => Navigator.of(context).pop(),
                    onChangePassword:
                        canChangePassword ? _changePassword : null,
                  ),
                Expanded(
                  child: ColoredBox(
                    color: AppColors.playerStage,
                    child: _buildStage(),
                  ),
                ),
                if (showControls)
                  PlayerControls(
                    key: ValueKey(controller),
                    controller: controller,
                    seekCoordinator: seekCoordinator,
                    isFullscreen: _isFullscreen,
                    onToggleFullscreen: _toggleFullscreen,
                    onEnterPip: _enterPip,
                    onToggleLock: () => _setLocked(true),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStage() {
    if (_isLoading) {
      return PlayerLoadingView(progress: _decryptProgress);
    }
    final error = _error;
    if (error != null) {
      return PlayerErrorView(
        message: error,
        onBack: () => Navigator.of(context).pop(),
        onRetry: () => unawaited(_retryPlayback()),
      );
    }
    final controller = _session.controller;
    final seekCoordinator = _session.seekCoordinator;
    if (controller == null ||
        !controller.value.isInitialized ||
        seekCoordinator == null) {
      return const SizedBox.shrink();
    }
    final content = Stack(
      fit: StackFit.expand,
      children: [
        Center(
          child: AspectRatio(
            aspectRatio: _aspectRatioOf(controller),
            child: VideoPlayer(controller),
          ),
        ),
        PlayerBufferingIndicator(controller: controller),
      ],
    );
    if (_locked) {
      return Stack(
        fit: StackFit.expand,
        children: [
          content,
          PlayerLockOverlay(onUnlock: () => _setLocked(false)),
        ],
      );
    }
    return PlayerGesture(
      key: ValueKey(controller),
      controller: controller,
      seekCoordinator: seekCoordinator,
      child: content,
    );
  }

  Widget _buildPipContent() {
    final controller = _session.controller;
    if (controller == null || !controller.value.isInitialized) {
      return const SizedBox.shrink();
    }
    return Center(
      child: AspectRatio(
        aspectRatio: _aspectRatioOf(controller),
        child: VideoPlayer(controller),
      ),
    );
  }

  double _aspectRatioOf(VideoPlayerController controller) {
    final ratio = controller.value.aspectRatio;
    return ratio > 0 ? ratio : 16 / 9;
  }
}
