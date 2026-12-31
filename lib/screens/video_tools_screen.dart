// lib/screens/video_tools_screen.dart — 视频工具统一页（分割合并/压缩、常驻预览、裁剪时间轴与片段草稿）

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../config/video_tools.dart';
import '../models/video_item.dart';
import '../providers/video_list_provider.dart';
import '../services/compress_options_store.dart';
import '../services/video_tool_validation.dart';
import '../theme/app_font_size.dart';
import '../theme/app_spacing.dart';
import '../utils/video_tool_errors.dart';
import '../widgets/local_video_picker_sheet.dart';
import '../widgets/video_tools/video_preview_dock.dart';
import '../widgets/video_tools/video_tool_task_banner.dart';
import '../widgets/video_tools/video_tools_clip_panel.dart';
import '../widgets/video_tools/video_tools_compress_panel.dart';
import '../widgets/video_tools/video_tools_tab_bar.dart';
import '../widgets/video_tools/video_tools_trim_panel.dart';
import 'video_tool_ui.dart';
import 'video_tools_preview_controller.dart';
import 'video_tools_workflow.dart';

/// 视频工具统一页
///
/// 分割合并：顶部常驻预览与时间轴选范围，点「裁切到列表」追加草稿片段，
/// 在片段列表勾选/排序后一次生成；压缩：批量添加视频并共用压缩参数。
class VideoToolsScreen extends StatefulWidget {
  final VideoItem? initialVideo;
  final VideoToolsPreviewController? previewController;

  const VideoToolsScreen({
    super.key,
    this.initialVideo,
    this.previewController,
  });

  @override
  State<VideoToolsScreen> createState() => _VideoToolsScreenState();
}

class _VideoToolsScreenState extends State<VideoToolsScreen> {
  static const int _mergeTab = 0;

  late final VideoToolsPreviewController _preview;
  late final bool _ownsPreview;
  late final VideoToolsWorkflow _workflow;
  final FocusNode _rootFocus = FocusNode(debugLabel: 'VideoToolsScreen');
  int _tab = _mergeTab;
  bool _leaveDialogOpen = false;

  /// 离开页面会丢失的未生成内容（片段草稿 / 用户额外加入的压缩队列）
  ///
  /// 卡片入口自动加入的当前视频不计入，避免刚进入未做任何修改就提示；
  /// 后台任务运行中离开由列表页任务横幅继续展示，不拦截。
  bool get _hasUnsavedWork {
    if (_workflow.processing) {
      return false;
    }
    if (_workflow.clips.isNotEmpty) {
      return true;
    }
    // 卡片入口自动加入的当前视频不计入；其余任何用户手动加入的条目都需确认
    final initialId = widget.initialVideo?.id;
    return _workflow.compressItems.any((video) => video.id != initialId);
  }

