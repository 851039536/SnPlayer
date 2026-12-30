// lib/screens/video_tools_workflow.dart — 视频工具工作流（片段草稿/时间输入委托/合并与批量压缩执行）

import 'dart:async';

import 'package:flutter/material.dart';

import '../config/video_tools.dart';
import '../models/video_crop_range.dart';
import '../models/video_item.dart';
import '../models/video_tool_draft_clip.dart';
import '../models/video_tool_options.dart';
import '../providers/video_tool_operations.dart';
import '../services/compress_options_store.dart';
import '../services/video_keyframe_service.dart';
import '../services/video_tool_pipeline.dart';
import '../utils/video_tool_errors.dart';
import '../utils/video_tool_time.dart';
import '../utils/video_tool_trim_range.dart';
import 'video_tool_ui.dart';
import 'video_tools_batch_compress.dart';
import 'video_tools_trim_draft.dart';

/// 视频工具工作流状态与操作
///
/// 裁剪起止输入的状态与草稿在 [VideoToolTrimController]（已提交区间/草稿分离、
/// 外部覆盖、动作前冲刷）；批量压缩在 [VideoToolBatchCompressController]
/// （成功即移出队列、失败/取消保留并给出真实汇总）。
class VideoToolsWorkflow extends ChangeNotifier {
  VideoToolsWorkflow({
    VideoToolProgressInvoker? runWithProgress,
    VideoToolPasswordCollector? collectPasswords,
    VideoToolNoticePresenter? showNotice,
    VideoToolCancelledPresenter? showCancelled,
    Future<int?> Function(VideoItem video, int startMs)? snapKeyframe,
    CompressOptionsStore? compressOptionsStore,
  })  : _runWithProgress = runWithProgress ?? VideoToolUi.runProgress,
        _collectPasswords = collectPasswords ?? VideoToolUi.collectPasswords,
        _showNotice = showNotice ?? VideoToolUi.showNotice,
        _showCancelled = showCancelled ?? VideoToolUi.showCancelled,
        _snapKeyframe = snapKeyframe ?? _defaultSnapKeyframe,
        _compressOptionsStore = compressOptionsStore {
    _compress = VideoToolBatchCompressController(
      runWithProgress: _runWithProgress,
      collectPasswords: _collectPasswords,
      showNotice: _showNotice,
      showCancelled: _showCancelled,
    )..addListener(_onChildChanged);
    _trim.addListener(_onChildChanged);
    unawaited(_restoreCompressOptions());
  }

  final VideoToolProgressInvoker _runWithProgress;
  final VideoToolPasswordCollector _collectPasswords;
  final VideoToolNoticePresenter _showNotice;
  final VideoToolCancelledPresenter _showCancelled;
  final Future<int?> Function(VideoItem video, int startMs) _snapKeyframe;
  final CompressOptionsStore? _compressOptionsStore;
  bool _compressOptionsTouched = false;
  final VideoToolTrimController _trim = VideoToolTrimController();
  late final VideoToolBatchCompressController _compress;

  bool _disposed = false;
  ({String videoId, int startMs, int endMs})? _lastCommitted;
  final List<VideoToolDraftClip> _clips = [];
  int _clipCounter = 0;
  String? _mergeError;
  bool _mergeProcessing = false;
  VideoTrimMode _trimMode = defaultVideoTrimMode();
  int _snapEpoch = 0;

  static Future<int?> _defaultSnapKeyframe(VideoItem video, int startMs) {
    return VideoKeyframeService.snapStart(
      encPath: video.encPath,
      videoId: video.id,
      startMs: startMs,
    );
  }

