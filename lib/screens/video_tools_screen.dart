// lib/screens/video_tools_screen.dart — 视频工具统一页（分割合并/压缩、常驻预览、裁剪时间轴与片段草稿）

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../config/video_tools.dart';
import '../models/video_crop_range.dart';
import '../models/video_item.dart';
import '../models/video_tool_draft_clip.dart';
import '../models/video_tool_options.dart';
import '../providers/video_list_provider.dart';
import '../services/video_tool_pipeline.dart';
import '../services/video_tool_validation.dart';
import '../theme/app_font_size.dart';
import '../theme/app_sizes.dart';
import '../theme/app_spacing.dart';
import '../utils/percent.dart';
import '../utils/video_tool_errors.dart';
import '../utils/video_tool_naming.dart';
import '../utils/video_tool_time.dart';
import '../utils/video_tool_trim_range.dart';
import '../widgets/app_snack_bar.dart';
import '../widgets/video_tools/compress_options_panel.dart';
import '../widgets/video_tools/merge_clip_list.dart';
import '../widgets/video_tools/trim_range_bar.dart';
import '../widgets/video_tools/trim_range_editor.dart';
import '../widgets/video_tools/trim_toolbar.dart';
import '../widgets/video_tools/video_preview_dock.dart';
import '../widgets/video_tools/video_tool_picker.dart';
import '../widgets/video_tools/video_tool_progress_dialog.dart';
import 'tool_preview_session.dart';
import 'video_tool_ui.dart';

/// 视频工具统一页
///
/// 分割合并：顶部常驻预览与时间轴选范围，点「裁切到列表」追加草稿片段，
/// 在片段列表勾选/排序后一次生成；压缩：批量添加视频并共用压缩参数。
class VideoToolsScreen extends StatefulWidget {
  final VideoItem? initialVideo;

  const VideoToolsScreen({super.key, this.initialVideo});

  @override
  State<VideoToolsScreen> createState() => _VideoToolsScreenState();
}

class _VideoToolsScreenState extends State<VideoToolsScreen> {
  static const int _mergeTab = 0;
  static const int _compressTab = 1;

  int _tab = _mergeTab;
  bool _processing = false;

  ToolPreviewSession? _session;
  VideoPlayerController? _controller;
  int _openGen = 0;
  bool _previewLoading = false;
  String? _previewError;
  String? _previewSwitchError;
  double? _decryptProgress;
  double? _lastReportedProgress;
  bool _isPlaying = false;
  bool _seeking = false;
  int? _pendingSeekMs;

  VideoItem? _trimSource;
  int _durationMs = 0;
  int _positionMs = 0;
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

