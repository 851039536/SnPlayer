// lib/widgets/player/player_playback_helpers.dart — 播放器 seek 公共辅助（目标夹取与 seek 后延迟恢复播放兜底）

import 'dart:async';

import 'package:video_player/video_player.dart';

/// 将 seek 目标夹取到 `[0, duration]` 内
///
/// 纯函数便于单测；duration 为 0 时任何目标都归零。
Duration clampSeekPosition(Duration target, Duration duration) {
  final maxMs = duration.inMilliseconds;
  if (maxMs <= 0) {
    return Duration.zero;
  }
  return Duration(milliseconds: target.inMilliseconds.clamp(0, maxMs));
}

/// seek 后延迟恢复播放的兜底调度器
///
/// 流式代理下 ExoPlayer seek 后可能进入 buffering 暂停；延迟 [delay] 后
/// 若仍未播放则补一次 `play()`。每次 [schedule] 取消上一次回调，避免频繁
/// 操作时堆积反复调用；[isActive] 由持有方提供（如 `() => mounted`）。
class PlayAfterSeekScheduler {
  /// 默认延迟：ExoPlayer seek 后通常会自动恢复播放，100ms 足以判断
  static const Duration defaultDelay = Duration(milliseconds: 100);

  final VideoPlayerController controller;
  final bool Function() isActive;
  final Duration _delay;
  Timer? _timer;

  PlayAfterSeekScheduler({
    required this.controller,
    required this.isActive,
    Duration delay = defaultDelay,
  }) : _delay = delay;

  /// 安排一次 seek 后恢复播放兜底
  void schedule() {
    _timer?.cancel();
    _timer = Timer(_delay, () {
      if (isActive() && !controller.value.isPlaying) {
        controller.play();
      }
    });
  }

  /// 取消未触发的兜底回调
  void dispose() {
    _timer?.cancel();
  }
}
