// lib/screens/player_error_guard.dart — 播放控制器错误监听守卫（播放中途出错回调，供播放页展示错误页/重试）

import 'package:flutter/foundation.dart';
import 'package:video_player/video_player.dart';

/// 播放控制器错误监听守卫
///
/// 绑定控制器并监听 `value.hasError`：初始化成功后播放中途出错（如流式代理
/// 断开、缓存损坏）经 [onError] 上报一次，切换控制器或销毁时移除监听。
class PlaybackErrorGuard {
  final void Function(String message) onError;

  VideoPlayerController? _controller;
  bool _reported = false;

  PlaybackErrorGuard({required this.onError});

  /// 绑定新控制器（自动解除上一个监听）
  void attach(VideoPlayerController controller) {
    if (identical(_controller, controller)) {
      return;
    }
    detach();
    _controller = controller;
    _reported = false;
    controller.addListener(_onValueChanged);
  }

  /// 解除当前控制器监听
  void detach() {
    _controller?.removeListener(_onValueChanged);
    _controller = null;
    _reported = false;
  }

  void _onValueChanged() {
    final controller = _controller;
    if (controller == null || _reported) {
      return;
    }
    final value = controller.value;
    if (value.hasError) {
      _reported = true;
      final description = value.errorDescription;
      debugPrint('[SnPlayer] PlaybackErrorGuard: 播放出错: $description');
      onError(description ?? '未知错误');
    }
  }
}
