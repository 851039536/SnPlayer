// lib/widgets/player/player_gesture.dart — 播放器手势层（长按 1s 3x 快进 / 横滑 seek 预览，单击与双击不切播放）

import 'dart:async';

import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../config/playback.dart';
import '../../services/playback_seek_coordinator.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_font_size.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_sizes.dart';
import '../../theme/app_spacing.dart';
import '../../utils/file_utils.dart';
import '../../utils/player_gesture_model.dart';

/// 播放器手势层（对齐 fnEncryptedPlayer 核心手势）
///
/// - 长按 1 秒进入 3x 快进（仅播放中生效），松手/取消/转拖动时恢复原倍速
/// - 单指横滑 seek：拖动中仅显示目标时间预览，松手才真正 seek
/// - 松手提交统一走 [seekCoordinator]（原先播放中才自动恢复；暂停中保持暂停）
/// - 单击画面不切播放/暂停，双击不切全屏（显式按钮负责操作）
class PlayerGesture extends StatefulWidget {
  final Widget child;
  final VideoPlayerController controller;
  final PlaybackSeekCoordinator seekCoordinator;

  const PlayerGesture({
    super.key,
    required this.child,
    required this.controller,
    required this.seekCoordinator,
  });

  @override
  State<PlayerGesture> createState() => _PlayerGestureState();
}

class _PlayerGestureState extends State<PlayerGesture> {
  int? _pointerId;
  Offset? _downPosition;
  Timer? _longPressTimer;

  bool _dragging = false;
  bool _ignoringPointer = false;
  bool _fastForwarding = false;
  double _previousSpeed = 1.0;
  double _viewportWidth = 1;

  Duration? _dragStartPosition;
  Duration? _dragTargetPosition;

  @override
  void dispose() {
    _longPressTimer?.cancel();
    super.dispose();
  }

  void _onPointerDown(PointerDownEvent event) {
    if (_pointerId != null) {
      return;
    }
    _pointerId = event.pointer;
    _downPosition = event.localPosition;
    _dragging = false;
    _ignoringPointer = false;
    _longPressTimer?.cancel();
    _longPressTimer = Timer(playerLongPressDelay, _handleLongPressTimer);
  }

  void _handleLongPressTimer() {
    // 单次定时器在拖动/抬起时会被取消，触发时未拖动即满足长按延迟
    if (!mounted || _pointerId == null || _dragging) {
      return;
    }
    final controller = widget.controller;
    final value = controller.value;
    // 暂停状态下不触发快进：避免画面静止却提示「3x 快进中」
    if (!value.isInitialized || !value.isPlaying) {
      return;
    }
    _previousSpeed = value.playbackSpeed;
    controller.setPlaybackSpeed(playerLongPressSpeed);
    setState(() => _fastForwarding = true);
  }

  void _cancelLongPressTimer() {
    _longPressTimer?.cancel();
    _longPressTimer = null;
  }

  void _exitFastForward() {
    if (!_fastForwarding) {
      return;
    }
    widget.controller.setPlaybackSpeed(_previousSpeed);
    if (mounted) {
      setState(() => _fastForwarding = false);
    } else {
      _fastForwarding = false;
    }
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (event.pointer != _pointerId || _ignoringPointer) {
      return;
    }
    final down = _downPosition;
    if (down == null) {
      return;
    }
    final dx = event.localPosition.dx - down.dx;
    final dy = event.localPosition.dy - down.dy;

    if (!_dragging) {
      if (dx.abs() < kTouchSlop && dy.abs() < kTouchSlop) {
        return;
      }
      _cancelLongPressTimer();
      _exitFastForward();
      // 仅支持水平滑动 seek（对齐 fn）；垂直移动忽略本次手势
      if (dx.abs() <= dy.abs()) {
        _ignoringPointer = true;
        return;
      }
      _dragging = true;
      _dragStartPosition = widget.controller.value.position;
      _dragTargetPosition = _dragStartPosition;
    }

    final start = _dragStartPosition;
    if (start == null) {
      return;
    }
    final duration = widget.controller.value.duration;
    final targetSeconds = seekTargetSeconds(
      startSeconds: start.inMilliseconds / 1000.0,
      dragDx: dx,
      viewportWidth: _viewportWidth,
      durationSeconds: duration.inMilliseconds / 1000.0,
    );
    final target = Duration(milliseconds: (targetSeconds * 1000).round());
    if (target != _dragTargetPosition) {
      setState(() => _dragTargetPosition = target);
    }
  }

  void _onPointerUp(PointerUpEvent event) {
    _endPointer(event.pointer, commit: true);
  }

  void _onPointerCancel(PointerCancelEvent event) {
    _endPointer(event.pointer, commit: false);
  }

  void _endPointer(int pointer, {required bool commit}) {
    if (pointer != _pointerId) {
      return;
    }
    _cancelLongPressTimer();
    final wasFastForwarding = _fastForwarding;
    _exitFastForward();
    final target = _dragTargetPosition;
    final didDrag = _dragging;
    if (didDrag && commit && target != null) {
      unawaited(widget.seekCoordinator.seekTo(target));
    }
    if (wasFastForwarding || didDrag) {
      setState(() {
        _dragging = false;
        _dragStartPosition = null;
        _dragTargetPosition = null;
      });
    }
    _pointerId = null;
    _downPosition = null;
    _ignoringPointer = false;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        _viewportWidth = constraints.maxWidth;
        return Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: _onPointerDown,
          onPointerMove: _onPointerMove,
          onPointerUp: _onPointerUp,
          onPointerCancel: _onPointerCancel,
          child: Stack(
            fit: StackFit.expand,
            children: [
              widget.child,
              if (_fastForwarding)
                Center(
                  child: _OverlayPill(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.fast_forward_rounded,
                          color: AppColors.playerOnAccent,
                          size: AppSizes.iconLg,
                        ),
                        const SizedBox(width: AppSpacing.spacing2),
                        Text(
                          '${playerLongPressSpeed.toInt()}x 快进中',
                          style: const TextStyle(
                            color: AppColors.playerOnAccent,
                            fontSize: AppFontSize.sm,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              if (_dragging && _dragTargetPosition != null)
                Center(
                  child: _OverlayPill(
                    color: AppColors.playerOverlayStrong,
                    child: Text(
                      FileUtils.formatPlaybackTime(_dragTargetPosition!),
                      style: const TextStyle(
                        color: AppColors.playerOnAccent,
                        fontSize: AppFontSize.xxl,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _OverlayPill extends StatelessWidget {
  final Widget child;
  final Color color;

  const _OverlayPill({
    required this.child,
    this.color = AppColors.playerOverlay,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.spacing5,
        vertical: AppSpacing.spacing3,
      ),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      child: child,
    );
  }
}