  VideoItem? get trimSource => _trim.source;
  int get durationMs => _trim.durationMs;
  int get trimStartMs => _trim.startMs;
  int get trimEndMs => _trim.endMs;
  String get trimStartText => _trim.startText;
  String get trimEndText => _trim.endText;
  int get trimDraftRevision => _trim.draftRevision;
  int get trimStepSeconds => _trim.stepSeconds;
  bool get pauseOnScrub => _trim.pauseOnScrub;
  bool get fineTrimRow => _trim.fineTrimRow;
  bool get keyboardShortcuts => _trim.keyboardShortcuts;
  String? get trimError => _trim.error;
  String get trimNotice => _trim.notice;
  List<VideoToolDraftClip> get clips => List.unmodifiable(_clips);
  String? get mergeError => _mergeError;
  List<VideoItem> get compressItems => _compress.items;
  CompressOptions get compressOptions => _compress.options;
  String? get compressError => _compress.error;
  String? get compressNotice => _compress.notice;
  int get compressSucceededCount => _compress.succeededCount;
  bool get compressCancelled => _compress.cancelled;
  bool get processing => _mergeProcessing || _compress.processing;
  int get selectedClipCount => _clips.where((clip) => clip.selected).length;
  bool get compressAtLimit => _compress.atLimit;
  VideoTrimMode get trimMode => _trimMode;

  void _onChildChanged() {
    notifyListeners();
  }

  /// 切换快速/精确模式；切到快速模式时尽力把当前起点吸附到关键帧
  void setTrimMode(VideoTrimMode mode) {
    if (_trimMode == mode) {
      return;
    }
    _trimMode = mode;
    _snapEpoch++;
    _mergeError = null;
    _trim.clearNotice();
    notifyListeners();
    if (mode.isFast) {
      unawaited(snapTrimStartToKeyframe());
    }
  }

  /// 快速模式下把当前起点吸附到最近关键帧（尽力而为；探测失败/过期结果保持原值）
  Future<void> snapTrimStartToKeyframe() async {
    final source = _trim.source;
    if (source == null || !_trimMode.isFast) {
      return;
    }
    final requestedStart = _trim.startMs;
    final requestedEnd = _trim.endMs;
    if (requestedStart <= 0 || requestedStart >= requestedEnd) {
      return;
    }
    final epoch = ++_snapEpoch;
    int? snapped;
    try {
      snapped = await _snapKeyframe(source, requestedStart);
    } catch (_) {
      snapped = null;
    }
    if (_disposed || epoch != _snapEpoch) {
      return;
    }
    final current = _trim.source;
    if (current == null || current.id != source.id) {
      return;
    }
    if (_trim.startMs != requestedStart || _trim.endMs != requestedEnd) {
      return;
    }
    if (snapped == null || snapped < 0 || snapped >= requestedEnd) {
      return;
    }
    if (snapped == requestedStart) {
      return;
    }
    _trim.applyKeyframeSnap(snapped);
  }

  /// 时间轴拖动结束（松开把手）：快速模式下吸附起点
  void onTrimRangeCommitted() {
    unawaited(snapTrimStartToKeyframe());
  }

  void setSource(VideoItem video, int durationMs) {
    _lastCommitted = null;
    _mergeError = null;
    _snapEpoch++;
    _trim.setSource(video, durationMs);
  }

  void clearTrimSource() {
    _lastCommitted = null;
    _snapEpoch++;
    _trim.clearSource();
  }

  void setTrimError(String? message) {
    _trim.setError(message);
  }

  /// 外部提交/改变选区（拖动时间轴等）：覆盖陈旧输入草稿
  void updateRange(VideoCropRange range) {
    _trim.updateRange(range);
  }

  /// 输入框按键：只更新草稿文本（不触发通知，输入框自身已显示文本）
  void updateTrimDraft(bool isStart, String text) {
    _trim.updateDraft(isStart, text);
  }

  /// 提交单个起止输入框（失焦/回车）：非法时恢复已提交值并报错
  bool commitTrimField(bool isStart, String rawText) {
    final ok = _trim.commitField(isStart, rawText);
    if (ok && isStart) {
      unawaited(snapTrimStartToKeyframe());
    }
    return ok;
  }

  void setPauseOnScrub(bool value) {
    _trim.setPauseOnScrub(value);
  }

  void setFineTrimRow(bool value) {
    _trim.setFineTrimRow(value);
  }