  @override
  void initState() {
    super.initState();
    _workflow = VideoToolsWorkflow(
      compressOptionsStore: CompressOptionsStore(),
    );
    _ownsPreview = widget.previewController == null;
    _preview = widget.previewController ?? VideoToolsPreviewController();
    _preview.onSourceReady = (video, durationMs) {
      _workflow.setSource(video, durationMs);
    };
    _workflow.onStartSnapped = (snappedMs) => _preview.seekTo(snappedMs);
    final initial = widget.initialVideo;
    if (initial != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _openSource(context, initial, addToCompress: true);
        }
      });
    }
  }

  Future<void> _openSource(
    BuildContext context,
    VideoItem video, {
    bool addToCompress = false,
  }) async {
    if (!context.mounted) {
      return;
    }
    try {
      VideoToolValidation.ensureSupported(video);
    } on VideoToolException catch (e) {
      _preview.setExternalError(e.message);
      await VideoToolUi.showError(context, e);
      return;
    }
    if (addToCompress) {
      // 从视频卡片进入且格式校验通过后，把当前视频关联进压缩队列
      _workflow.addCompressVideos([video]);
    }
    if (video.nameLocked) {
      if (!context.mounted) {
        return;
      }
      final provider = context.read<VideoListProvider>();
      final unlocked =
          await VideoToolUi.ensurePreviewUnlocked(context, video, provider);
      if (!unlocked || !context.mounted) {
        return;
      }
    }
    await _preview.open(video);
  }

  Future<void> _pickSource(BuildContext context) async {
    if (_workflow.processing) {
      return;
    }
    final videos = context.read<VideoListProvider>().videos;
    final picked = await LocalVideoPickerSheet.showSingle(
      context,
      videos: videos,
      validateSingle: (video) {
        try {
          VideoToolValidation.ensureSupported(video);
          return null;
        } on VideoToolException catch (e) {
          return e.message;
        }
      },
    );
    if (picked == null || !context.mounted) {
      return;
    }
    await _openSource(context, picked);
  }

  void _clearSource() {
    if (_workflow.processing) {
      return;
    }
    _preview.clear();
    _workflow.clearTrimSource();
  }

  Future<void> _addCompressItems(BuildContext context) async {
    if (_workflow.processing) {
      return;
    }
    if (_workflow.compressAtLimit) {
      _workflow.setCompressError(
        '一次最多压缩 ${VideoToolsConfig.compressMaxBatch} 个视频，请先移除部分视频。',
      );
      return;
    }
    final videos = context.read<VideoListProvider>().videos;
    final picked = await LocalVideoPickerSheet.showMulti(
      context,
      videos: videos,
      title: '添加要压缩的视频',
      confirmLabel: '添加',
      alreadyAdded: {for (final video in _workflow.compressItems) video.id},
      maxSelection:
          VideoToolsConfig.compressMaxBatch - _workflow.compressItems.length,
    );
    if (picked == null || picked.isEmpty || !context.mounted) {
      return;
    }
    _workflow.addCompressVideos(picked);
  }

  /// 有未生成草稿/压缩队列时，返回前确认一次（防误退丢失）
  Future<void> _confirmLeave() async {
    if (_leaveDialogOpen) {
      return;
    }
    _leaveDialogOpen = true;
    try {
      final leave = await VideoToolUi.confirmLeave(context);
      if (leave && mounted) {
        Navigator.of(context).pop();
      }
    } finally {
      _leaveDialogOpen = false;
    }
  }

  void _switchTab(int index) {
    setState(() {
      _tab = index;
      _workflow.setTrimError(null);
    });
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    // 仅当焦点落在页面根节点（无子控件聚焦）时响应快捷键，
    // 避免抢占按钮上的空格/回车/方向键（按钮自身需要这些键触发）。
    if (FocusManager.instance.primaryFocus != _rootFocus) {
      return KeyEventResult.ignored;
    }
    final workflow = _workflow;
    if (workflow.processing ||
        _preview.loading ||
        _tab != _mergeTab ||
        !_preview.hasSource ||
        workflow.trimSource == null) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft) {
      _preview.seekTo(
        _preview.positionMs - workflow.trimStepSeconds * 1000,
      );
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _preview.seekTo(
        _preview.positionMs + workflow.trimStepSeconds * 1000,
      );
      return KeyEventResult.handled;
    }
    if (!workflow.keyboardShortcuts) {
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.keyA) {
      workflow.snapStart(_preview.positionMs);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyD) {
      workflow.snapEnd(_preview.positionMs);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyS) {
      _preview.togglePlay();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.space || key == LogicalKeyboardKey.enter) {
      if (!workflow.canCut) {
        return KeyEventResult.ignored;
      }
      unawaited(workflow.cutToMergeList());
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void dispose() {
    _preview.onSourceReady = null;
    _workflow.onStartSnapped = null;
    if (_ownsPreview) {
      _preview.dispose();
    }
    _workflow.dispose();
    _rootFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    return PopScope(
      canPop: !_hasUnsavedWork,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          return;
        }
        unawaited(_confirmLeave());
      },
      child: Scaffold(
      appBar: AppBar(title: const Text('视频工具')),
      body: SafeArea(
        child: Focus(
          focusNode: _rootFocus,
          autofocus: true,
          onKeyEvent: _onKeyEvent,
          child: ListenableBuilder(
            listenable: _workflow,
            builder: (context, _) {
              final workflow = _workflow;
              final taskController =
                  context.read<VideoListProvider?>()?.videoToolTask;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (taskController != null)
                    VideoToolTaskBanner(controller: taskController),
                  Expanded(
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
                          VideoToolsTabBar(
                            currentIndex: _tab,
                            mergeCount: workflow.selectedClipCount,
                            compressCount: workflow.compressItems.length,
                            onChanged: _switchTab,
                          ),
                          const SizedBox(height: AppSpacing.spacing3),
                          if (_tab == _mergeTab)
                            _buildMergeTab(context)
                          else
                            _buildCompressTab(context),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
      ),
    );
  }

  Widget _buildMergeTab(BuildContext context) {
    final workflow = _workflow;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 只有裁剪面板依赖预览状态（播放 tick 只重建这一块）；
        // 片段列表只依赖工作流状态，随外层 workflow 监听重建。
        ListenableBuilder(
          listenable: _preview,
          builder: (context, _) => _buildTrimSection(context),
        ),
        VideoToolsClipPanel(
          clips: workflow.clips,
          processing: workflow.processing,
          mergeError: workflow.mergeError,
          nameTimestamp: workflow.clipNameTimestamp,
          onToggle: workflow.toggleClip,
          onMoveUp: (index) => workflow.moveClip(index, -1),
          onMoveDown: (index) => workflow.moveClip(index, 1),
          onRemove: workflow.removeClip,
          onStartMerge: () => workflow.runMerge(
            context,
            context.read<VideoListProvider>().videoTools,
          ),
        ),
      ],
    );
  }

  Widget _buildTrimSection(BuildContext context) {
    final preview = _preview;
    final workflow = _workflow;
    final source = preview.video;
    if (source == null || workflow.trimSource == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          VideoToolsEmptySourceCard(
            clipCount: workflow.clips.length,
            previewError: preview.error,
            loading: preview.loading,
            processing: workflow.processing,
            onPick: () => _pickSource(context),
          ),
          const SizedBox(height: AppSpacing.spacing3),
        ],
      );
    }
    final processing = workflow.processing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        VideoToolsTrimPanel(
          source: source,
          controller: preview.controller,
          loading: preview.loading,
          decryptProgress: preview.decryptProgress,
          error: preview.error,
          switchError: preview.switchError,
          playing: preview.isPlaying,
          positionMs: preview.positionMs,
          positionListenable: preview.positionListenable,
          snapping: workflow.startSnapInFlight,
          onDragStarted: workflow.cancelStartSnap,
          durationMs: preview.durationMs,
          trimStartMs: workflow.trimStartMs,
          trimEndMs: workflow.trimEndMs,
          fineTwoRows: workflow.fineTrimRow,
          pauseOnScrub: workflow.pauseOnScrub,
          keyboardShortcuts: workflow.keyboardShortcuts,
          stepSeconds: workflow.trimStepSeconds,
          trimError: workflow.trimError,
          trimNotice: workflow.trimNotice,
          keyframeNotice: workflow.keyframeUnknownNotice,
          cutDisabledReason: workflow.cutDisabledReason,
          canCut: workflow.canCut,
          processing: processing,
          trimMode: workflow.trimMode,
          onTrimModeChanged: workflow.setTrimMode,
          onRangeChanged: workflow.updateRange,
          onRangeCommitted: workflow.onTrimRangeCommitted,
          onPauseOnScrubChanged: workflow.setPauseOnScrub,
          onFineTrimRowChanged: workflow.setFineTrimRow,
          onKeyboardShortcutsChanged: workflow.setKeyboardShortcuts,
          onStepSecondsChanged: workflow.setStepSeconds,
          onNudge: (direction) => preview.seekTo(
            preview.positionMs + direction * workflow.trimStepSeconds * 1000,
          ),
          onSnapStart: () => workflow.snapStart(preview.positionMs),
          onSnapEnd: () => workflow.snapEnd(preview.positionMs),
          onSeek: preview.seekTo,
          onRequestPause: preview.pause,
          onTogglePlay: preview.togglePlay,
          onReplace: processing ? null : () => _pickSource(context),
          onClear: processing ? null : _clearSource,
          onCut: () => unawaited(workflow.cutToMergeList()),
          onSelectWhole: workflow.selectWhole,
        ),
        const SizedBox(height: AppSpacing.spacing3),
      ],
    );
  }

  Widget _buildCompressTab(BuildContext context) {
    final preview = _preview;
    final workflow = _workflow;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListenableBuilder(
          listenable: preview,
          builder: (context, _) {
            final source = preview.video;
            if (source == null) {
              return const SizedBox.shrink();
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CollapsedPreviewBar(
                  source: source,
                  playing: preview.isPlaying,
                  positionMs: preview.positionMs,
                  positionListenable: preview.positionListenable,
                  durationMs: preview.durationMs,
                  onTogglePlay: preview.togglePlay,
                  onBackToTrim: () => _switchTab(_mergeTab),
                ),
                const SizedBox(height: AppSpacing.spacing3),
              ],
            );
          },
        ),
        VideoToolsCompressPanel(
          items: workflow.compressItems,
          options: workflow.compressOptions,
          error: workflow.compressError,
          notice: workflow.compressNotice,
          processing: workflow.processing,
          onAdd: () => _addCompressItems(context),
          onRemove: workflow.removeCompressAt,
          onOptionsChanged: workflow.setCompressOptions,
          bitrateTouched: workflow.compressBitrateTouched,
          onBitrateTouched: workflow.markCompressBitrateTouched,
          onStart: () => workflow.runCompress(
            context,
            context.read<VideoListProvider>().videoTools,
          ),
        ),
      ],
    );
  }
}
