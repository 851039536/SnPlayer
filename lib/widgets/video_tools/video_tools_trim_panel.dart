// lib/widgets/video_tools/video_tools_trim_panel.dart — 分割合并裁剪面板（预览/时间轴/裁切到列表）

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../config/video_tools.dart';
import '../../models/video_crop_range.dart';
import '../../models/video_item.dart';
import '../../models/video_tool_options.dart';
import '../../theme/app_font_size.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_sizes.dart';
import '../../theme/app_spacing.dart';
import '../../utils/video_tool_time.dart';
import 'trim_range_bar.dart';
import 'trim_toolbar.dart';
import 'video_preview_dock.dart';
import 'video_tools_trim_help.dart';
import 'video_tool_panel_card.dart';

/// 未选择视频时的空态编辑区
class VideoToolsEmptySourceCard extends StatelessWidget {
  final int clipCount;
  final String? previewError;
  final bool loading;
  final bool processing;
  final VoidCallback onPick;

  const VideoToolsEmptySourceCard({
    super.key,
    required this.clipCount,
    this.previewError,
    required this.loading,
    required this.processing,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return VideoToolPanelCard(
      title: '当前未选择视频',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            clipCount > 0 ? '添加一个视频即可继续裁剪；下方片段列表会保留。' : '添加一个视频，在时间轴上拖出要保留的范围。',
            style: textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
              fontSize: AppFontSize.xs,
            ),
          ),
          if (previewError != null) ...[
            const SizedBox(height: AppSpacing.spacing2),
            Text(
              previewError!,
              style: textTheme.bodySmall?.copyWith(color: colorScheme.error),
            ),
          ],
          const SizedBox(height: AppSpacing.spacing3),
          FilledButton(
            onPressed: processing || loading ? null : onPick,
            child: Text(loading ? '正在读取视频…' : '添加视频 / 切片段'),
          ),
        ],
      ),
    );
  }
}

/// 分割合并裁剪面板
class VideoToolsTrimPanel extends StatefulWidget {
  final VideoItem source;
  final VideoPlayerController? controller;
  final bool loading;
  final double? decryptProgress;
  final String? error;
  final String? switchError;
  final bool playing;
  final int positionMs;
  final int durationMs;
  final int trimStartMs;
  final int trimEndMs;
  final bool fineTwoRows;
  final bool pauseOnScrub;
  final bool keyboardShortcuts;
  final int stepSeconds;
  final String? trimError;
  final String trimNotice;
  final String? keyframeNotice;
  final String? cutDisabledReason;
  final bool canCut;
  final bool processing;
  final VideoTrimMode trimMode;
  final ValueChanged<VideoTrimMode>? onTrimModeChanged;
  final ValueChanged<VideoCropRange> onRangeChanged;
  final VoidCallback? onRangeCommitted;
  final ValueChanged<bool> onPauseOnScrubChanged;
  final ValueChanged<bool> onFineTrimRowChanged;
  final ValueChanged<bool> onKeyboardShortcutsChanged;
  final ValueChanged<int> onStepSecondsChanged;
  final ValueChanged<int> onNudge;
  final VoidCallback onSnapStart;
  final VoidCallback onSnapEnd;
  final ValueChanged<int> onSeek;
  final VoidCallback onRequestPause;
  final VoidCallback onTogglePlay;
  final VoidCallback? onReplace;
  final VoidCallback? onClear;
  final VoidCallback onCut;
  final VoidCallback onSelectWhole;

  /// 播放位置的高频通知源；提供后仅播放条与时间轴跟随它重建
  final ValueListenable<int>? positionListenable;

  /// 快速模式起点吸附是否在途
  final bool snapping;

  /// 时间轴拖动即将开始（作废在途吸附）
  final VoidCallback? onDragStarted;

  const VideoToolsTrimPanel({
    super.key,
    required this.source,
    required this.controller,
    required this.loading,
    this.decryptProgress,
    this.error,
    this.switchError,
    required this.playing,
    required this.positionMs,
    required this.durationMs,
    required this.trimStartMs,
    required this.trimEndMs,
    required this.fineTwoRows,
    required this.pauseOnScrub,
    required this.keyboardShortcuts,
    required this.stepSeconds,
    this.trimError,
    required this.trimNotice,
    this.keyframeNotice,
    this.cutDisabledReason,
    required this.canCut,
    required this.processing,
    required this.trimMode,
    this.onTrimModeChanged,
    required this.onRangeChanged,
    this.onRangeCommitted,
    required this.onPauseOnScrubChanged,
    required this.onFineTrimRowChanged,
    required this.onKeyboardShortcutsChanged,
    required this.onStepSecondsChanged,
    required this.onNudge,
    required this.onSnapStart,
    required this.onSnapEnd,
    required this.onSeek,
    required this.onRequestPause,
    required this.onTogglePlay,
    this.onReplace,
    this.onClear,
    required this.onCut,
    required this.onSelectWhole,
    this.positionListenable,
    this.snapping = false,
    this.onDragStarted,
  });