  void setKeyboardShortcuts(bool value) {
    _trim.setKeyboardShortcuts(value);
  }

  void setStepSeconds(int seconds) {
    _trim.setStepSeconds(seconds);
  }

  void selectWhole() {
    _trim.selectWhole();
  }

  void snapStart(int positionMs) {
    _trim.snapStart(positionMs);
    unawaited(snapTrimStartToKeyframe());
  }

  void snapEnd(int positionMs) {
    _trim.snapEnd(positionMs);
  }

  bool get _committedCurrentRange {
    final committed = _lastCommitted;
    final source = _trim.source;
    if (committed == null || source == null) {
      return false;
    }
    return committed.videoId == source.id &&
        committed.startMs == _trim.startMs &&
        committed.endMs == _trim.endMs;
  }

  String? get cutDisabledReason {
    if (_trim.source == null) {
      return null;
    }
    if (_clips.length >= VideoToolsConfig.mergeMaxClips) {
      return '已达到 ${VideoToolsConfig.mergeMaxClips} 个片段上限，请先删除不需要的片段后再加入。';
    }
    // 草稿有改动时以动作冲刷结果为准，不用陈旧的已提交状态禁用按钮
    if (_trim.draftDirty) {
      return null;
    }
    if (_trim.endMs - _trim.startMs <= 0) {
      return '请先选择有效的片段范围。';
    }
    if (_committedCurrentRange) {
      return '这个范围已经加入列表且还没有改动；可以拖回起点另选一个范围。';
    }
    return null;
  }

  bool get canCut {
    if (_trim.source == null || processing) {
      return false;
    }
    if (_clips.length >= VideoToolsConfig.mergeMaxClips) {
      return false;
    }
    if (_trim.draftDirty) {
      return true;
    }
    return _trim.endMs > _trim.startMs && !_committedCurrentRange;
  }

  void cutToMergeList() {
    final source = _trim.source;
    if (source == null || processing) {
      return;
    }
    // 先提交输入框里的最新数值，确保“显示的范围”就是“加入列表的范围”
    if (!_trim.flushDraft()) {
      return;
    }
    final cutStart = _trim.startMs;
    final cutEnd = _trim.endMs;
    if (cutEnd <= cutStart) {
      _trim.setError('请先选择有效的片段范围。');
      return;
    }
    if (_clips.length >= VideoToolsConfig.mergeMaxClips) {
      _trim.setError(
        '已达到 ${VideoToolsConfig.mergeMaxClips} 个片段上限，未加入。请先删除不需要的片段。',
      );
      return;
    }
    if (_committedCurrentRange) {
      _trim.setError('这个范围已经加入列表且没有改动，未重复加入；可以拖回起点另选一个范围。');
      return;
    }
    _clipCounter++;
    _clips.add(VideoToolDraftClip(
      id: 'clip_${_clipCounter}_${DateTime.now().microsecondsSinceEpoch}',
      video: source,
      startMs: cutStart,
      endMs: cutEnd,
    ));
    _lastCommitted = (
      videoId: source.id,
      startMs: cutStart,
      endMs: cutEnd,
    );
    _mergeError = null;
    final addedIndex = _clips.length;
    final next = remainingTrimRangeAfterCut(_trim.durationMs, cutEnd);
    final notice = next != null
        ? '已加入第 $addedIndex 段（'
            '${formatVideoToolTime(cutStart)} → ${formatVideoToolTime(cutEnd)}）。'
            '下一段起点已移到 ${formatVideoToolTime(next.startMs)}。'
        : '已加入第 $addedIndex 段（'
            '${formatVideoToolTime(cutStart)} → ${formatVideoToolTime(cutEnd)}）。'
            '已到原片结尾，不再自动生成尾段；可以拖回起点另选。';
    _trim.applyCutAdvance(next, notice: notice);
    unawaited(snapTrimStartToKeyframe());
  }

  void toggleClip(int index) {
    final clip = _clips[index];
    _clips[index] = clip.copyWith(selected: !clip.selected);
    _mergeError = null;
    notifyListeners();
  }

