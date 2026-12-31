// lib/utils/coalescing_throttle.dart — 合并式节流（首帧立即发送、冷却期只保留最新值并在结束时补发）

import 'dart:async';

/// 合并式节流：首个值立即发出，随后的值在冷却窗口内合并为最新值，
/// 窗口结束时补发一次；[flush] 立刻发出最新值并结束冷却。
///
/// 判定只依赖 Timer，不读系统时钟，可被 widget 测试的虚拟时间驱动。
class CoalescingThrottle<T> {
  CoalescingThrottle({
    required Duration interval,
    required this.onEmit,
  }) : _interval = interval;

  final Duration _interval;
  final void Function(T value) onEmit;

  Timer? _cooldown;
  T? _pending;
  bool _hasPending = false;
  bool _disposed = false;

  /// 提交一个候选值；与待发值相同时忽略。
  void submit(T value) {
    if (_disposed) {
      return;
    }
    if (_hasPending && _pending == value) {
      return;
    }
    _pending = value;
    _hasPending = true;
    if (_cooldown == null) {
      _emitPending();
      _startCooldown();
    }
  }

  /// 同步发出尚未发送的最新值，并结束当前冷却窗口。
  void flush() {
    if (_disposed) {
      return;
    }
    _cooldown?.cancel();
    _cooldown = null;
    _emitPending();
  }

  /// 丢弃待发值并停止本次冷却（不触发回调，之后仍可继续 submit）。
  void cancel() {
    _cooldown?.cancel();
    _cooldown = null;
    _pending = null;
    _hasPending = false;
  }

  /// 丢弃待发值并停止计时（不触发回调）。
  void dispose() {
    _disposed = true;
    _cooldown?.cancel();
    _cooldown = null;
    _pending = null;
    _hasPending = false;
  }

  void _emitPending() {
    if (!_hasPending) {
      return;
    }
    final value = _pending as T;
    _pending = null;
    _hasPending = false;
    onEmit(value);
  }

  void _startCooldown() {
    if (_disposed) {
      return;
    }
    _cooldown?.cancel();
    _cooldown = Timer(_interval, () {
      _cooldown = null;
      if (_disposed) {
        return;
      }
      if (_hasPending) {
        _emitPending();
        _startCooldown();
      }
    });
  }
}
