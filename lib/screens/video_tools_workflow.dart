// lib/screens/video_tools_workflow.dart — 视频工具工作流（裁剪区间/片段草稿/合并与压缩执行）

import 'package:flutter/material.dart';

import '../config/video_tools.dart';
import '../models/video_crop_range.dart';
import '../models/video_item.dart';
import '../models/video_tool_draft_clip.dart';
import '../models/video_tool_options.dart';
import '../providers/video_list_provider.dart';
import '../services/video_tool_pipeline.dart';
import '../utils/video_tool_errors.dart';
import '../utils/video_tool_time.dart';
import '../utils/video_tool_trim_range.dart';
import '../widgets/app_snack_bar.dart';
import '../widgets/video_tools/video_tool_progress_dialog.dart';
import 'video_tool_ui.dart';

/// 视频工具工作流状态与操作
class VideoToolsWorkflow extends ChangeNotifier {
  bool _disposed = false;
  VideoItem? _trimSource;
  int _durationMs = 0;
  int _trimStartMs = 0;
  int _trimEndMs = 0;
  int _trimStepSeconds = VideoToolsConfig.defaultTrimStepSeconds;
  bool _pauseOnScrub = false;
  bool _fineTrimRow = false;
  bool _keyboardShortcuts = false;
  String? _trimError;
  String _trimNotice = '';
  ({String videoId, int startMs, int endMs})? _lastCommitted;

  final List<VideoToolDraftClip> _clips = [];
  int _clipCounter = 0;
  String? _mergeError;

  final List<VideoItem> _compressItems = [];
  CompressOptions _compressOptions = CompressOptions.defaults();
  String? _compressError;
  bool _processing = false;

  VideoItem? get trimSource => _trimSource;
  int get durationMs => _durationMs;
  int get trimStartMs => _trimStartMs;
  int get trimEndMs => _trimEndMs;
  int get trimStepSeconds => _trimStepSeconds;
  bool get pauseOnScrub => _pauseOnScrub;
  bool get fineTrimRow => _fineTrimRow;
  bool get keyboardShortcuts => _keyboardShortcuts;
  String? get trimError => _trimError;
  String get trimNotice => _trimNotice;
  List<VideoToolDraftClip> get clips => List.unmodifiable(_clips);
  String? get mergeError => _mergeError;
  List<VideoItem> get compressItems => List.unmodifiable(_compressItems);
  CompressOptions get compressOptions => _compressOptions;
  String? get compressError => _compressError;
  bool get processing => _processing;

  int get selectedClipCount => _clips.where((clip) => clip.selected).length;

  bool get compressAtLimit =>
      _compressItems.length >= VideoToolsConfig.compressMaxBatch;

  void setSource(VideoItem video, int durationMs) {
    _trimSource = video;
    _durationMs = durationMs;
    _trimStartMs = 0;
    _trimEndMs = durationMs;
    _lastCommitted = null;
    _trimError = null;
    _trimNotice = '';
    _mergeError = null;
    notifyListeners();
  }

  void clearTrimSource() {
    _trimSource = null;
    _durationMs = 0;
    _trimStartMs = 0;
    _trimEndMs = 0;
    _lastCommitted = null;
    _trimError = null;
    _trimNotice = '';
    notifyListeners();
  }

  void setTrimError(String? message) {
    _trimError = message;
    notifyListeners();
  }

  void updateRange(VideoCropRange range) {
    _trimStartMs = range.startMs;
    _trimEndMs = range.endMs;
    _trimNotice = '';
    _trimError = null;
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
    _trimStepSeconds = seconds;
    notifyListeners();
  }

  void selectWhole() {
    if (_trimSource == null) {
      return;
    }
    _trimStartMs = 0;
    _trimEndMs = _durationMs;
    _trimNotice = '';
    _trimError = null;
    notifyListeners();
  }

  void snapStart(int positionMs) {
    _trimStartMs = trimStartAtPlayhead(positionMs, _trimEndMs, _durationMs);
    _trimNotice = '';
    _trimError = null;
    notifyListeners();
  }

