// lib/screens/video_tools_trim_draft.dart — 裁剪起止输入草稿与提交/冲刷状态（文本与已提交区间分离，外部变更覆盖陈旧草稿）

import 'package:flutter/foundation.dart';

import '../config/video_tools.dart';
import '../models/video_crop_range.dart';
import '../models/video_item.dart';
import '../utils/video_tool_trim_range.dart';

/// 起止输入框的草稿文本
///
/// 输入框每次按键只更新草稿文本（[update]），不改变已提交区间；
/// 外部变更（拖动时间轴/设为起止/换源/裁切推进）调用 [sync] 或 [resetField]，
/// 同时递增 [revision]，界面据此用已提交值覆盖陈旧草稿。
class VideoToolTrimDraft {
  String startText = formatTrimSecondsText(0);
  String endText = formatTrimSecondsText(0);

  /// 草稿重置版本号：每次外部覆盖/提交归一化都会递增
  int revision = 0;

  /// 记录输入框当前文本（不触发通知，不递增版本）
  void update(bool isStart, String text) {
    if (isStart) {
      startText = text;
    } else {
      endText = text;
    }
  }

  /// 用已提交区间覆盖两份草稿并递增版本
  void sync(int startMs, int endMs) {
    startText = formatTrimSecondsText(startMs);
    endText = formatTrimSecondsText(endMs);
    revision++;
  }

  /// 仅用已提交值覆盖某一字段（另一字段保留用户草稿）并递增版本
  void resetField(bool isStart, int valueMs) {
    final text = formatTrimSecondsText(valueMs);
    if (isStart) {
      startText = text;
    } else {
      endText = text;
    }
    revision++;
  }

  /// 草稿文本是否已偏离已提交区间
  bool isDirty(int startMs, int endMs) {
    return startText != formatTrimSecondsText(startMs) ||
        endText != formatTrimSecondsText(endMs);
  }
}

/// 单字段提交结果（[error] 非空表示非法，区间保持原值）
class TrimFieldCommitResult {
  final int startMs;
  final int endMs;
  final String? error;

  const TrimFieldCommitResult({
    required this.startMs,
    required this.endMs,
    this.error,
  });
}

/// 校验并夹紧单个起止输入框的提交值
TrimFieldCommitResult validateTrimFieldCommit({
  required bool isStart,
  required int valueMs,
  required int startMs,
  required int endMs,
  required int durationMs,
}) {
  if (valueMs > durationMs) {
    return TrimFieldCommitResult(
      startMs: startMs,
      endMs: endMs,
      error: '时间不能超过原视频时长。',
    );
  }
  if (isStart) {
    if (valueMs >= endMs) {
      return TrimFieldCommitResult(
        startMs: startMs,
        endMs: endMs,
        error: '开始时间必须早于结束时间。',
      );
    }
    return TrimFieldCommitResult(
      startMs: clampTrimStartValue(valueMs, endMs, durationMs),
      endMs: endMs,
    );
  }
  if (valueMs <= startMs) {
    return TrimFieldCommitResult(
      startMs: startMs,
      endMs: endMs,
      error: '结束时间必须晚于开始时间。',
    );
  }
  return TrimFieldCommitResult(
    startMs: startMs,
    endMs: clampTrimEndValue(valueMs, startMs, durationMs),
  );
}

/// 两份草稿联合冲刷结果（[error] 非空表示非法，区间保持原值）
class TrimDraftFlushResult {
  final int? startMs;
  final int? endMs;
  final String? error;

  const TrimDraftFlushResult({this.startMs, this.endMs, this.error});
}

