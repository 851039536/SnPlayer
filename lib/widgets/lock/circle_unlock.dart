// lib/widgets/lock/circle_unlock.dart — 全屏画圈解锁层（画圈解锁，横滑/错误手势仅回调假反馈）

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

/// 包裹锁屏内容并在一次画圈手势完成后回调 [onUnlocked]。
///
/// 通过累计路径转角判断是否画了一个圈，不依赖固定的圆心；
/// 顺时针、逆时针均可，且需要路径闭合到起点附近。
/// [builder] 会收到当前已点亮的萤火数量（0~2）。
///
/// 未完成画圈的手势按以下优先级在抬起时分类：
/// 1. 画圈达标 → 仅 [onUnlocked]；
/// 2. 以水平位移为主且转向很小 → [onHorizontalSwipe]（+1 表示向左滑/下一页）；
/// 3. 转向或路径明显但未达标 → [onWrongGesture] 假反馈；
/// 4. 其他（点击、竖滑）→ 无全局动作。
class CircleUnlock extends StatefulWidget {
  const CircleUnlock({
    super.key,
    required this.onUnlocked,
    required this.builder,
    this.onHorizontalSwipe,
    this.onWrongGesture,
  });

  final VoidCallback onUnlocked;
  final Widget Function(BuildContext context, int progress) builder;

  /// 非画圈的水平滑动回调：+1 为向左滑（下一页），-1 为向右滑（上一页）。
  final ValueChanged<int>? onHorizontalSwipe;

  /// 未达标的圈/乱划等错误手势回调，参数为抬起位置，用于墨迹假反馈。
  final ValueChanged<Offset>? onWrongGesture;

  @override
  State<CircleUnlock> createState() => _CircleUnlockState();
}

class _CircleUnlockState extends State<CircleUnlock> {
  /// 采样点之间的最小距离，过滤触摸抖动。
  static const double _minStep = 8;

  /// 解锁所需的最小路径长度，避免原地画小圈误触。
  static const double _minPathLength = 140;

  /// 解锁所需的累计转角（弧度），约 344°。
  static const double _minTurning = 6.0;

  /// 松手前路径终点与起点允许的最大距离。
  static const double _closeDistance = 56;

  /// 判定为翻页横滑所需的最小水平位移。
  static const double _swipeMinDistance = 72;

  /// 横滑时允许的最大竖向偏离比例（相对水平位移）。
  static const double _swipeMaxSlope = 0.6;

  /// 横滑时允许的最大累计转向（弧度），超过即视为在画圈而非翻页。
  static const double _swipeMaxTurning = 0.8;

  /// 判定为错误手势反馈的最小累计转向（弧度）。
  static const double _wrongMinTurning = 1.2;

  /// 未达标的较长弧线也会给出错误手势反馈。
  static const double _wrongMinPathLength = 140;

  /// 错误手势反馈所需的最小累计转向（配合较长路径）。
  static const double _wrongArcTurning = 0.4;

  Offset? _start;
  Offset? _last;
  double? _lastAngle;
  double _turning = 0;
  double _pathLength = 0;
  int _litFireflies = 0;
  bool _completed = false;
  int? _activePointer;

  void _handlePointerDown(PointerDownEvent event) {
    if (_activePointer != null) {
      return;
    }
    _activePointer = event.pointer;
    _start = event.localPosition;
    _last = _start;
    _lastAngle = null;
    _turning = 0;
    _pathLength = 0;
    _completed = false;
    _litFireflies = 0;
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (event.pointer != _activePointer) {
      return;
    }
    _addPoint(event.localPosition);
  }

  void _addPoint(Offset point) {
    final start = _start;
    final last = _last;
    if (start == null || last == null) {
      return;
    }
    final delta = point - last;
    final distance = delta.distance;
    if (distance < _minStep) {
      return;
    }

    final angle = math.atan2(delta.dy, delta.dx);
    final lastAngle = _lastAngle;
    if (lastAngle != null) {
      final diff = angle - lastAngle;
      _turning += math.atan2(math.sin(diff), math.cos(diff));
    }
    _lastAngle = angle;
    _last = point;
    _pathLength += distance;

    final lit =
        (_turning.abs() / (2 * math.pi) * 3).floor().clamp(0, 2).toInt();
    final closed = (point - start).distance <= _closeDistance;
    if (!_completed &&
        _turning.abs() >= _minTurning &&
        _pathLength >= _minPathLength &&
        closed) {
      _completed = true;
    }
    setState(() => _litFireflies = lit);
  }

  void _handlePointerUp(PointerUpEvent event) {
    if (event.pointer != _activePointer) {
      return;
    }
    _activePointer = null;
    final unlocked = _completed;
    if (unlocked) {
      _completeUnlock();
      return;
    }
    final start = _start;
    final turning = _turning.abs();
    final pathLength = _pathLength;
    _reset();
    if (start == null) {
      return;
    }
    final delta = event.localPosition - start;
    final isHorizontalSwipe = delta.dx.abs() >= _swipeMinDistance &&
        delta.dy.abs() <= delta.dx.abs() * _swipeMaxSlope &&
        turning < _swipeMaxTurning;
    if (isHorizontalSwipe) {
      widget.onHorizontalSwipe?.call(delta.dx < 0 ? 1 : -1);
      return;
    }
    final isWrongGesture = turning >= _wrongMinTurning ||
        (pathLength >= _wrongMinPathLength && turning >= _wrongArcTurning);
    if (isWrongGesture) {
      widget.onWrongGesture?.call(event.localPosition);
    }
  }

  /// 解锁成功：触觉反馈并通知外层（手势解锁与无障碍解锁共用）
  void _completeUnlock() {
    _completed = true;
    _activePointer = null;
    unawaited(HapticFeedback.mediumImpact());
    widget.onUnlocked();
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    if (event.pointer != _activePointer) {
      return;
    }
    _activePointer = null;
    _reset();
  }

  /// 读屏/开关操作等无法画圈时的解锁入口
  void _unlockBySemantics() {
    if (_completed) {
      return;
    }
    _completeUnlock();
  }

  void _reset() {
    _start = null;
    _last = null;
    _lastAngle = null;
    _turning = 0;
    _pathLength = 0;
    _completed = false;
    if (!mounted) {
      return;
    }
    setState(() => _litFireflies = 0);
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: '首页已锁定',
      value: _litFireflies == 0 ? null : '已点亮 $_litFireflies 个萤火',
      liveRegion: true,
      customSemanticsActions: <CustomSemanticsAction, VoidCallback>{
        const CustomSemanticsAction(label: '画圈解锁'): _unlockBySemantics,
      },
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _handlePointerDown,
        onPointerMove: _handlePointerMove,
        onPointerUp: _handlePointerUp,
        onPointerCancel: _handlePointerCancel,
        child: widget.builder(context, _litFireflies),
      ),
    );
  }
}
