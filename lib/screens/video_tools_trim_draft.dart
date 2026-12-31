// lib/screens/video_tools_trim_draft.dart — 裁剪区间/错误提示/偏好状态与设为起止、吸附、裁切推进

import 'package:flutter/foundation.dart';

import '../config/video_tools.dart';
import '../models/video_crop_range.dart';
import '../models/video_item.dart';
import '../utils/video_tool_trim_range.dart';

/// 裁剪时间控制状态：持有已提交区间、错误/提示与编辑偏好
class VideoToolTrimController extends ChangeNotifier {
  VideoItem? _source;
  int _durationMs = 0;
  int _startMs = 0;
  int _endMs = 0;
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
    notifyListeners();
  }

  void clearSource() {
    _source = null;
    _durationMs = 0;
    _startMs = 0;
    _endMs = 0;
    _error = null;
    _notice = '';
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

  /// 外部改变选区（拖动时间轴等）
  void updateRange(VideoCropRange range) {
    _startMs = range.startMs;
    _endMs = range.endMs;
    _notice = '';
    _error = null;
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
    notifyListeners();
  }

  bool snapStart(int positionMs) {
    if (_source == null) {
      return false;
    }
    _startMs = trimStartAtPlayhead(positionMs, _endMs, _durationMs);
    _notice = '';
    _error = null;
    notifyListeners();
    return true;
  }

  /// 应用快速模式起点关键帧吸附（终点不变；提示由调用方按吸附结果给出）
  ///
  /// 返回是否真正应用（起点无效/过近时不改动并返回 false）。
  bool applyKeyframeSnap(int snappedStartMs, {required String notice}) {
    if (_source == null || snappedStartMs < 0 || snappedStartMs >= _endMs) {
      return false;
    }
    if (_endMs - snappedStartMs < trimMinimumGapMs(_durationMs)) {
      return false;
    }
    _startMs = snappedStartMs;
    _notice = notice;
    notifyListeners();
    return true;
  }

  bool snapEnd(int positionMs) {
    if (_source == null) {
      return false;
    }
    _endMs = trimEndAtPlayhead(positionMs, _startMs, _durationMs);
    _notice = '';
    _error = null;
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
    notifyListeners();
  }
}