  @override
  void initState() {
    super.initState();
    final initial = widget.initialVideo;
    if (initial != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(_openInitial(initial));
        }
      });
    }
  }

  Future<void> _openInitial(VideoItem video) async {
    final provider = context.read<VideoListProvider>();
    if (!await VideoToolUi.ensurePreviewUnlocked(context, video, provider) ||
        !mounted) {
      return;
    }
    await _switchSource(video);
  }

  void _reportProgress(int gen, double value) {
    if (gen != _openGen || !mounted) {
      return;
    }
    if (!PercentFormat.changedAtIntegerPercent(_lastReportedProgress, value)) {
      return;
    }
    _lastReportedProgress = value;
    setState(() => _decryptProgress = value);
  }

  Future<void> _switchSource(VideoItem video) async {
    if (!mounted) {
      return;
    }
    try {
      VideoToolValidation.ensureSupported(video);
    } on VideoToolException catch (e) {
      setState(() => _previewError = e.message);
      await VideoToolUi.showError(context, e);
      return;
    }
    if (video.nameLocked) {
      final provider = context.read<VideoListProvider>();
      if (!await VideoToolUi.ensurePreviewUnlocked(context, video, provider) ||
          !mounted) {
        return;
      }
    }
    final gen = ++_openGen;
    setState(() {
      _previewLoading = true;
      _previewError = null;
      _previewSwitchError = null;
      _decryptProgress = null;
      _lastReportedProgress = null;
    });
    final session = ToolPreviewSession(
      encPath: video.encPath,
      onDecryptProgress: (value) => _reportProgress(gen, value),
    );
    try {
      await session.open();
      if (gen != _openGen || !mounted) {
        await session.dispose();
        return;
      }
      final controller = session.controller;
      if (controller == null) {
        throw StateError('预览控制器未就绪');
      }
      final durationMs = controller.value.duration.inMilliseconds;
      if (durationMs <= 0) {
        throw StateError('无法读取视频时长');
      }
      controller.addListener(_onTick);
      final oldSession = _session;
      _controller?.removeListener(_onTick);
      setState(() {
        _session = session;
        _controller = controller;
        _trimSource = video;
        _durationMs = durationMs;
        _trimStartMs = 0;
        _trimEndMs = durationMs;
        _positionMs = 0;
        _isPlaying = false;
        _seeking = false;
        _pendingSeekMs = null;
        _lastCommitted = null;
        _trimError = null;
        _trimNotice = '';
        _mergeError = '';
        _previewLoading = false;
        _previewError = null;
        _previewSwitchError = null;
        _decryptProgress = null;
      });
      if (oldSession != null) {
        unawaited(oldSession.dispose());
      }
    } catch (e) {
      await session.dispose();
      if (gen != _openGen || !mounted) {
        return;
      }
      final hasOld = _session != null;
      setState(() {
        _previewLoading = false;
        _decryptProgress = null;
        if (hasOld) {
          _previewSwitchError = '已选择《${video.displayName}》，但新的预览没有建立成功：$e';
        } else {
          _previewError = '预览加载失败: $e';
        }
      });
    }
  }

  void _onTick() {
    final controller = _controller;
    if (controller == null || !mounted) {
      return;
    }
    final value = controller.value;
    final playing = value.isPlaying;
    final position = value.position.inMilliseconds.clamp(0, _durationMs);
    if (_seeking) {
      if (playing != _isPlaying) {
        setState(() => _isPlaying = playing);
      }
      return;
    }
    if (position != _positionMs || playing != _isPlaying) {
      setState(() {
        _positionMs = position;
        _isPlaying = playing;
      });
    }
  }

  void _seekTo(int ms) {
    final target = ms.clamp(0, _durationMs < 0 ? 0 : _durationMs);
    if (target != _positionMs) {
      setState(() => _positionMs = target);
    }
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return;
    }
    if (_seeking) {
      _pendingSeekMs = target;
      return;
    }
    _seeking = true;
    final gen = _openGen;
    unawaited(() async {
      try {
        await controller.seekTo(Duration(milliseconds: target));
      } catch (_) {
        // 控制器已释放或源不可用时忽略
      }
      if (gen != _openGen) {
        return;
      }
      _seeking = false;
      final pending = _pendingSeekMs;
      _pendingSeekMs = null;
      if (pending != null && mounted) {
        _seekTo(pending);
      }
    }());
  }

  void _togglePlay() {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) {
      return;
    }
    if (controller.value.isPlaying) {
      unawaited(controller.pause());
    } else {
      unawaited(controller.play());
    }
  }

  void _pausePreview() {
    final controller = _controller;
    if (controller != null && controller.value.isPlaying) {
      unawaited(controller.pause());
    }
  }

  void _clearSource() {
    final oldSession = _session;
    _openGen++;
    _controller?.removeListener(_onTick);
    setState(() {
      _session = null;
      _controller = null;
      _trimSource = null;
      _durationMs = 0;
      _trimStartMs = 0;
      _trimEndMs = 0;
      _positionMs = 0;
      _isPlaying = false;
      _seeking = false;
      _pendingSeekMs = null;
      _previewLoading = false;
      _previewError = null;
      _previewSwitchError = null;
      _trimError = null;
      _trimNotice = '';
      _lastCommitted = null;
    });
    if (oldSession != null) {
      unawaited(oldSession.dispose());
    }
  }

  void _onEditorChanged(VideoCropRange range) {
    setState(() {
      _trimStartMs = range.startMs;
      _trimEndMs = range.endMs;
      _trimNotice = '';
      _trimError = null;
    });
  }

  void _onRangeChanged(VideoCropRange range) {
    setState(() {
      _trimStartMs = range.startMs;
      _trimEndMs = range.endMs;
      _trimNotice = '';
      _trimError = null;
    });
  }

  void _selectWholeSource() {
    if (_trimSource == null) {
      return;
    }
    setState(() {
      _trimStartMs = 0;
      _trimEndMs = _durationMs;
      _trimNotice = '';
      _trimError = null;
    });
  }

  void _snapHandle(bool isStart) {
    setState(() {
      if (isStart) {
        _trimStartMs = trimStartAtPlayhead(
          _positionMs,
          _trimEndMs,
          _durationMs,
        );
      } else {
        _trimEndMs = trimEndAtPlayhead(
          _positionMs,
          _trimStartMs,
          _durationMs,
        );
      }
      _trimNotice = '';
      _trimError = null;
    });
  }

  void _nudgeCurrent(int direction) {
    _seekTo(_positionMs + direction * _trimStepSeconds * 1000);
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

  String? get _cutDisabledReason {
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

  bool get _canCut {
    return _trimSource != null &&
        !_previewLoading &&
        !_processing &&
        _trimEndMs > _trimStartMs &&
        _clips.length < VideoToolsConfig.mergeMaxClips &&
        !_committedCurrentRange;
  }

  void _cutToMergeList() {
    final source = _trimSource;
    if (source == null || _processing) {
      return;
    }
    final cutStart = _trimStartMs;
    final cutEnd = _trimEndMs;
    if (cutEnd <= cutStart) {
      setState(() => _trimError = '请先选择有效的片段范围。');
      return;
    }
    if (_clips.length >= VideoToolsConfig.mergeMaxClips) {
      setState(() {
        _trimError =
            '已达到 ${VideoToolsConfig.mergeMaxClips} 个片段上限，未加入。请先删除不需要的片段。';
      });
      return;
    }
    if (_committedCurrentRange) {
      setState(() {
        _trimError = '这个范围已经加入列表且没有改动，未重复加入；可以拖回起点另选一个范围。';
      });
      return;
    }
    setState(() {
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
    });
  }

  void _toggleClip(int index) {
    setState(() {
      final clip = _clips[index];
      _clips[index] = clip.copyWith(selected: !clip.selected);
      _mergeError = null;
    });
  }

  void _moveClip(int index, int delta) {
    final target = index + delta;
    if (target < 0 || target >= _clips.length) {
      return;
    }
    setState(() {
      final clip = _clips.removeAt(index);
      _clips.insert(target, clip);
      _mergeError = null;
    });
  }

  void _removeClip(int index) {
    final clip = _clips[index];
    setState(() {
      _clips.removeAt(index);
      final committed = _lastCommitted;
      if (committed != null &&
          committed.videoId == clip.video.id &&
          committed.startMs == clip.startMs &&
          committed.endMs == clip.endMs) {
        _lastCommitted = null;
      }
      _mergeError = null;
    });
  }

  Future<void> _pickSource() async {
    if (_processing) {
      return;
    }
    final videos = context.read<VideoListProvider>().videos;
    final picked = await VideoToolPicker.pickOne(context, videos: videos);
    if (picked == null || !mounted) {
      return;
    }
    await _switchSource(picked);
  }

  Future<void> _startMerge() async {
    if (_processing) {
      return;
    }
    final selected = _clips.where((clip) => clip.selected).toList();
    if (selected.isEmpty) {
      setState(() => _mergeError = '请先勾选要生成的片段。');
      return;
    }
    setState(() {
      _processing = true;
      _mergeError = null;
    });
    try {
      final passwords = await VideoToolUi.collectPasswords(
        context,
        [for (final clip in selected) clip.video],
      );
      if (!mounted) {
        return;
      }
      final provider = context.read<VideoListProvider>();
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
      if (mounted) {
        AppSnackBar.show(context, '已生成「${outcome.displayName}」');
      }
    } on VideoToolException catch (e) {
      if (!mounted) {
        return;
      }
      if (e.code == VideoToolErrorMapper.cancelled) {
        VideoToolUi.showCancelled(context);
      } else {
        setState(() => _mergeError = e.message);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _mergeError = VideoToolErrorMapper.messageFor(
            VideoToolErrorMapper.unknown,
            detail: e.toString(),
          );
        });
      }
    } finally {
      if (mounted) {
        setState(() => _processing = false);
      }
    }
  }

  Future<void> _addCompressItems() async {
    if (_processing) {
      return;
    }
    final remaining =
        VideoToolsConfig.compressMaxBatch - _compressItems.length;
    if (remaining <= 0) {
      setState(() {
        _compressError =
            '一次最多压缩 ${VideoToolsConfig.compressMaxBatch} 个视频，请先移除部分视频。';
      });
      return;
    }
    final videos = context.read<VideoListProvider>().videos;
    final alreadyAdded = {for (final video in _compressItems) video.id};
    final picked = await VideoToolPicker.pickMany(
      context,
      videos: videos,
      alreadyAdded: alreadyAdded,
      remainingSlots: remaining,
    );
    if (picked == null || picked.isEmpty || !mounted) {
      return;
    }
    setState(() {
      for (final video in picked) {
        if (!_compressItems.any((item) => item.id == video.id)) {
          _compressItems.add(video);
        }
      }
      _compressError = null;
    });
  }

  Future<void> _startCompress() async {
    if (_processing) {
      return;
    }
    final invalid = _compressOptions.validate();
    if (invalid != null) {
      setState(() => _compressError = invalid);
      return;
    }
    if (_compressItems.isEmpty) {
      setState(() => _compressError = '请先添加要压缩的视频。');
      return;
    }
    setState(() {
      _processing = true;
      _compressError = null;
    });
    var success = 0;
    final failures = <String>[];
    try {
      final items = List<VideoItem>.from(_compressItems);
      final passwords = await VideoToolUi.collectPasswords(context, items);
      if (!mounted) {
        return;
      }
      final provider = context.read<VideoListProvider>();
      for (final video in items) {
        if (!mounted) {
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
            if (mounted) {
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
      if (!mounted) {
        return;
      }
      if (failures.isEmpty && success > 0) {
        AppSnackBar.show(context, '压缩完成，已保存 $success 个新视频');
      } else if (failures.isNotEmpty) {
        setState(() => _compressError = failures.join('；'));
      }
    } on VideoToolException catch (e) {
      if (!mounted) {
        return;
      }
      if (e.code == VideoToolErrorMapper.cancelled) {
        VideoToolUi.showCancelled(context);
      } else {
        setState(() => _compressError = e.message);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _compressError = VideoToolErrorMapper.messageFor(
            VideoToolErrorMapper.unknown,
            detail: e.toString(),
          );
        });
      }
    } finally {
      if (mounted) {
        setState(() => _processing = false);
      }
    }
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    if (_processing || _tab != _mergeTab || _trimSource == null) {
      return KeyEventResult.ignored;
    }
    final primary = FocusManager.instance.primaryFocus;
    if (primary != null && primary.context?.widget is EditableText) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft) {
      _nudgeCurrent(-1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _nudgeCurrent(1);
      return KeyEventResult.handled;
    }
    if (!_keyboardShortcuts) {
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.keyA) {
      _snapHandle(true);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyD) {
      _snapHandle(false);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyS) {
      _togglePlay();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.space || key == LogicalKeyboardKey.enter) {
      _cutToMergeList();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void dispose() {
    _openGen++;
    _controller?.removeListener(_onTick);
    unawaited(_session?.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final selectedCount = _clips.where((clip) => clip.selected).length;
    return Scaffold(
      appBar: AppBar(title: const Text('视频工具')),
      body: SafeArea(
        child: Focus(
          autofocus: true,
          onKeyEvent: _onKeyEvent,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.spacing4,
              AppSpacing.spacing2,
              AppSpacing.spacing4,
              AppSpacing.spacing6,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '片段一次合并成一个视频 · 压缩保留原文件',
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                    fontSize: AppFontSize.xs,
                  ),
                ),
                const SizedBox(height: AppSpacing.spacing3),
                _buildTabs(context, selectedCount),
                const SizedBox(height: AppSpacing.spacing3),
                if (_tab == _mergeTab)
                  ..._buildMergeTab(context)
                else
                  _buildCompressTab(context),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTabs(BuildContext context, int selectedCount) {
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
        ),
      ),
      child: Row(
        children: [
          Expanded(child: _tabButton(context, _mergeTab, '分割合并', selectedCount)),
          Expanded(
            child: _tabButton(context, _compressTab, '压缩', _compressItems.length),
          ),
        ],
      ),
    );
  }

  Widget _tabButton(
    BuildContext context,
    int index,
    String label,
    int badgeCount,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    final active = _tab == index;
    return InkWell(
      onTap: () => setState(() {
        _tab = index;
        _trimError = null;
      }),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.spacing3),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: active ? colorScheme.primary : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              label,
              style: TextStyle(
                color: active ? colorScheme.primary : colorScheme.onSurfaceVariant,
                fontSize: AppFontSize.compact,
                fontWeight: active ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
            if (badgeCount > 0) ...[
              const SizedBox(width: AppSpacing.spacing1),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.spacing1,
                  vertical: AppSpacing.badgeVertical,
                ),
                decoration: BoxDecoration(
                  color: active
                      ? colorScheme.primary
                      : colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(AppSpacing.spacing3),
                ),
                child: Text(
                  '$badgeCount',
                  style: TextStyle(
                    color: active
                        ? colorScheme.onPrimary
                        : colorScheme.onSurfaceVariant,
                    fontSize: AppFontSize.xs,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _buildMergeTab(BuildContext context) {
    final source = _trimSource;
    return [
      if (source != null) ...[
        _buildExpandedPreview(context, source),
        const SizedBox(height: AppSpacing.spacing3),
      ] else ...[
        _buildEmptySource(context),
        const SizedBox(height: AppSpacing.spacing3),
      ],
      _buildClipPanel(context),
    ];
  }

  Widget _buildEmptySource(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.spacing4),
      decoration: BoxDecoration(
        border: Border.all(color: colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(AppSpacing.spacing2),
        color: colorScheme.surface,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '当前未选择视频',
            style: textTheme.titleSmall?.copyWith(fontSize: AppFontSize.compact),
          ),
          const SizedBox(height: AppSpacing.spacing1),
          Text(
            _clips.isNotEmpty
                ? '添加一个视频即可继续裁剪；下方片段列表会保留。'
                : '添加一个视频，在时间轴上拖出要保留的范围。',
            style: textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
              fontSize: AppFontSize.xs,
            ),
          ),
          if (_previewError != null) ...[
            const SizedBox(height: AppSpacing.spacing2),
            Text(
              _previewError!,
              style: textTheme.bodySmall?.copyWith(color: colorScheme.error),
            ),
          ],
          const SizedBox(height: AppSpacing.spacing3),
          FilledButton(
            onPressed: _processing || _previewLoading ? null : _pickSource,
            child: Text(_previewLoading ? '正在读取视频…' : '添加视频 / 切片段'),
          ),
        ],
      ),
    );
  }

  Widget _buildExpandedPreview(BuildContext context, VideoItem source) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final hintStyle = textTheme.bodySmall?.copyWith(
      color: colorScheme.onSurfaceVariant,
      fontSize: AppFontSize.xs,
    );
    final canEdit = !_previewLoading &&
        _durationMs >= VideoToolsConfig.cropMinDurationMs &&
        !_processing;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        border: Border.all(color: colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(AppSpacing.spacing2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          VideoPreviewStage(
            controller: _controller,
            loading: _previewLoading,
            decryptProgress: _decryptProgress,
            error: _previewError,
            onTapVideo: _togglePlay,
          ),
          if (!_previewLoading && _previewError == null)
            PreviewPlayerBar(
              source: source,
              playing: _isPlaying,
              enabled: _controller != null,
              positionMs: _positionMs,
              durationMs: _durationMs,
              onSeekStart: () => _seekTo(_trimStartMs),
              onTogglePlay: _togglePlay,
              onSeekEnd: () => _seekTo(_trimEndMs),
              onReplace: _pickSource,
              onClear: _clearSource,
            ),
          if (_previewSwitchError != null)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.spacing3,
                vertical: AppSpacing.spacing2,
              ),
              child: Text(
                _previewSwitchError!,
                style: textTheme.bodySmall?.copyWith(color: colorScheme.error),
              ),
            ),
          Padding(
            padding: const EdgeInsets.all(AppSpacing.spacing3),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TrimRangeEditor(
                  durationMs: _durationMs,
                  startMs: _trimStartMs,
                  endMs: _trimEndMs,
                  currentMs: _positionMs,
                  enabled: canEdit,
                  onChanged: _onEditorChanged,
                  onError: (message) {
                    if (mounted) {
                      setState(() => _trimError = message);
                    }
                  },
                ),
                const SizedBox(height: AppSpacing.spacing2),
                TrimToolbar(
                  pauseOnScrub: _pauseOnScrub,
                  onPauseOnScrubChanged: (value) =>
                      setState(() => _pauseOnScrub = value),
                  fineTrimRow: _fineTrimRow,
                  onFineTrimRowChanged: (value) =>
                      setState(() => _fineTrimRow = value),
                  keyboardShortcuts: _keyboardShortcuts,
                  onKeyboardShortcutsChanged: (value) =>
                      setState(() => _keyboardShortcuts = value),
                  showShortcutToggle: MediaQuery.sizeOf(context).width >= 680,
                  stepSeconds: _trimStepSeconds,
                  onStepSecondsChanged: (value) =>
                      setState(() => _trimStepSeconds = value),
                  onNudge: _nudgeCurrent,
                  onSnapStart: () => _snapHandle(true),
                  onSnapEnd: () => _snapHandle(false),
                  enabled: canEdit,
                ),
                const SizedBox(height: AppSpacing.spacing2),
                TrimRangeBar(
                  durationMs: _durationMs,
                  startMs: _trimStartMs,
                  endMs: _trimEndMs,
                  positionMs: _positionMs,
                  fineTwoRows: _fineTrimRow,
                  pauseOnScrub: _pauseOnScrub,
                  enabled: canEdit,
                  onRangeChanged: _onRangeChanged,
                  onSeek: _seekTo,
                  onRequestPause: _pausePreview,
                ),
                const SizedBox(height: AppSpacing.spacing2),
                Text(
                  '拖动手柄改范围并预览，按住 Shift 精细拖动；轨道点击或拖动定位。',
                  style: hintStyle,
                ),
                if (_fineTrimRow)
                  Text(
                    '精细调节把一条时间轴按先后折成两行：上行前半段、下行后半段，'
                    '起点和终点仍是同一对手柄，拖到行尾会自动换到另一行继续。',
                    style: hintStyle,
                  ),
                if (_trimError != null)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.spacing2),
                    child: Text(
                      _trimError!,
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.error,
                      ),
                    ),
                  ),
                const SizedBox(height: AppSpacing.spacing3),
                Wrap(
                  spacing: AppSpacing.spacing2,
                  runSpacing: AppSpacing.spacing2,
                  children: [
                    FilledButton.icon(
                      onPressed: _canCut ? _cutToMergeList : null,
                      icon: const Icon(
                        Icons.content_cut_rounded,
                        size: AppSizes.iconXs,
                      ),
                      label: const Text('裁切到列表'),
                    ),
                    OutlinedButton(
                      onPressed: canEdit ? _selectWholeSource : null,
                      child: const Text('选择整段'),
                    ),
                  ],
                ),
                if (_trimNotice.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.spacing2),
                    child: Text(
                      _trimNotice,
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurface,
                        fontSize: AppFontSize.xs,
                      ),
                    ),
                  ),
                if (_cutDisabledReason != null && _trimEndMs > _trimStartMs)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.spacing1),
                    child: Text(
                      _cutDisabledReason!,
                      style: hintStyle,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildClipPanel(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final selected = _clips.where((clip) => clip.selected).toList();
    final selectedDuration = selected.fold<int>(
      0,
      (sum, clip) => sum + clip.lengthMs,
    );
    final showSource = _clips.map((clip) => clip.video.id).toSet().length > 1;
    final folderLabel = selected.isEmpty
        ? '尚未选择片段'
        : (selected.first.video.folderName ?? '根目录');
    final previewName = selected.isEmpty
        ? null
        : VideoToolNaming.mergeName(
            selected.first.video.displayName,
            DateTime.now(),
          );
    return Container(
      padding: const EdgeInsets.all(AppSpacing.spacing4),
      decoration: BoxDecoration(
        border: Border.all(color: colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(AppSpacing.spacing2),
        color: colorScheme.surface,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _clips.isEmpty ? '片段列表' : '片段列表  ${_clips.length} 段',
            style: textTheme.titleSmall?.copyWith(fontSize: AppFontSize.compact),
          ),
          if (_clips.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.spacing1),
            Text(
              '勾选要合并的片段，可调整顺序或删除。',
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
                fontSize: AppFontSize.xs,
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.spacing2),
          if (_mergeError != null)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.spacing2),
              child: Text(
                _mergeError!,
                style: textTheme.bodySmall?.copyWith(color: colorScheme.error),
              ),
            ),
          if (_clips.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.spacing4),
              child: Text(
                '列表里还没有片段。在上面的时间轴选好范围，点“裁切到列表”。',
                textAlign: TextAlign.center,
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            )
          else
            MergeClipList(
              clips: _clips,
              showSource: showSource,
              enabled: !_processing,
              onToggle: _toggleClip,
              onMoveUp: (index) => _moveClip(index, -1),
              onMoveDown: (index) => _moveClip(index, 1),
              onRemove: _removeClip,
            ),
          const SizedBox(height: AppSpacing.spacing3),
          Wrap(
            spacing: AppSpacing.spacing4,
            runSpacing: AppSpacing.spacing2,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.end,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '选中 ${selected.length} 段 · '
                    '${formatVideoToolTime(selectedDuration)}',
                    style: textTheme.bodyMedium?.copyWith(
                      fontSize: AppFontSize.compact,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.spacing1),
                  Text(
                    '按列表顺序生成一个视频；需要精确裁剪或规格不同时重新编码。',
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                      fontSize: AppFontSize.xs,
                    ),
                  ),
                  if (previewName != null)
                    Text(
                      '输出名 $previewName',
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        fontSize: AppFontSize.xs,
                      ),
                    ),
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '保存到',
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                      fontSize: AppFontSize.xs,
                    ),
                  ),
                  Text(
                    folderLabel,
                    style: textTheme.bodyMedium?.copyWith(
                      fontSize: AppFontSize.compact,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.spacing3),
          FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(AppSizes.playerTouchHeight),
            ),
            onPressed: _processing || selected.isEmpty ? null : _startMerge,
            child: Text(
              _processing
                  ? '正在提交…'
                  : selected.length == 1
                      ? '生成选中片段'
                      : '合并选中片段',
            ),
          ),
          const SizedBox(height: AppSpacing.spacing2),
          Text(
            '只生成一个新文件；失败、取消时不会留下成品或覆盖原视频。',
            textAlign: TextAlign.center,
            style: textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
              fontSize: AppFontSize.xs,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCompressTab(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final source = _trimSource;
    final first = _compressItems.isEmpty ? null : _compressItems.first;
    final atLimit =
        _compressItems.length >= VideoToolsConfig.compressMaxBatch;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (source != null) ...[
          CollapsedPreviewBar(
            source: source,
            playing: _isPlaying,
            positionMs: _positionMs,
            durationMs: _durationMs,
            onTogglePlay: _togglePlay,
            onBackToTrim: () => setState(() => _tab = _mergeTab),
          ),
          const SizedBox(height: AppSpacing.spacing3),
        ],
        Container(
          padding: const EdgeInsets.all(AppSpacing.spacing4),
          decoration: BoxDecoration(
            border: Border.all(color: colorScheme.outlineVariant),
            borderRadius: BorderRadius.circular(AppSpacing.spacing2),
            color: colorScheme.surface,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: AppSpacing.spacing3,
                runSpacing: AppSpacing.spacing2,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '要压缩的视频',
                        style: textTheme.titleSmall
                            ?.copyWith(fontSize: AppFontSize.compact),
                      ),
                      Text(
                        '已选 ${_compressItems.length}/'
                        '${VideoToolsConfig.compressMaxBatch} · '
                        '可一次添加多个，每个视频独立生成新文件，原视频保留。',
                        style: textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                          fontSize: AppFontSize.xs,
                        ),
                      ),
                    ],
                  ),
                  OutlinedButton(
                    onPressed: _processing || atLimit ? null : _addCompressItems,
                    child: const Text('添加视频'),
                  ),
                ],
              ),
              if (_compressError != null)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacing.spacing2),
                  child: Text(
                    _compressError!,
                    style: textTheme.bodySmall
                        ?.copyWith(color: colorScheme.error),
                  ),
                ),
              const SizedBox(height: AppSpacing.spacing3),
              if (_compressItems.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: AppSpacing.spacing4,
                  ),
                  child: Text(
                    '还没有要压缩的视频。',
                    textAlign: TextAlign.center,
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                )
              else
                for (var i = 0; i < _compressItems.length; i++)
                  _buildCompressRow(context, i),
              const SizedBox(height: AppSpacing.spacing3),
              const Divider(height: 1),
              const SizedBox(height: AppSpacing.spacing3),
              Text(
                '压缩设置',
                style: textTheme.titleSmall
                    ?.copyWith(fontSize: AppFontSize.compact),
              ),
              const SizedBox(height: AppSpacing.spacing2),
              CompressOptionsPanel(
                options: _compressOptions,
                durationMs: first?.durationMs,
                sourceWidth: first?.videoWidth,
                sourceHeight: first?.videoHeight,
                onChanged: (options) =>
                    setState(() => _compressOptions = options),
              ),
              const SizedBox(height: AppSpacing.spacing3),
              Text(
                '输出固定为 MP4，保存为新的加密视频并保留原视频；仅支持缩小分辨率。',
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  fontSize: AppFontSize.xs,
                ),
              ),
              const SizedBox(height: AppSpacing.spacing3),
              FilledButton(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(AppSizes.playerTouchHeight),
                ),
                onPressed: _processing || _compressItems.isEmpty
                    ? null
                    : _startCompress,
                child: Text(
                  _processing
                      ? '正在提交…'
                      : _compressItems.length > 1
                          ? '开始压缩 ${_compressItems.length} 个视频'
                          : '开始压缩',
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCompressRow(BuildContext context, int index) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final video = _compressItems[index];
    final meta = [
      if (video.durationLabel != null) video.durationLabel!,
      if (video.resolutionLabel != null) video.resolutionLabel!,
      video.formattedSize,
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.spacing1),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  video.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodyMedium
                      ?.copyWith(fontSize: AppFontSize.compact),
                ),
                if (meta.isNotEmpty)
                  Text(
                    meta,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                      fontSize: AppFontSize.xs,
                    ),
                  ),
              ],
            ),
          ),
          TextButton(
            onPressed: _processing
                ? null
                : () => setState(() {
                      _compressItems.removeAt(index);
                      _compressError = null;
                    }),
            child: const Text('移除'),
          ),
        ],
      ),
    );
  }
}
