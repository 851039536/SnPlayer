// lib/widgets/player/player_playback_helpers.dart — 播放器 seek 公共辅助（目标夹取从统一协调器导出 + 旧版 seek 后延迟恢复播放兜底保留兼容）

import 'dart:async';

import 'package:video_player/video_player.dart';

export '../../services/playback_seek_coordinator.dart'
    show clampSeekPosition;

/// seek 后延迟恢复播放的旧版兜底调度器（保留兼容）
///
/// 新代码统一使用 `PlaybackSeekCoordinator`（所有 seek 入口、显式暂停取消、
/// 逻辑目标持久化）；本类仅作为未接入协调器的独立调用方兼容保留。
/// 每次 [schedule] 取消上一次回调；[isActive] 由持有方提供（如 `() => mounted`）。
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

  /// 安排一次 seek 后恢复播放兜底（调用方应仅在原先播放中时调用）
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