  void moveClip(int index, int delta) {
    final target = index + delta;
    if (target < 0 || target >= _clips.length) {
      return;
    }
    final clip = _clips.removeAt(index);
    _clips.insert(target, clip);
    _mergeError = null;
    notifyListeners();
  }

  void removeClip(int index) {
    final clip = _clips.removeAt(index);
    final committed = _lastCommitted;
    if (committed != null &&
        committed.videoId == clip.video.id &&
        committed.startMs == clip.startMs &&
        committed.endMs == clip.endMs) {
      _lastCommitted = null;
    }
    _mergeError = null;
    notifyListeners();
  }

  /// 执行选中片段：单段走裁剪（`_裁剪` 命名），多段走合并（`_合并_时间戳` 命名）
  Future<void> runMerge(
    BuildContext context,
    VideoToolOperations operations,
  ) async {
    if (processing) {
      return;
    }
    final selected = _clips.where((clip) => clip.selected).toList();
    if (selected.isEmpty) {
      _mergeError = '请先勾选要生成的片段。';
      notifyListeners();
      return;
    }
    _mergeProcessing = true;
    _mergeError = null;
    notifyListeners();
    try {
      final passwords = await _collectPasswords(
        context,
        [for (final clip in selected) clip.video],
      );
      if (!context.mounted) {
        return;
      }
      final VideoToolOutcome outcome;
      if (selected.length == 1) {
        final clip = selected.first;
        outcome = await _runWithProgress(
          context,
          label: '正在生成选中片段',
          fileName: clip.video.displayName,
          action: (controller) => operations.crop(
            clip.video,
            clip.range,
            password: passwords[clip.video.id],
            mode: _trimMode,
            controller: controller,
          ),
        );
      } else {
        outcome = await _runWithProgress(
          context,
          label: '正在合并视频',
          fileName: selected.first.video.displayName,
          action: (controller) => operations.merge(
            [for (final clip in selected) clip.toSelection()],
            passwords,
            mode: _trimMode,
            controller: controller,
          ),
        );
      }
      if (context.mounted) {
        _showNotice(context, '已生成「${outcome.displayName}」');
      }
    } on VideoToolException catch (e) {
      if (!context.mounted) {
        return;
      }
      if (e.code == VideoToolErrorMapper.cancelled) {
        _showCancelled(context);
      } else {
        _mergeError = e.message;
      }
    } catch (e) {
      _mergeError = VideoToolErrorMapper.messageFor(
        VideoToolErrorMapper.unknown,
        detail: e.toString(),
      );
    } finally {
      _mergeProcessing = false;
      notifyListeners();
    }
  }

  void addCompressVideos(List<VideoItem> videos) {
    _compress.addVideos(videos);
  }

  void removeCompressAt(int index) {
    if (_mergeProcessing) {
      return;
    }
    _compress.removeAt(index);
  }

  void setCompressOptions(CompressOptions options) {
    _compressOptionsTouched = true;
    _compress.setOptions(options);
    final store = _compressOptionsStore;
    if (store != null) {
      unawaited(store.save(options));
    }
  }

  /// 恢复上次保存的压缩参数（用户已改动选项或页面已销毁时不覆盖）
  Future<void> _restoreCompressOptions() async {
    final store = _compressOptionsStore;
    if (store == null) {
      return;
    }
    final saved = await store.load();
    if (_disposed || _compressOptionsTouched || saved == null) {
      return;
    }
    _compress.setOptions(saved);
  }

  void setCompressError(String? message) {
    _compress.setError(message);
  }

  Future<void> runCompress(
    BuildContext context,
    VideoToolOperations operations,
  ) {
    return _compress.run(context, operations);
  }

  @override
  void notifyListeners() {
    if (!_disposed) {
      super.notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _compress.removeListener(_onChildChanged);
    _trim.removeListener(_onChildChanged);
    _compress.dispose();
    _trim.dispose();
    super.dispose();
  }
}
