// lib/screens/video_tools_cut_flow.dart — 裁切到片段列表流程（判重/上限/在途吸附等待/推进选区与吸附重叠提示）

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../config/video_tools.dart';
import '../models/video_tool_options.dart';
import '../utils/video_tool_time.dart';
import '../utils/video_tool_trim_range.dart';
import 'video_tools_clip_draft.dart';
import 'video_tools_keyframe_snap.dart';
import 'video_tools_trim_draft.dart';

/// 裁切到列表流程
///
/// 负责「当前选区 → 片段草稿」的校验、判重、上限、快速模式在途关键帧吸附等待、
/// 裁切后推进选区与吸附重叠提示；草稿集合本身在 [VideoToolClipDraftController]。
class VideoToolCutFlow {
  VideoToolCutFlow({
    required VideoToolTrimController trim,
    required VideoToolClipDraftController clips,
    required VideoToolsKeyframeSnap keyframeSnap,
    required bool Function() isProcessing,
    required VideoTrimMode Function() trimMode,
    required VoidCallback onChanged,
    required VoidCallback onClipAdded,
    void Function(int snappedMs)? onStartSnapped,
  })  : _trim = trim,
        _clips = clips,
        _keyframeSnap = keyframeSnap,
        _isProcessing = isProcessing,
        _trimMode = trimMode,
        _onChanged = onChanged,
        _onClipAdded = onClipAdded,
        _onStartSnapped = onStartSnapped;

  final VideoToolTrimController _trim;
  final VideoToolClipDraftController _clips;
  final VideoToolsKeyframeSnap _keyframeSnap;
  final bool Function() _isProcessing;
  final VideoTrimMode Function() _trimMode;
  final VoidCallback _onChanged;
  final VoidCallback _onClipAdded;
  final void Function(int snappedMs)? _onStartSnapped;

  bool _cutPending = false;

  bool get cutPending => _cutPending;

  bool get _rangeMeetsMinimum {
    final span = _trim.endMs - _trim.startMs;
    return span > 0 && span >= trimMinimumGapMs(_trim.durationMs);
  }

  bool get _committedCurrentRange {
    final source = _trim.source;
    if (source == null) {
      return false;
    }
    return _clips.containsRange(source.id, _trim.startMs, _trim.endMs);
  }

  String? get cutDisabledReason {
    if (_trim.source == null) {
      return null;
    }
    if (_cutPending) {
      return '正在确认关键帧位置，请稍候…';
    }
    if (_clips.atLimit) {
      return '已达到 ${VideoToolsConfig.mergeMaxClips} 个片段上限，请先删除不需要的片段后再加入。';
    }
    if (!_rangeMeetsMinimum) {
      return '请先选择有效的片段范围。';
    }
    if (_committedCurrentRange) {
      return '这个范围已经加入列表且还没有改动；可以拖回起点另选一个范围。';
    }
    return null;
  }

  bool get canCut {
    if (_trim.source == null || _isProcessing() || _cutPending) {
      return false;
    }
    if (_clips.atLimit) {
      return false;
    }
    return _rangeMeetsMinimum && !_committedCurrentRange;
  }

  /// 裁切当前选区并追加到片段列表
  ///
  /// 快速模式下若针对当前区间有在途关键帧吸附，先等待吸附结果再入列表，避免
  /// 「列表显示的起点」与「快速模式实际输出起点」不一致；等待期间 [canCut] 为 false。
  Future<void> cutToMergeList() async {
    if (_cutPending) {
      return;
    }
    final source = _trim.source;
    if (source == null || _isProcessing()) {
      return;
    }
    if (!_keyframeSnap.isInFlightFor(_trim.startMs, _trim.endMs)) {
      _commitCut();
      return;
    }
    _cutPending = true;
    _onChanged();
    await _keyframeSnap.settle();
    _cutPending = false;
    if (_isProcessing()) {
      _onChanged();
      return;
    }
    final current = _trim.source;
    if (current == null || current.id != source.id) {
      _onChanged();
      return;
    }
    _commitCut();
  }

