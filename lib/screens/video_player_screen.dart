// lib/screens/video_player_screen.dart — 视频播放页面（三段式降级播放 + 全量解密百分比进度）

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import '../models/playback_source.dart';
import '../services/playback_source_resolver.dart';
import '../theme/app_font_size.dart';
import '../theme/app_sizes.dart';
import '../theme/app_spacing.dart';
import '../widgets/player/player_gesture.dart';
import '../widgets/player/player_controls.dart';

/// 视频播放页面
///
/// 播放策略（三段式，逐级降级）：
/// 1. 磁盘缓存命中 → 直接播放缓存文件（零解密等待）
/// 2. 流式解密代理 → 按需 Range 解密，秒级起播（首次播放）
/// 3. 全量解密回退 → 代理异常时使用 PlaybackCacheWriter 路径
///
/// 支持手势控制（双击跳过、滑动 seek）、控制按钮、倍速等功能。
class VideoPlayerScreen extends StatefulWidget {
  final String encPath;
  final String title;

  const VideoPlayerScreen({
    super.key,
    required this.encPath,
    required this.title,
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

  /// 全量解密回退的进度（0.0~1.0），null = 未进入全量解密阶段
  double? _decryptProgress;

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
      await controller.play();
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
    if (source.kind == PlaybackSourceKind.proxy) {
      return VideoPlayerController.networkUrl(Uri.parse(source.url!));
    }
    return VideoPlayerController.file(File(source.filePath!));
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
    if (_controller == null) { return; }
    if (_controller!.value.isPlaying) {
      _controller!.pause();
    } else {
      _controller!.play();
    }
    setState(() {});
  }

  @override
  void dispose() {
    // 退出页面时务必恢复系统栏与方向，否则会残留全屏态影响列表页
    unawaited(_restoreSystemUi());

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
        style: const TextStyle(
          color: Colors.white,
          fontSize: AppFontSize.base,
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
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (progress == null)
          const CircularProgressIndicator(color: Colors.white70)
        else
          SizedBox(
            width: 220,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 6,
                color: Colors.white70,
                backgroundColor: Colors.white24,
              ),
            ),
          ),
        const SizedBox(height: AppSpacing.spacing5),
        Text(
          progress == null
              ? '准备播放...'
              : '正在解密 ${(progress * 100).floor()}%',
          style: const TextStyle(
              color: Colors.white70, fontSize: AppFontSize.sm),
        ),
      ],
    );
  }

  /// 错误视图
  Widget _buildErrorView(String message) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        const Icon(Icons.error_outline,
            size: AppSizes.emptyStateIcon, color: Colors.white70),
        const SizedBox(height: AppSpacing.spacing5),
        Text(
          message,
          style: const TextStyle(
              color: Colors.white70, fontSize: AppFontSize.sm),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: AppSpacing.spacing7),
        ElevatedButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('返回'),
        ),
      ],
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

          // 底部控制栏
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: PlayerControls(
              controller: _controller!,
              onToggleFullscreen: _toggleFullscreen,
            ),
          ),
        ],
      ),
    );
  }
}