  void snapEnd(int positionMs) {
    _trimEndMs = trimEndAtPlayhead(positionMs, _trimStartMs, _durationMs);
    _trimNotice = '';
    _trimError = null;
    notifyListeners();
  }

  bool get _committedCurrentRange {
    final committed = _lastCommitted;
    final source = _trimSource;
    if (committed == null || source == null) {
      return false;
    }
    return committed.videoId == source.id &&
        committed.startMs == _trimStartMs &&
        committed.endMs == _trimEndMs;
  }

  String? get cutDisabledReason {
    if (_trimSource == null) {
      return null;
    }
    if (_trimEndMs - _trimStartMs <= 0) {
      return '请先选择有效的片段范围。';
    }
    if (_clips.length >= VideoToolsConfig.mergeMaxClips) {
      return '已达到 ${VideoToolsConfig.mergeMaxClips} 个片段上限，请先删除不需要的片段后再加入。';
    }
    if (_committedCurrentRange) {
      return '这个范围已经加入列表且还没有改动；可以拖回起点另选一个范围。';
    }
    return null;
  }

  bool get canCut {
    return _trimSource != null &&
        !_processing &&
        _trimEndMs > _trimStartMs &&
        _clips.length < VideoToolsConfig.mergeMaxClips &&
        !_committedCurrentRange;
  }