  void _commitCut() {
    final source = _trim.source;
    if (source == null || _isProcessing()) {
      return;
    }
    final cutStart = _trim.startMs;
    final cutEnd = _trim.endMs;
    if (!_rangeMeetsMinimum) {
      _trim.setError('请先选择有效的片段范围。');
      return;
    }
    if (_clips.atLimit) {
      _trim.setError(
        '已达到 ${VideoToolsConfig.mergeMaxClips} 个片段上限，未加入。请先删除不需要的片段。',
      );
      return;
    }
    if (_committedCurrentRange) {
      _trim.setError('这个范围已经加入列表且没有改动，未重复加入；可以拖回起点另选一个范围。');
      return;
    }
    final addedIndex = _clips.add(source, cutStart, cutEnd);
    if (addedIndex <= 0) {
      return;
    }
    _onClipAdded();
    final atLimitAfter = _clips.atLimit;
    final next = atLimitAfter
        ? null
        : remainingTrimRangeAfterCut(_trim.durationMs, cutEnd);
    final rangeText =
        '${formatVideoToolTime(cutStart)} → ${formatVideoToolTime(cutEnd)}';
    final String notice;
    if (atLimitAfter) {
      notice = '已加入第 $addedIndex 段（$rangeText）。'
          '已达到 ${VideoToolsConfig.mergeMaxClips} 个片段上限，请先删除不需要的片段。';
    } else if (next != null) {
      notice = '已加入第 $addedIndex 段（$rangeText）。'
          '下一段起点已移到 ${formatVideoToolTime(next.startMs)}。';
    } else {
      notice = '已加入第 $addedIndex 段（$rangeText）。'
          '已到原片结尾，不再自动生成尾段；可以拖回起点另选。';
    }
    _trim.applyCutAdvance(next, notice: notice);
    _onChanged();
    if (next != null) {
      unawaited(snapTrimStartToKeyframe(previousCutEndMs: cutEnd));
    }
  }

  /// 快速模式下把当前起点吸附到最近关键帧（协调器只应用最新结果，失败明示）
  ///
  /// [previousCutEndMs] 为上一段裁切终点：吸附结果早于它时在提示中明示重叠与切换精确模式的建议。
  Future<void> snapTrimStartToKeyframe({int? previousCutEndMs}) async {
    final source = _trim.source;
    if (source == null || !_trimMode().isFast) {
      return;
    }
    final wasInFlight = _keyframeSnap.hasInFlight;
    final snapTask = _keyframeSnap.snap(
      source: source,
      requestedStart: _trim.startMs,
      requestedEnd: _trim.endMs,
      stillApplicable: (video, start, end) {
        final current = _trim.source;
        return current != null &&
            current.id == video.id &&
            _trim.startMs == start &&
            _trim.endMs == end;
      },
      apply: (snapped) {
        final applied = _trim.applyKeyframeSnap(
          snapped,
          notice: _keyframeSnapNotice(snapped, previousCutEndMs),
        );
        if (applied) {
          // 预览跟随吸附后的起点，避免画面停在拖动后的位置
          _onStartSnapped?.call(snapped);
        }
        return applied;
      },
      onUnknownChanged: (_) => _onChanged(),
    );
    if (!wasInFlight) {
      // snap() 内部已同步登记在途状态，此时通知界面才能读到「正在吸附…」
      _onChanged();
    }
    try {
      await snapTask;
    } finally {
      // 吸附结束（成功/失败/过期/被作废）：退出在途提示
      _onChanged();
    }
  }

  String _keyframeSnapNotice(int snappedMs, int? previousCutEndMs) {
    if (previousCutEndMs != null && snappedMs < previousCutEndMs) {
      return '下一段起点已吸附到关键帧 ${formatVideoToolTime(snappedMs)}，'
          '早于上一段终点 ${formatVideoToolTime(previousCutEndMs)}，'
          '快速模式会重叠 ${formatVideoToolTime(previousCutEndMs - snappedMs)}；'
          '需要精确衔接请切换到精确模式。';
    }
    return '起点已吸附到关键帧 ${formatVideoToolTime(snappedMs)}。';
  }
}
