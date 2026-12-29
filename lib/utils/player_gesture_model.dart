// lib/utils/player_gesture_model.dart — 播放器手势判定纯函数（长按 3x 快进 / 横滑 seek 目标）

import '../config/playback.dart';

/// 是否达到长按快进触发条件（按住未拖动且达到长按延迟）
bool shouldTriggerLongPressFastForward({
  required Duration held,
  required bool dragged,
}) {
  return !dragged && held >= playerLongPressDelay;
}

/// 横滑位移对应的 seek 偏移秒数（按画面宽度比例 × 时长 × 滑过全宽时长占比）
double dragSeekDeltaSeconds({
  required double dragDx,
  required double viewportWidth,
  required double durationSeconds,
}) {
  if (viewportWidth <= 0 || durationSeconds <= 0) {
    return 0;
  }
  return dragDx / viewportWidth * durationSeconds * playerSeekDragFullWidthRatio;
}

/// 横滑目标时间（秒，夹在 [0, duration] 内）
double seekTargetSeconds({
  required double startSeconds,
  required double dragDx,
  required double viewportWidth,
  required double durationSeconds,
}) {
  if (durationSeconds <= 0) {
    return 0;
  }
  final target = startSeconds +
      dragSeekDeltaSeconds(
        dragDx: dragDx,
        viewportWidth: viewportWidth,
        durationSeconds: durationSeconds,
      );
  if (target < 0) {
    return 0;
  }
  if (target > durationSeconds) {
    return durationSeconds;
  }
  return target;
}