  @override
  State<VideoToolsTrimPanel> createState() => _VideoToolsTrimPanelState();
}

class _VideoToolsTrimPanelState extends State<VideoToolsTrimPanel> {
  /// 拖动中的临时区间（只驱动起止读数，不提交工作流）
  final ValueNotifier<VideoCropRange?> _rangePreview =
      ValueNotifier<VideoCropRange?>(null);

  @override
  void didUpdateWidget(covariant VideoToolsTrimPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final widget = this.widget;
    final committedChanged = oldWidget.trimStartMs != widget.trimStartMs ||
        oldWidget.trimEndMs != widget.trimEndMs ||
        oldWidget.durationMs != widget.durationMs;
    final editingAborted = oldWidget.loading != widget.loading ||
        oldWidget.processing != widget.processing ||
        oldWidget.source.id != widget.source.id;
    if ((committedChanged || editingAborted) &&
        _rangePreview.value != null) {
      _rangePreview.value = null;
    }
  }

  @override
  void dispose() {
    _rangePreview.dispose();
    super.dispose();
  }

  void _onRangePreview(VideoCropRange range) {
    _rangePreview.value = range;
  }

  void _onRangeChanged(VideoCropRange range) {
    _rangePreview.value = null;
    widget.onRangeChanged(range);
  }

  /// 用高频位置通知源构建局部子树；未提供时退化为静态值
  Widget _withPosition(Widget Function(int positionMs) builder) {
    final listenable = widget.positionListenable;
    if (listenable == null) {
      return builder(widget.positionMs);
    }
    return ValueListenableBuilder<int>(
      valueListenable: listenable,
      builder: (context, positionMs, _) => builder(positionMs),
    );
  }