/// 动作前冲刷两份草稿：解析、校验先后关系与时长并夹紧；错误文案区分起止字段
TrimDraftFlushResult validateTrimDraftFlush({
  required String startText,
  required String endText,
  required int startMs,
  required int endMs,
  required int durationMs,
}) {
  final startParsed = parseTrimSecondsText(startText);
  if (startParsed.error != null) {
    return TrimDraftFlushResult(error: startParsed.error);
  }
  final endParsed = parseTrimSecondsText(endText);
  if (endParsed.error != null) {
    return TrimDraftFlushResult(error: endParsed.error);
  }
  final start = startParsed.valueMs!;
  final end = endParsed.valueMs!;
  if (start >= end) {
    final startDirty = startText != formatTrimSecondsText(startMs);
    return TrimDraftFlushResult(
      error: startDirty ? '开始时间必须早于结束时间。' : '结束时间必须晚于开始时间。',
    );
  }
  if (start > durationMs || end > durationMs) {
    return const TrimDraftFlushResult(error: '时间不能超过原视频时长。');
  }
  final nextStart = clampTrimStartValue(start, end, durationMs);
  final nextEnd = clampTrimEndValue(end, nextStart, durationMs);
  return TrimDraftFlushResult(startMs: nextStart, endMs: nextEnd);
}

/// 裁剪时间输入控制器：持有已提交区间、草稿文本、校验错误/提示与编辑偏好
///
/// 按键只改草稿（[updateDraft]，不通知）；失焦/回车 [commitField] 提交单字段；
/// 外部提交 [updateRange]/[selectWhole]/[setSource] 覆盖陈旧草稿；设为起止与
/// 动作前冲刷（[flushDraft]）先提交草稿，保证显示值等于执行值。
class VideoToolTrimController extends ChangeNotifier {
  VideoItem? _source;
  int _durationMs = 0;
  int _startMs = 0;
  int _endMs = 0;
  final VideoToolTrimDraft _draft = VideoToolTrimDraft();
  int _stepSeconds = VideoToolsConfig.defaultTrimStepSeconds;
  bool _pauseOnScrub = false;
  bool _fineTrimRow = false;
  bool _keyboardShortcuts = false;
  String? _error;
  String _notice = '';

  VideoItem? get source => _source;
  int get durationMs => _durationMs;
  int get startMs => _startMs;
  int get endMs => _endMs;
  String get startText => _draft.startText;
  String get endText => _draft.endText;
  int get draftRevision => _draft.revision;
  bool get draftDirty => _draft.isDirty(_startMs, _endMs);
  int get stepSeconds => _stepSeconds;
  bool get pauseOnScrub => _pauseOnScrub;
  bool get fineTrimRow => _fineTrimRow;
  bool get keyboardShortcuts => _keyboardShortcuts;
  String? get error => _error;
  String get notice => _notice;

  void setSource(VideoItem video, int durationMs) {
    _source = video;
    _durationMs = durationMs;
    _startMs = 0;
    _endMs = durationMs;
    _error = null;
    _notice = '';
    _draft.sync(_startMs, _endMs);
    notifyListeners();
  }

  void clearSource() {
    _source = null;
    _durationMs = 0;
    _startMs = 0;
    _endMs = 0;
    _error = null;
    _notice = '';
    _draft.sync(_startMs, _endMs);
    notifyListeners();
  }

  void setError(String? message) {
    if (_error == message) {
      return;
    }
    _error = message;
    notifyListeners();
  }

  /// 清空当前提示（如切换裁剪模式后旧的吸附提示不再适用）
  void clearNotice({bool notify = true}) {
    if (_notice.isEmpty) {
      return;
    }
    _notice = '';
    if (notify) {
      notifyListeners();
    }
  }

  /// 外部提交/改变选区（拖动时间轴等）：覆盖陈旧输入草稿
  void updateRange(VideoCropRange range) {
    _startMs = range.startMs;
    _endMs = range.endMs;
    _notice = '';
    _error = null;
    _draft.sync(_startMs, _endMs);
    notifyListeners();
  }

  /// 输入框按键：只更新草稿文本，不改变已提交区间（输入框自身已显示文本）
  void updateDraft(bool isStart, String text) {
    if (_source == null) {
      return;
    }
    _draft.update(isStart, text);
  }

