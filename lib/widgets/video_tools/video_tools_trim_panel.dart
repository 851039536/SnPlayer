// lib/widgets/video_tools/video_tools_trim_panel.dart — 分割合并裁剪面板（预览/时间轴/裁切到列表）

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
import '../app_dialog.dart';
import 'trim_range_bar.dart';
import 'trim_toolbar.dart';
import 'video_preview_dock.dart';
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
        borderRadius: BorderRadius.circular(AppRadius.card),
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
                        selected: mode == trimMode,
                        showCheckmark: false,
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        labelPadding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.spacing1,
                        ),
                        onSelected: canEdit
                            ? (_) => onTrimModeChanged?.call(mode)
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
                        child: Text(
                          '${formatVideoToolDuration(trimStartMs)} → '
                          '${formatVideoToolDuration(trimEndMs)}',
                          style: TextStyle(
                            color: colorScheme.onSurface,
                            fontSize: AppFontSize.xs,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.spacing2),
                // 时间轴紧跟起止读数：数值与拖动手柄在同一屏区，便于对照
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
                // 步进定位/设为起止紧贴时间轴，偏好开关排在第二行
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
                        onPressed: canCut && !loading ? onCut : null,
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

  void _showTrimHelp(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final titleStyle = TextStyle(
      color: colorScheme.onSurface,
      fontSize: AppFontSize.compact,
      fontWeight: FontWeight.w600,
    );
    final bodyStyle = TextStyle(
      color: colorScheme.onSurfaceVariant,
      fontSize: AppFontSize.xs,
      height: 1.5,
    );
    Widget section(String title, String body) {
      return Padding(
        padding: const EdgeInsets.only(bottom: AppSpacing.spacing3),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: titleStyle),
            const SizedBox(height: AppSpacing.spacing1),
            Text(body, style: bodyStyle),
          ],
        ),
      );
    }

    showDialog<void>(
      context: context,
      builder: (dialogContext) => AppDialog.build(
        dialogContext,
        title: '裁剪说明',
        icon: Icons.help_outline_rounded,
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              section(
                '快速（关键帧对齐）',
                '按关键帧切割、不重编码，速度快且画质无损；起点会吸附到最近的关键帧（可能偏差几秒）。'
                '不支持流拷贝的编码会提示切换精确模式。',
              ),
              section(
                '精确（重编码）',
                '逐帧重编码，起止位置精确到画面帧，速度较慢且画质有轻微损失。',
              ),
              section(
                '时间轴操作',
                '拖动手柄改范围并预览，按住 Shift 精细拖动；轨道点击或拖动定位。',
              ),
              section(
                '精细调节（两行）',
                '把一条时间轴按先后折成两行：上行前半段、下行后半段，'
                '起点和终点仍是同一对手柄，拖到行尾会自动换到另一行继续。',
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }
}
