// lib/screens/video_tools_keyframe_snap.dart — 快速模式起点关键帧吸附协调（世代守卫/在途等待/探测失败状态）

import 'package:flutter/foundation.dart';

import '../models/video_item.dart';

/// 起点关键帧探测回调（返回不晚于 startMs 的最近关键帧，未知返回 null）
typedef KeyframeSnapProbe = Future<int?> Function(VideoItem video, int startMs);

/// 关键帧吸附协调：只应用最新一次请求的结果；探测失败/不可用记入 [unknown]
/// 供界面明示（原生执行时仍会吸附到最近关键帧）。
class VideoToolsKeyframeSnap {
  VideoToolsKeyframeSnap(this._probe);

  final KeyframeSnapProbe _probe;
  int _epoch = 0;
  bool _disposed = false;
  bool _unknown = false;
  Future<void>? _inFlight;
  int? _inFlightStartMs;
  int? _inFlightEndMs;

  /// 最近一次吸附探测是否无法确认关键帧位置
  bool get unknown => _unknown;

  /// 是否有在途吸附探测（裁切入列表前据此决定是否等待）
  bool get hasInFlight => _inFlight != null;

  /// 是否有针对指定区间的在途吸附（区间已变的陈旧探测无需等待）
  bool isInFlightFor(int startMs, int endMs) {
    return _inFlight != null &&
        _inFlightStartMs == startMs &&
        _inFlightEndMs == endMs;
  }

  /// 换源时重置（丢弃在途结果并清除未知状态）
  void reset() {
    _epoch++;
    _unknown = false;
    _clearInFlight();
  }

  /// 仅作废在途结果（如切换裁剪模式），不改未知状态
  void invalidate() {
    _epoch++;
    _clearInFlight();
  }

  void dispose() {
    _disposed = true;
    _epoch++;
    _clearInFlight();
  }

  void _clearInFlight() {
    _inFlight = null;
    _inFlightStartMs = null;
    _inFlightEndMs = null;
  }

  /// 等待在途吸附结束（无在途立即完成）
  Future<void> settle() {
    final pending = _inFlight;
    if (pending == null) {
      return Future<void>.value();
    }
    return pending;
  }

  Future<void> snap({
    required VideoItem source,
    required int requestedStart,
    required int requestedEnd,
    required bool Function(VideoItem source, int startMs, int endMs)
        stillApplicable,
    required bool Function(int snappedMs) apply,
    required void Function(bool unknown) onUnknownChanged,
  }) async {
    if (requestedStart <= 0 || requestedStart >= requestedEnd) {
      // 起点已到片头/无效：无需吸附，同时清掉陈旧的「无法确认关键帧」提示
      if (!_disposed) {
        _setUnknown(false, onUnknownChanged);
      }
      return;
    }
    final task = _probeAndApply(
      source: source,
      requestedStart: requestedStart,
      requestedEnd: requestedEnd,
      stillApplicable: stillApplicable,
      apply: apply,
      onUnknownChanged: onUnknownChanged,
    );
    _inFlight = task;
    _inFlightStartMs = requestedStart;
    _inFlightEndMs = requestedEnd;
    try {
      await task;
    } finally {
      if (identical(_inFlight, task)) {
        _clearInFlight();
      }
    }
  }

  Future<void> _probeAndApply({
    required VideoItem source,
    required int requestedStart,
    required int requestedEnd,
    required bool Function(VideoItem source, int startMs, int endMs)
        stillApplicable,
    required bool Function(int snappedMs) apply,
    required void Function(bool unknown) onUnknownChanged,
  }) async {
    final epoch = ++_epoch;
    int? snapped;
    try {
      snapped = await _probe(source, requestedStart);
    } catch (e) {
      debugPrint('[SnPlayer] 关键帧吸附探测失败: $e');
      snapped = null;
    }
    if (_disposed || epoch != _epoch) {
      return;
    }
    if (!stillApplicable(source, requestedStart, requestedEnd)) {
      return;
    }
    if (snapped == null || snapped < 0 || snapped >= requestedEnd) {
      _setUnknown(true, onUnknownChanged);
      return;
    }
    if (snapped == requestedStart) {
      _setUnknown(false, onUnknownChanged);
      return;
    }
    if (!apply(snapped)) {
      // 关键帧与终点过近等导致无法应用：与探测失败同样明示，避免界面显示
      // 非关键帧起点而快速模式实际从更早关键帧开始且无任何提示
      _setUnknown(true, onUnknownChanged);
      return;
    }
    _setUnknown(false, onUnknownChanged);
  }

  void _setUnknown(bool value, void Function(bool unknown) onUnknownChanged) {
    if (_unknown == value) {
      return;
    }
    _unknown = value;
    onUnknownChanged(value);
  }
}
