// lib/widgets/lock/circle_unlock.dart — 全屏画圈解锁层（任意位置画近似闭合圆，方向不限，无轨迹反馈）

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
class CircleUnlock extends StatefulWidget {
  const CircleUnlock({
    super.key,
    required this.onUnlocked,
    required this.builder,
  });

  final VoidCallback onUnlocked;
  final Widget Function(BuildContext context, int progress) builder;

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
    _reset();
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
