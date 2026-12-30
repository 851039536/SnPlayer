// lib/widgets/lock/triple_tap_unlock.dart — 全屏三击解锁层（节奏状态、进度反馈与超时清零）

import 'dart:async';

import 'package:flutter/material.dart';

import '../../utils/triple_tap_sequence.dart';

/// 包裹锁屏内容并在连续三击后回调 [onUnlocked]。
///
/// [builder] 会收到当前已点亮的进度（0~2）。视觉层据此点亮萤火，
/// 第三次有效点击直接触发解锁，因此不会展示进度 3。
class TripleTapUnlock extends StatefulWidget {
  const TripleTapUnlock({
    super.key,
    required this.readNow,
    required this.onUnlocked,
    required this.builder,
    this.maxGap = const Duration(milliseconds: 800),
  }) : assert(maxGap > Duration.zero, 'maxGap 必须大于 0');

  final DateTime Function() readNow;
  final VoidCallback onUnlocked;
  final Widget Function(BuildContext context, int progress) builder;
  final Duration maxGap;

  @override
  State<TripleTapUnlock> createState() => _TripleTapUnlockState();
}

class _TripleTapUnlockState extends State<TripleTapUnlock> {
  late final TripleTapSequence _sequence = TripleTapSequence(
    maxGap: widget.maxGap,
  );
  Timer? _resetTimer;
  int _progress = 0;

  void _handleTap() {
    final unlocked = _sequence.register(widget.readNow());
    _resetTimer?.cancel();
    if (unlocked) {
      widget.onUnlocked();
      return;
    }
    if (!mounted) {
      return;
    }
    setState(() => _progress = _sequence.progress);
    // 比节奏窗口多 1ms：保证恰好 800ms 的下一击仍能先被点击处理。
    _resetTimer = Timer(
      widget.maxGap + const Duration(milliseconds: 1),
      _clearProgress,
    );
  }

  void _clearProgress() {
    if (!mounted) {
      return;
    }
    setState(() => _progress = 0);
  }

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      explicitChildNodes: true,
      label: '首页已锁定',
      value: _progress == 0 ? '轻触画面三次解锁' : '已轻触 $_progress 次，共三次',
      liveRegion: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _handleTap,
        child: widget.builder(context, _progress),
      ),
    );
  }
}
