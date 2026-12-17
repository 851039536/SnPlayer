// lib/screens/player_session.dart — 播放会话（三段式播放源解析与降级、控制器生命周期、元信息上报、断点续播）

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:video_player/video_player.dart';

import '../models/playback_source.dart';
import '../models/video_metadata.dart';
import '../services/playback_position_store.dart';
import '../services/playback_source_resolver.dart';

/// 打开会话结果：可播放的控制器 + 恢复的续播位置（null 表示无需续播提示）
typedef PlayerOpenResult = ({
  VideoPlayerController controller,
  Duration? resumedFrom,
});

/// 播放会话
///
/// 承载页面背后的播放生命周期：
/// - 通过 [PlaybackSourceResolver] 解析播放源，失败时按「跳过缓存 → 跳过代理」逐级降级
/// - 创建控制器、初始化、上报元信息、应用/保存续播位置、释放控制器与代理资源
///
/// 页面只负责视图状态（loading/error、全屏、控制栏显隐）与续播 SnackBar 展示。
class PlayerPlaybackSession {
  final String videoId;
  final String encPath;

  /// 全量解密回退进度（0.0~1.0）
  final void Function(double progress)? onDecryptProgress;

  /// 初始化后上报时长/分辨率
  final void Function(VideoMetadata metadata)? onMetadata;

  /// 每个新建控制器到达时回调（页面用于监听播放状态同步控制栏）
  final VoidCallback? onControllerChanged;

  PlayerPlaybackSession({
    required this.videoId,
    required this.encPath,
    this.onDecryptProgress,
    this.onMetadata,
    this.onControllerChanged,
  });

  /// 三段式播放源解析器
  final PlaybackSourceResolver _resolver = PlaybackSourceResolver();

  VideoPlayerController? _controller;

  /// 当前播放源（代理播放时持有需停止的代理实例）
  PlaybackSource? _source;

  /// 播放位置定时保存（断点续播用）
  Timer? _positionSaveTimer;
  static const Duration _positionSaveInterval = Duration(seconds: 5);

  /// 当前控制器（初始化完成前可能未就绪）
  VideoPlayerController? get controller => _controller;

  /// 解析并打开播放源，成功后自动开始播放与位置自动保存
  Future<PlayerOpenResult> open() async {
    final result = await _openSource(skipCache: false, skipProxy: false);
    _startPositionAutoSave();
    return result;
  }

  /// 从当前位置开头重新播放并清除续播记录（续播提示「从头开始」）
  void restartFromBeginning() {
    final controller = _controller;
    if (controller != null) {
      unawaited(controller.seekTo(Duration.zero));
    }
    unawaited(PlaybackPositionStore.remove(videoId));
  }

  /// 打开指定播放源；失败时逐级降级，最终失败向上抛出
  Future<PlayerOpenResult> _openSource({
    required bool skipCache,
    required bool skipProxy,
  }) async {
    final source = await _resolver.resolve(
      encPath,
      skipCache: skipCache,
      skipProxy: skipProxy,
      onProgress: onDecryptProgress,
    );
    _source = source;

    debugPrint('[SnPlayer] PlayerPlaybackSession: 播放源 ${source.kind.name}');
    final controller = _createController(source);
    _controller = controller;

    try {
      await controller.initialize();
      _publishMetadata(controller);
      final resumedFrom = await _applyResumePosition(controller);
      await controller.play();
      return (controller: controller, resumedFrom: resumedFrom);
    } catch (e) {
      // initialize/play 失败时必须 dispose controller，避免 ExoPlayer 原生资源泄露
      controller.dispose();
      _controller = null;
      await _resolver.discard(source);
      _source = null;

      if (source.kind == PlaybackSourceKind.cache && !skipCache) {
        // 缓存文件损坏（如磁盘异常/半成品残留），删除并降级到流式代理
        debugPrint('[SnPlayer] PlayerPlaybackSession: 缓存播放失败，跳过缓存重试: $e');
        return _openSource(skipCache: true, skipProxy: skipProxy);
      }
      if (source.kind == PlaybackSourceKind.proxy && !skipProxy) {
        debugPrint('[SnPlayer] PlayerPlaybackSession: 代理播放失败，降级全量解密: $e');
        return _openSource(skipCache: skipCache, skipProxy: true);
      }
      rethrow;
    }
  }

  /// 按播放源类型创建控制器：代理走 HTTP，其余读本地文件
  VideoPlayerController _createController(PlaybackSource source) {
    final controller = source.kind == PlaybackSourceKind.proxy
        ? VideoPlayerController.networkUrl(Uri.parse(source.url!))
        : VideoPlayerController.file(File(source.filePath!));
    final listener = onControllerChanged;
    if (listener != null) {
      controller.addListener(listener);
    }
    return controller;
  }

  /// 上报初始化后的时长/分辨率（回调丢失或时长无效时跳过）
  void _publishMetadata(VideoPlayerController controller) {
    final callback = onMetadata;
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

  /// 跳转到上次播放位置（无记录或读取/跳转失败时静默跳过），返回恢复的位置
  Future<Duration?> _applyResumePosition(VideoPlayerController controller) async {
    final Duration? saved;
    try {
      saved = await PlaybackPositionStore.load(videoId);
    } catch (e) {
      debugPrint('[SnPlayer] PlayerPlaybackSession: 读取续播位置失败: $e');
      return null;
    }
    if (saved == null) {
      return null;
    }

    try {
      await controller.seekTo(saved);
    } catch (e) {
      debugPrint('[SnPlayer] PlayerPlaybackSession: 续播跳转失败: $e');
      return null;
    }
    return saved;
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
      videoId,
      controller.value.position,
      controller.value.duration,
    ));
  }

  /// 释放会话资源：停表、保存位置、销毁控制器、停止代理
  ///
  /// 退出前保存最后位置须在 controller.dispose 之前读取 value。
  /// 磁盘缓存文件（缓存命中/全量解密产物）保留供二次播放，由缓存清理管理生命周期。
  void dispose() {
    _positionSaveTimer?.cancel();
    _positionSaveTimer = null;
    _persistPosition();

    final controller = _controller;
    if (controller != null) {
      final listener = onControllerChanged;
      if (listener != null) {
        controller.removeListener(listener);
      }
      controller.dispose();
      _controller = null;
    }

    final source = _source;
    if (source != null) {
      unawaited(_resolver.release(source));
      _source = null;
    }
  }
}