  void cutToMergeList() {
    final source = _trimSource;
    if (source == null || _processing) {
      return;
    }
    final cutStart = _trimStartMs;
    final cutEnd = _trimEndMs;
    if (cutEnd <= cutStart) {
      _trimError = '请先选择有效的片段范围。';
      notifyListeners();
      return;
    }
    if (_clips.length >= VideoToolsConfig.mergeMaxClips) {
      _trimError =
          '已达到 ${VideoToolsConfig.mergeMaxClips} 个片段上限，未加入。请先删除不需要的片段。';
      notifyListeners();
      return;
    }
    if (_committedCurrentRange) {
      _trimError = '这个范围已经加入列表且没有改动，未重复加入；可以拖回起点另选一个范围。';
      notifyListeners();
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
    _trimError = null;
    _mergeError = null;
    final addedIndex = _clips.length;
    final next = remainingTrimRangeAfterCut(_durationMs, cutEnd);
    if (next != null) {
      _trimStartMs = next.startMs;
      _trimEndMs = next.endMs;
      _trimNotice = '已加入第 $addedIndex 段（'
          '${formatVideoToolTime(cutStart)} → ${formatVideoToolTime(cutEnd)}）。'
          '下一段起点已移到 ${formatVideoToolTime(next.startMs)}。';
    } else {
      _trimNotice = '已加入第 $addedIndex 段（'
          '${formatVideoToolTime(cutStart)} → ${formatVideoToolTime(cutEnd)}）。'
          '已到原片结尾，不再自动生成尾段；可以拖回起点另选。';
    }
    notifyListeners();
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

  Future<void> runMerge(
    BuildContext context,
    VideoListProvider provider,
  ) async {
    if (_processing) {
      return;
    }
    final selected = _clips.where((clip) => clip.selected).toList();
    if (selected.isEmpty) {
      _mergeError = '请先勾选要生成的片段。';
      notifyListeners();
      return;
    }
    _processing = true;
    _mergeError = null;
    notifyListeners();
    try {
      final passwords = await VideoToolUi.collectPasswords(
        context,
        [for (final clip in selected) clip.video],
      );
      if (!context.mounted) {
        return;
      }
      final VideoToolOutcome outcome;
      if (selected.length == 1) {
        final clip = selected.first;
        outcome = await VideoToolProgressDialog.run<VideoToolOutcome>(
          context,
          label: '正在生成选中片段',
          fileName: clip.video.displayName,
          action: (controller) => provider.videoTools.crop(
            clip.video,
            clip.range,
            password: passwords[clip.video.id],
            controller: controller,
          ),
        );
      } else {
        outcome = await VideoToolProgressDialog.run<VideoToolOutcome>(
          context,
          label: '正在合并视频',
          fileName: selected.first.video.displayName,
          action: (controller) => provider.videoTools.merge(
            [for (final clip in selected) clip.toSelection()],
            passwords,
            controller: controller,
          ),
        );
      }
      if (context.mounted) {
        AppSnackBar.show(context, '已生成「${outcome.displayName}」');
      }
    } on VideoToolException catch (e) {
      if (!context.mounted) {
        return;
      }
      if (e.code == VideoToolErrorMapper.cancelled) {
        VideoToolUi.showCancelled(context);
      } else {
        _mergeError = e.message;
      }
    } catch (e) {
      _mergeError = VideoToolErrorMapper.messageFor(
        VideoToolErrorMapper.unknown,
        detail: e.toString(),
      );
    } finally {
      _processing = false;
      notifyListeners();
    }
  }

  void addCompressVideos(List<VideoItem> videos) {
    var overflow = false;
    for (final video in videos) {
      if (_compressItems.any((item) => item.id == video.id)) {
        continue;
      }
      if (_compressItems.length >= VideoToolsConfig.compressMaxBatch) {
        overflow = true;
        break;
      }
      _compressItems.add(video);
    }
    _compressError = overflow
        ? '一次最多压缩 ${VideoToolsConfig.compressMaxBatch} 个视频，超出部分未添加。'
        : null;
    notifyListeners();
  }

  void removeCompressAt(int index) {
    if (_processing) {
      return;
    }
    _compressItems.removeAt(index);
    _compressError = null;
    notifyListeners();
  }

  void setCompressOptions(CompressOptions options) {
    _compressOptions = options;
    notifyListeners();
  }

  void setCompressError(String? message) {
    _compressError = message;
    notifyListeners();
  }

  Future<void> runCompress(
    BuildContext context,
    VideoListProvider provider,
  ) async {
    if (_processing) {
      return;
    }
    final invalid = _compressOptions.validate();
    if (invalid != null) {
      _compressError = invalid;
      notifyListeners();
      return;
    }
    if (_compressItems.isEmpty) {
      _compressError = '请先添加要压缩的视频。';
      notifyListeners();
      return;
    }
    _processing = true;
    _compressError = null;
    notifyListeners();
    var success = 0;
    final failures = <String>[];
    try {
      final items = List<VideoItem>.from(_compressItems);
      final passwords = await VideoToolUi.collectPasswords(context, items);
      if (!context.mounted) {
        return;
      }
      for (final video in items) {
        if (!context.mounted) {
          break;
        }
        try {
          await VideoToolProgressDialog.run<VideoToolOutcome>(
            context,
            label: '正在压缩视频',
            fileName: video.displayName,
            action: (controller) => provider.videoTools.compress(
              video,
              _compressOptions,
              password: passwords[video.id],
              controller: controller,
            ),
          );
          success++;
        } on VideoToolException catch (e) {
          if (e.code == VideoToolErrorMapper.cancelled) {
            if (context.mounted) {
              VideoToolUi.showCancelled(context);
            }
            break;
          }
          failures.add('${video.displayName}：${e.message}');
        } catch (_) {
          failures.add(
            '${video.displayName}：'
            '${VideoToolErrorMapper.messageFor(VideoToolErrorMapper.unknown)}',
          );
        }
      }
      if (!context.mounted) {
        return;
      }
      if (failures.isEmpty && success > 0) {
        AppSnackBar.show(context, '压缩完成，已保存 $success 个新视频');
      } else if (failures.isNotEmpty) {
        _compressError = failures.join('；');
      }
    } on VideoToolException catch (e) {
      if (!context.mounted) {
        return;
      }
      if (e.code == VideoToolErrorMapper.cancelled) {
        VideoToolUi.showCancelled(context);
      } else {
        _compressError = e.message;
      }
    } catch (e) {
      _compressError = VideoToolErrorMapper.messageFor(
        VideoToolErrorMapper.unknown,
        detail: e.toString(),
      );
    } finally {
      _processing = false;
      notifyListeners();
    }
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
    super.dispose();
  }

}