  @override
  Widget build(BuildContext context) {
    final widget = this.widget;
    final textTheme = Theme.of(context).textTheme;
    final hintStyle = textTheme.bodySmall?.copyWith(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
      fontSize: AppFontSize.xs,
    );
    final canEdit = !widget.loading &&
        widget.durationMs >= VideoToolsConfig.cropMinDurationMs &&
        !widget.processing;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          VideoPreviewStage(
            controller: widget.controller,
            loading: widget.loading,
            decryptProgress: widget.decryptProgress,
            error: widget.error,
            onTapVideo: widget.onTogglePlay,
          ),
          if (!widget.loading && widget.error == null)
            _withPosition(
              (positionMs) => PreviewPlayerBar(
                source: widget.source,
                playing: widget.playing,
                enabled: widget.controller != null,
                positionMs: positionMs,
                durationMs: widget.durationMs,
                onSeekStart: () => widget.onSeek(widget.trimStartMs),
                onTogglePlay: widget.onTogglePlay,
                onSeekEnd: () => widget.onSeek(widget.trimEndMs),
                onReplace: widget.onReplace,
                onClear: widget.onClear,
              ),
            ),
          if (widget.switchError != null)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.spacing3,
                vertical: AppSpacing.spacing2,
              ),
              child: Text(
                widget.switchError!,
                style: textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.all(AppSpacing.spacing3),
            child: _buildEditor(context, hintStyle, canEdit),
          ),
        ],
      ),
    );
  }

  Widget _buildEditor(
    BuildContext context,
    TextStyle? hintStyle,
    bool canEdit,
  ) {
    final widget = this.widget;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Text(
              '模式',
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
                fontSize: AppFontSize.xs,
              ),
            ),
            const SizedBox(width: AppSpacing.spacing2),
            for (final mode in VideoTrimMode.values) ...[
              ChoiceChip(
                label: Text(mode.label),
                selected: mode == widget.trimMode,
                showCheckmark: false,
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                labelPadding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.spacing1,
                ),
                onSelected: canEdit
                    ? (_) => widget.onTrimModeChanged?.call(mode)
                    : null,
              ),
              const SizedBox(width: AppSpacing.spacing2),
            ],
            IconButton(
              tooltip: '裁剪说明',
              padding: EdgeInsets.zero,
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(
                minWidth: AppSizes.iconButtonXs,
                minHeight: AppSizes.iconButtonXs,
              ),
              iconSize: AppSizes.iconSm,
              color: colorScheme.onSurfaceVariant,
              onPressed: () => _showTrimHelp(context),
              icon: const Icon(Icons.help_outline_rounded),
            ),
            const SizedBox(width: AppSpacing.spacing2),
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: ValueListenableBuilder<VideoCropRange?>(
                  valueListenable: _rangePreview,
                  builder: (context, draft, _) {
                    final start = draft?.startMs ?? widget.trimStartMs;
                    final end = draft?.endMs ?? widget.trimEndMs;
                    return Text(
                      '${formatVideoToolDuration(start)} → '
                      '${formatVideoToolDuration(end)}',
                      style: TextStyle(
                        color: colorScheme.onSurface,
                        fontSize: AppFontSize.xs,
                        fontWeight: FontWeight.w600,
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.spacing2),
        // 时间轴紧跟起止读数：数值与拖动手柄在同一屏区，便于对照
        _withPosition(
          (positionMs) => TrimRangeBar(
            durationMs: widget.durationMs,
            startMs: widget.trimStartMs,
            endMs: widget.trimEndMs,
            positionMs: positionMs,
            fineTwoRows: widget.fineTwoRows,
            pauseOnScrub: widget.pauseOnScrub,
            enabled: canEdit,
            onRangeChanged: _onRangeChanged,
            onRangePreview: _onRangePreview,
            onDragStarted: widget.onDragStarted,
            onRangeCommitted: widget.onRangeCommitted,
            onSeek: widget.onSeek,
            onRequestPause: widget.onRequestPause,
          ),
        ),
        const SizedBox(height: AppSpacing.spacing2),
        // 步进定位/设为起止紧贴时间轴，偏好开关排在第二行
        TrimToolbar(
          pauseOnScrub: widget.pauseOnScrub,
          onPauseOnScrubChanged: widget.onPauseOnScrubChanged,
          fineTrimRow: widget.fineTwoRows,
          onFineTrimRowChanged: widget.onFineTrimRowChanged,
          keyboardShortcuts: widget.keyboardShortcuts,
          onKeyboardShortcutsChanged: widget.onKeyboardShortcutsChanged,
          showShortcutToggle: MediaQuery.sizeOf(context).width >= 680,
          stepSeconds: widget.stepSeconds,
          onStepSecondsChanged: widget.onStepSecondsChanged,
          onNudge: widget.onNudge,
          onSnapStart: widget.onSnapStart,
          onSnapEnd: widget.onSnapEnd,
          enabled: canEdit,
        ),
        if (widget.trimError != null)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.spacing2),
            child: Text(
              widget.trimError!,
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.error,
              ),
            ),
          ),
        const SizedBox(height: AppSpacing.spacing3),
        // 主操作整行：裁切到列表占主宽度，选择整段为等高次按钮
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(
                    AppSizes.playerTouchHeight,
                  ),
                ),
                onPressed:
                    widget.canCut && !widget.loading ? widget.onCut : null,
                icon: const Icon(
                  Icons.content_cut_rounded,
                  size: AppSizes.iconXs,
                ),
                label: const Text('裁切到列表'),
              ),
            ),
            const SizedBox(width: AppSpacing.spacing2),
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(
                  0,
                  AppSizes.playerTouchHeight,
                ),
              ),
              onPressed: canEdit ? widget.onSelectWhole : null,
              child: const Text('选择整段'),
            ),
          ],
        ),
        if (widget.trimNotice.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.spacing2),
            child: Text(
              widget.trimNotice,
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurface,
                fontSize: AppFontSize.xs,
              ),
            ),
          ),
        if (widget.snapping)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.spacing2),
            child: Text('正在吸附到关键帧…', style: hintStyle),
          ),
        if (widget.keyframeNotice != null)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.spacing2),
            child: Text(widget.keyframeNotice!, style: hintStyle),
          ),
        if (widget.cutDisabledReason != null &&
            widget.trimEndMs > widget.trimStartMs)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.spacing1),
            child: Text(widget.cutDisabledReason!, style: hintStyle),
          ),
      ],
    );
  }

  void _showTrimHelp(BuildContext context) {
    showTrimHelpDialog(context);
  }
}
