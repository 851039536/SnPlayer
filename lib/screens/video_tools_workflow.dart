// lib/screens/video_tools_workflow.dart — 视频工具工作流（片段草稿/时间输入委托/关键帧吸附/合并与批量压缩执行）

import 'dart:async';

import 'package:flutter/material.dart';

import '../models/video_crop_range.dart';
import '../models/video_item.dart';
import '../models/video_tool_draft_clip.dart';
import '../models/video_tool_options.dart';
import '../providers/video_tool_operations.dart';
import '../services/compress_options_store.dart';
import '../services/video_keyframe_service.dart';
import '../services/video_tool_pipeline.dart';
import '../utils/video_tool_errors.dart';
import 'video_tool_ui.dart';
import 'video_tools_batch_compress.dart';
import 'video_tools_clip_draft.dart';
import 'video_tools_cut_flow.dart';
import 'video_tools_keyframe_snap.dart';
import 'video_tools_trim_draft.dart';

/// 视频工具工作流状态与操作
///
/// 裁剪起止输入的状态与草稿在 [VideoToolTrimController]（已提交区间/草稿分离、
/// 外部覆盖、动作前冲刷）；片段草稿在 [VideoToolClipDraftController]；裁切到列表
/// 流程与关键帧吸附在 [VideoToolCutFlow]；批量压缩在 [VideoToolBatchCompressController]。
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
        _keyframeSnap = VideoToolsKeyframeSnap(
          snapKeyframe ?? _defaultSnapKeyframe,
        ),
        _compressOptionsStore = compressOptionsStore {
    _compress = VideoToolBatchCompressController(
      runWithProgress: _runWithProgress,
      collectPasswords: _collectPasswords,
      showNotice: _showNotice,
      showCancelled: _showCancelled,
    )..addListener(_onChildChanged);
    _trim.addListener(_onChildChanged);
    _clipDraft.addListener(_onChildChanged);
    _cutFlow = VideoToolCutFlow(
      trim: _trim,
      clips: _clipDraft,
      keyframeSnap: _keyframeSnap,
      isProcessing: () => _disposed || processing,
      trimMode: () => _trimMode,
      onChanged: notifyListeners,
      onClipAdded: () {
        _mergeError = null;
        _touchClipName();
      },
      onStartSnapped: (snappedMs) => onStartSnapped?.call(snappedMs),
    );
    unawaited(_restoreCompressOptions());
  }

  final VideoToolProgressInvoker _runWithProgress;
  final VideoToolPasswordCollector _collectPasswords;
  final VideoToolNoticePresenter _showNotice;
  final VideoToolCancelledPresenter _showCancelled;
  final VideoToolsKeyframeSnap _keyframeSnap;
  final CompressOptionsStore? _compressOptionsStore;
  bool _compressOptionsTouched = false;
  bool _compressBitrateTouched = false;
  final VideoToolTrimController _trim = VideoToolTrimController();
  final VideoToolClipDraftController _clipDraft = VideoToolClipDraftController();
  late final VideoToolCutFlow _cutFlow;
  late final VideoToolBatchCompressController _compress;

  bool _disposed = false;
  String? _mergeError;
  bool _mergeProcessing = false;
  VideoTrimMode _trimMode = defaultVideoTrimMode();
  DateTime _clipNameTimestamp = DateTime.now();

  static Future<int?> _defaultSnapKeyframe(VideoItem video, int startMs) {
    return VideoKeyframeService.snapStart(
      encPath: video.encPath,
      videoId: video.id,
      mediaExtension: video.mediaExtension,
      startMs: startMs,
    );
  }

  VideoItem? get trimSource => _trim.source;
  int get durationMs => _trim.durationMs;
  int get trimStartMs => _trim.startMs;
  int get trimEndMs => _trim.endMs;
  int get trimStepSeconds => _trim.stepSeconds;
  bool get pauseOnScrub => _trim.pauseOnScrub;
  bool get fineTrimRow => _trim.fineTrimRow;
  bool get keyboardShortcuts => _trim.keyboardShortcuts;
  String? get trimError => _trim.error;
  String get trimNotice => _trim.notice;
  List<VideoToolDraftClip> get clips => _clipDraft.clips;
  String? get mergeError => _mergeError;
  List<VideoItem> get compressItems => _compress.items;
  CompressOptions get compressOptions => _compress.options;
  String? get compressError => _compress.error;
  String? get compressNotice => _compress.notice;
  int get compressSucceededCount => _compress.succeededCount;
  bool get compressCancelled => _compress.cancelled;
  bool get processing => _mergeProcessing || _compress.processing;
  int get selectedClipCount => _clipDraft.selectedCount;
  bool get compressAtLimit => _compress.atLimit;
  bool get compressBitrateTouched => _compressBitrateTouched;

  /// 裁切到列表按钮是否可用；不可用原因见 [cutDisabledReason]
  bool get canCut => _cutFlow.canCut;
  String? get cutDisabledReason => _cutFlow.cutDisabledReason;

  /// 输出名预览用的稳定时间戳（片段勾选/顺序/数量变化时刷新，避免播放期跳变）
  DateTime get clipNameTimestamp => _clipNameTimestamp;

  /// 快速模式下无法确认/应用关键帧位置时的明示提示（原生仍会按最近关键帧对齐）
  String? get keyframeUnknownNotice =>
      _trimMode.isFast && _keyframeSnap.unknown && _trim.source != null
          ? '无法确认起点的关键帧位置或关键帧距终点过近，快速模式生成时会从最近关键帧开始（可能早于所选起点）。'
          : null;
  VideoTrimMode get trimMode => _trimMode;

  void _onChildChanged() {
    notifyListeners();
  }

  void _touchClipName() {
    _clipNameTimestamp = DateTime.now();
  }

  /// 切换快速/精确模式；切到快速模式时尽力把当前起点吸附到关键帧
  void setTrimMode(VideoTrimMode mode) {
    if (_trimMode == mode) {
      return;
    }
    _trimMode = mode;
    _keyframeSnap.invalidate();
    _mergeError = null;
    _trim.clearNotice(notify: false);
    notifyListeners();
    if (mode.isFast) {
      unawaited(snapTrimStartToKeyframe());
    }
  }

  /// 起点吸附真正生效后的回调（页面用它把预览定位到吸附后的起点）
  void Function(int snappedMs)? onStartSnapped;

  /// 快速模式起点关键帧吸附是否在途（用于界面提示「正在吸附…」）
  bool get startSnapInFlight => _keyframeSnap.hasInFlight;

  /// 丢弃在途吸附结果（用户已开始新的拖动）
  void cancelStartSnap() {
    if (!_keyframeSnap.hasInFlight) {
      return;
    }
    _keyframeSnap.invalidate();
    notifyListeners();
  }

  /// 快速模式下把当前起点吸附到最近关键帧（协调器只应用最新结果，失败明示）
  Future<void> snapTrimStartToKeyframe({int? previousCutEndMs}) {
    return _cutFlow.snapTrimStartToKeyframe(previousCutEndMs: previousCutEndMs);
  }

  /// 时间轴拖动结束（松开把手）：快速模式下吸附起点
  void onTrimRangeCommitted() {
    unawaited(snapTrimStartToKeyframe());
  }

  void setSource(VideoItem video, int durationMs) {
    _keyframeSnap.reset();
    _mergeError = null;
    _trim.setSource(video, durationMs);
  }

  void clearTrimSource() {
    _keyframeSnap.reset();
    _mergeError = null;
    _trim.clearSource();
  }

  void setTrimError(String? message) {
    _trim.setError(message);
  }

  /// 外部改变选区（拖动时间轴等）
  void updateRange(VideoCropRange range) {
    _trim.updateRange(range);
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
    unawaited(snapTrimStartToKeyframe());
  }

  void snapStart(int positionMs) {
    if (!_trim.snapStart(positionMs)) {
      return;
    }
    unawaited(snapTrimStartToKeyframe());
  }

  void snapEnd(int positionMs) {
    _trim.snapEnd(positionMs);
  }

  /// 裁切当前选区并追加到片段列表（快速模式下先等在途关键帧吸附，显示值即入列表值）
  Future<void> cutToMergeList() {
    return _cutFlow.cutToMergeList();
  }

  void toggleClip(int index) {
    if (processing) {
      return;
    }
    _mergeError = null;
    _touchClipName();
    _clipDraft.toggle(index);
    notifyListeners();
  }

  void moveClip(int index, int delta) {
    if (processing) {
      return;
    }
    _mergeError = null;
    _touchClipName();
    _clipDraft.move(index, delta);
    notifyListeners();
  }

  void removeClip(int index) {
    if (processing) {
      return;
    }
    _mergeError = null;
    _touchClipName();
    _clipDraft.removeAt(index);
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
    final selected = _clipDraft.clips.where((clip) => clip.selected).toList();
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
    _compress.removeAt(index);
  }

  void markCompressBitrateTouched() {
    _compressBitrateTouched = true;
  }

  void setCompressOptions(CompressOptions options) {
    _compressOptionsTouched = true;
    if (processing) {
      return;
    }
    _compress.setOptions(options);
    final store = _compressOptionsStore;
    if (store != null) {
      unawaited(store.save(options));
    }
  }

  /// 恢复上次保存的压缩参数（用户已改动选项、任务运行中或页面已销毁时不覆盖）
  Future<void> _restoreCompressOptions() async {
    final store = _compressOptionsStore;
    if (store == null) {
      return;
    }
    final saved = await store.load();
    if (_disposed ||
        _compressOptionsTouched ||
        saved == null ||
        _compress.processing) {
      return;
    }
    // 恢复非推荐码率组合时保留用户手选码率的语义，避免切换分辨率时被推荐值覆盖
    _compressBitrateTouched =
        saved.videoBitrateKbps != saved.resolution.recommendedVideoBitrateKbps;
    _compress.setOptions(saved);
  }

  void setCompressError(String? message) {
    _compress.setError(message);
  }

  Future<void> runCompress(
    BuildContext context,
    VideoToolOperations operations,
  ) {
    if (processing) {
      return Future<void>.value();
    }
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
    _keyframeSnap.dispose();
    _compress.removeListener(_onChildChanged);
    _trim.removeListener(_onChildChanged);
    _clipDraft.removeListener(_onChildChanged);
    _compress.dispose();
    _trim.dispose();
    _clipDraft.dispose();
    super.dispose();
  }
}