  /// 提交单个起止输入框（失焦/回车）：非法时恢复已提交值并报错
  bool commitField(bool isStart, String rawText) {
    if (_source == null) {
      return false;
    }
    _draft.update(isStart, rawText);
    final parsed = parseTrimSecondsText(rawText);
    if (parsed.error != null) {
      _rejectInput(parsed.error!, fieldIsStart: isStart);
      return false;
    }
    final valueMs = parsed.valueMs!;
    // 解析值与已提交毫秒值相同：不篡改区间（保住毫秒精度），仅归一化显示文本
    if (valueMs == (isStart ? _startMs : _endMs)) {
      final formatted = formatTrimSecondsText(valueMs);
      if (rawText != formatted) {
        _draft.resetField(isStart, valueMs);
        notifyListeners();
      }
      return true;
    }
    final result = validateTrimFieldCommit(
      isStart: isStart,
      valueMs: valueMs,
      startMs: _startMs,
      endMs: _endMs,
      durationMs: _durationMs,
    );
    if (result.error != null) {
      _rejectInput(result.error!, fieldIsStart: isStart);
      return false;
    }
    _startMs = result.startMs;
    _endMs = result.endMs;
    _error = null;
    _notice = '';
    _draft.sync(_startMs, _endMs);
    notifyListeners();
    return true;
  }

  /// 动作前冲刷草稿：合法则提交为已提交区间并归一化文本；非法则报错并回退
  bool flushDraft() {
    if (_source == null) {
      return false;
    }
    if (!_draft.isDirty(_startMs, _endMs)) {
      return true;
    }
    final result = validateTrimDraftFlush(
      startText: _draft.startText,
      endText: _draft.endText,
      startMs: _startMs,
      endMs: _endMs,
      durationMs: _durationMs,
    );
    if (result.error != null) {
      _rejectInput(result.error!);
      return false;
    }
    _startMs = result.startMs!;
    _endMs = result.endMs!;
    _error = null;
    _notice = '';
    _draft.sync(_startMs, _endMs);
    notifyListeners();
    return true;
  }

  void _rejectInput(String message, {bool? fieldIsStart}) {
    _error = message;
    if (fieldIsStart == null) {
      _draft.sync(_startMs, _endMs);
    } else {
      _draft.resetField(fieldIsStart, fieldIsStart ? _startMs : _endMs);
    }
    notifyListeners();
  }

  void setPauseOnScrub(bool value) {
    _pauseOnScrub = value;
    notifyListeners();
  }

  void setFineTrimRow(bool value) {
    _fineTrimRow = value;
    notifyListeners();
  }

  void setKeyboardShortcuts(bool value) {
    _keyboardShortcuts = value;
    notifyListeners();
  }

  void setStepSeconds(int seconds) {
    _stepSeconds = seconds;
    notifyListeners();
  }

  void selectWhole() {
    if (_source == null) {
      return;
    }
    _startMs = 0;
    _endMs = _durationMs;
    _notice = '';
    _error = null;
    _draft.sync(_startMs, _endMs);
    notifyListeners();
  }

  bool snapStart(int positionMs) {
    if (_source == null || !flushDraft()) {
      return false;
    }
    _startMs = trimStartAtPlayhead(positionMs, _endMs, _durationMs);
    _notice = '';
    _error = null;
    _draft.sync(_startMs, _endMs);
    notifyListeners();
    return true;
  }

  /// 应用快速模式起点关键帧吸附（终点不变；提示由调用方按吸附结果给出）
  void applyKeyframeSnap(int snappedStartMs, {required String notice}) {
    if (_source == null || snappedStartMs < 0 || snappedStartMs >= _endMs) {
      return;
    }
    if (_endMs - snappedStartMs < trimMinimumGapMs(_durationMs)) {
      return;
    }
    _startMs = snappedStartMs;
    _notice = notice;
    _draft.sync(_startMs, _endMs);
    notifyListeners();
  }

  bool snapEnd(int positionMs) {
    if (_source == null || !flushDraft()) {
      return false;
    }
    _endMs = trimEndAtPlayhead(positionMs, _startMs, _durationMs);
    _notice = '';
    _error = null;
    _draft.sync(_startMs, _endMs);
    notifyListeners();
    return true;
  }

  /// 裁切加入列表后推进选区并展示提示（[next] 为 null 时保持当前范围）
  void applyCutAdvance(VideoCropRange? next, {required String notice}) {
    if (next != null) {
      _startMs = next.startMs;
      _endMs = next.endMs;
    }
    _error = null;
    _notice = notice;
    _draft.sync(_startMs, _endMs);
    notifyListeners();
  }
}
