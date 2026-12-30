// lib/widgets/video_tools/video_tools_trim_panel.dart — 分割合并裁剪面板（预览/时间轴/裁切到列表）

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../config/video_tools.dart';
import '../../models/video_crop_range.dart';
import '../../models/video_item.dart';
import '../../models/video_tool_options.dart';
import '../../theme/app_font_size.dart';
import '../../theme/app_sizes.dart';
import '../../theme/app_spacing.dart';
import 'trim_range_bar.dart';
import 'trim_range_editor.dart';
import 'trim_toolbar.dart';
import 'video_preview_dock.dart';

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
            clipCount > 0
                ? '添加一个视频即可继续裁剪；下方片段列表会保留。'
                : '添加一个视频，在时间轴上拖出要保留的范围。',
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
class VideoToolsTrimPanel extends StatelessWidget {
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
  final String trimStartText;
  final String trimEndText;
  final int trimDraftRevision;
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
  final void Function(bool isStart, String text) onTrimDraftChanged;
  final void Function(bool isStart, String text) onTrimCommitField;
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
  final VoidCallback onReplace;
  final VoidCallback onClear;
  final VoidCallback onCut;
  final VoidCallback onSelectWhole;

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
    required this.trimStartText,
    required this.trimEndText,
    required this.trimDraftRevision,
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
    required this.onTrimDraftChanged,
    required this.onTrimCommitField,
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
    required this.onReplace,
    required this.onClear,
    required this.onCut,
    required this.onSelectWhole,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final hintStyle = textTheme.bodySmall?.copyWith(
      color: colorScheme.onSurfaceVariant,
      fontSize: AppFontSize.xs,
    );
    final canEdit = !loading &&
        durationMs >= VideoToolsConfig.cropMinDurationMs &&
        !processing;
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
            controller: controller,
            loading: loading,
            decryptProgress: decryptProgress,
            error: error,
            onTapVideo: onTogglePlay,
          ),
          if (!loading && error == null)
            PreviewPlayerBar(
              source: source,
              playing: playing,
              enabled: controller != null,
              positionMs: positionMs,
              durationMs: durationMs,
              onSeekStart: () => onSeek(trimStartMs),
              onTogglePlay: onTogglePlay,
              onSeekEnd: () => onSeek(trimEndMs),
              onReplace: onReplace,
              onClear: onClear,
            ),
          if (switchError != null)
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.spacing3,
                vertical: AppSpacing.spacing2,
              ),
              child: Text(
                switchError!,
                style: textTheme.bodySmall?.copyWith(color: colorScheme.error),
              ),
            ),
          Padding(
            padding: const EdgeInsets.all(AppSpacing.spacing3),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: AppSpacing.spacing2,
                  runSpacing: AppSpacing.spacing2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '裁剪模式',
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        fontSize: AppFontSize.xs,
                      ),
                    ),
                    for (final mode in VideoTrimMode.values)
                      ChoiceChip(
                        label: Text(mode.label),
                        selected: mode == trimMode,
                        visualDensity: VisualDensity.compact,
                        onSelected: canEdit
                            ? (_) => onTrimModeChanged?.call(mode)
                            : null,
                      ),
                  ],
                ),
                if (trimMode.isFast)
                  Text(
                    '快速模式按关键帧切割、不重编码，速度快且画质无损；'
                    '起点会吸附到最近的关键帧（可能偏差几秒）。不支持流拷贝的编码会提示切换「精确（重编码）」。',
                    style: hintStyle,
                  ),
                const SizedBox(height: AppSpacing.spacing2),
                TrimRangeEditor(
                  startMs: trimStartMs,
                  endMs: trimEndMs,
                  startText: trimStartText,
                  endText: trimEndText,
                  draftRevision: trimDraftRevision,
                  currentMs: positionMs,
                  enabled: canEdit,
                  onDraftChanged: onTrimDraftChanged,
                  onCommitField: onTrimCommitField,
                ),
                const SizedBox(height: AppSpacing.spacing2),
                TrimToolbar(
                  pauseOnScrub: pauseOnScrub,
                  onPauseOnScrubChanged: onPauseOnScrubChanged,
                  fineTrimRow: fineTwoRows,
                  onFineTrimRowChanged: onFineTrimRowChanged,
                  keyboardShortcuts: keyboardShortcuts,
                  onKeyboardShortcutsChanged: onKeyboardShortcutsChanged,
                  showShortcutToggle: MediaQuery.sizeOf(context).width >= 680,
                  stepSeconds: stepSeconds,
                  onStepSecondsChanged: onStepSecondsChanged,
                  onNudge: onNudge,
                  onSnapStart: onSnapStart,
                  onSnapEnd: onSnapEnd,
                  enabled: canEdit,
                ),
                const SizedBox(height: AppSpacing.spacing2),
                TrimRangeBar(
                  durationMs: durationMs,
                  startMs: trimStartMs,
                  endMs: trimEndMs,
                  positionMs: positionMs,
                  fineTwoRows: fineTwoRows,
                  pauseOnScrub: pauseOnScrub,
                  enabled: canEdit,
                  onRangeChanged: onRangeChanged,
                  onRangeCommitted: onRangeCommitted,
                  onSeek: onSeek,
                  onRequestPause: onRequestPause,
                ),
                const SizedBox(height: AppSpacing.spacing2),
                Text(
                  '拖动手柄改范围并预览，按住 Shift 精细拖动；轨道点击或拖动定位。',
                  style: hintStyle,
                ),
                if (fineTwoRows)
                  Text(
                    '精细调节把一条时间轴按先后折成两行：上行前半段、下行后半段，'
                    '起点和终点仍是同一对手柄，拖到行尾会自动换到另一行继续。',
                    style: hintStyle,
                  ),
                if (trimError != null)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.spacing2),
                    child: Text(
                      trimError!,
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
                      onPressed: canCut && !loading ? onCut : null,
                      icon: const Icon(
                        Icons.content_cut_rounded,
                        size: AppSizes.iconXs,
                      ),
                      label: const Text('裁切到列表'),
                    ),
                    OutlinedButton(
                      onPressed: canEdit ? onSelectWhole : null,
                      child: const Text('选择整段'),
                    ),
                  ],
                ),
                if (trimNotice.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.spacing2),
                    child: Text(
                      trimNotice,
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurface,
                        fontSize: AppFontSize.xs,
                      ),
                    ),
                  ),
                if (keyframeNotice != null)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.spacing2),
                    child: Text(keyframeNotice!, style: hintStyle),
                  ),
                if (cutDisabledReason != null && trimEndMs > trimStartMs)
                  Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.spacing1),
                    child: Text(cutDisabledReason!, style: hintStyle),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
