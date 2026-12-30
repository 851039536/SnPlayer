// lib/utils/triple_tap_sequence.dart — 连续三击解锁的纯状态机（只判断节奏与进度，不涉及 UI）

/// 连续三击状态机。
///
/// 相邻两次点击间隔不超过 [maxGap] 才计入同一序列；第三次有效点击返回
/// `true` 并自动复位。超时、时钟回退或手动 [reset] 都会从第一击重新开始。
class TripleTapSequence {
  TripleTapSequence({this.maxGap = const Duration(milliseconds: 800)})
      : assert(maxGap > Duration.zero, 'maxGap 必须大于 0');

  final Duration maxGap;

  int _count = 0;
  DateTime? _lastTapAt;

  /// 当前已累计的有效点击数（0~2）。
  int get progress => _count;

  /// 记录一次点击；达到三击时返回 `true` 并复位。
  bool register(DateTime now) {
    final last = _lastTapAt;
    if (last == null) {
      _count = 1;
    } else {
      final gap = now.difference(last);
      if (gap.isNegative || gap > maxGap) {
        _count = 1;
      } else {
        _count += 1;
      }
    }
    _lastTapAt = now;
    if (_count >= 3) {
      reset();
      return true;
    }
    return false;
  }

  /// 丢弃当前进度，下一击从第一击重新计数。
  void reset() {
    _count = 0;
    _lastTapAt = null;
  }
}
