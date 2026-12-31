// lib/screens/home_lock_gate.dart — 首页入口门禁（首次解锁前不建首页、退后台重锁、整分钟时钟、保留首页状态）

import 'dart:async';

import 'package:flutter/material.dart';

import '../utils/lock_clock_format.dart';
import '../widgets/lock/home_lock_overlay.dart';

/// 应用入口的隐私遮罩。
///
/// 挂在 `MaterialApp.builder` 上，位于 Navigator 之上：冷启动时先显示假日记本
/// 页面与时间，首次解锁前不构建 Navigator 与首页，从而避免首页初始化、权限提示
/// 和扫描任务提前发生；首次解锁后保留 Navigator/页面 State，应用退到后台再回来
/// 时重新上锁并覆盖所有路由（含播放页、云空间页与弹窗），但不销毁页面状态。
class HomeLockGate extends StatefulWidget {
  const HomeLockGate({super.key, required this.child, this.now});

  final Widget child;

  /// 可注入时钟，便于测试分钟边界与后台恢复；生产环境使用 [DateTime.now]。
  final DateTime Function()? now;

  @override
  State<HomeLockGate> createState() => _HomeLockGateState();
}

class _HomeLockGateState extends State<HomeLockGate>
    with WidgetsBindingObserver {
  late final DateTime Function() _readNow;
  late DateTime _now;
  bool _locked = true;
  bool _hasUnlockedOnce = false;
  Timer? _minuteTimer;

  @override
  void initState() {
    super.initState();
    _readNow = widget.now ?? DateTime.now;
    _now = _readNow();
    WidgetsBinding.instance.addObserver(this);
    _scheduleMinuteTick();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _minuteTimer?.cancel();
      _minuteTimer = null;
      if (_hasUnlockedOnce && !_locked) {
        FocusManager.instance.primaryFocus?.unfocus();
        setState(() => _locked = true);
      }
      return;
    }
    if (state == AppLifecycleState.resumed && _locked) {
      _syncClock();
      _scheduleMinuteTick();
    }
  }

  @override
  Future<bool> didPopRoute() async {
    // 锁屏覆盖期间吞掉系统返回：避免返回键弹掉被锁屏遮住的页面（如播放页/云空间页）
    return _locked;
  }

  void _syncClock() {
    if (!mounted) {
      return;
    }
    setState(() => _now = _readNow());
  }

  void _scheduleMinuteTick() {
    _minuteTimer?.cancel();
    _minuteTimer = null;
    if (!mounted || !_locked) {
      return;
    }
    final now = _readNow();
    var delay = nextLockMinute(now).difference(now);
    if (delay <= Duration.zero) {
      delay = const Duration(minutes: 1);
    }
    _minuteTimer = Timer(delay, _onMinuteTick);
  }

  void _onMinuteTick() {
    if (!mounted || !_locked) {
      return;
    }
    setState(() => _now = _readNow());
    _scheduleMinuteTick();
  }

  void _unlock() {
    if (!_locked) {
      return;
    }
    _minuteTimer?.cancel();
    _minuteTimer = null;
    setState(() {
      _locked = false;
      _hasUnlockedOnce = true;
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _minuteTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        if (_hasUnlockedOnce)
          Offstage(
            offstage: _locked,
            child: TickerMode(
              enabled: !_locked,
              child: ExcludeSemantics(
                excluding: _locked,
                child: widget.child,
              ),
            ),
          ),
        if (_locked)
          Positioned.fill(
            child: HomeLockOverlay(
              now: _now,
              onUnlocked: _unlock,
            ),
          ),
      ],
    );
  }
}
