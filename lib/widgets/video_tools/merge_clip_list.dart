// lib/widgets/video_tools/merge_clip_list.dart — 片段草稿列表（勾选/序号/起止/排序/删除）

import 'package:flutter/material.dart';

import '../../models/video_tool_draft_clip.dart';
import '../../theme/app_font_size.dart';
import '../../theme/app_sizes.dart';
import '../../theme/app_spacing.dart';
import '../../utils/video_tool_time.dart';

/// 片段草稿列表
class MergeClipList extends StatelessWidget {
  final List<VideoToolDraftClip> clips;
  final bool showSource;
  final bool enabled;
  final void Function(int index) onToggle;
  final void Function(int index) onMoveUp;
  final void Function(int index) onMoveDown;
  final void Function(int index) onRemove;

  const MergeClipList({
    super.key,
    required this.clips,
    required this.showSource,
    this.enabled = true,
    required this.onToggle,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < clips.length; i++) _buildItem(context, i),
      ],
    );
  }

  Widget _buildItem(BuildContext context, int index) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final clip = clips[index];
    final rangeStyle = textTheme.bodyMedium?.copyWith(
      color: colorScheme.onSurface,
      fontSize: AppFontSize.compact,
      fontWeight: FontWeight.w600,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final mutedStyle = textTheme.bodySmall?.copyWith(
      color: colorScheme.onSurfaceVariant,
      fontSize: AppFontSize.xs,
    );
    final iconColor = colorScheme.onSurfaceVariant;
    return Opacity(
      opacity: clip.selected ? 1 : 0.62,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(
              color: index == 0
                  ? Colors.transparent
                  : colorScheme.outlineVariant,
            ),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: AppSpacing.spacing1),
          child: Row(
            children: [
              SizedBox(
                width: AppSizes.iconButtonSm,
                child: Checkbox(
                  value: clip.selected,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onChanged: enabled ? (_) => onToggle(index) : null,
                ),
              ),
              SizedBox(
                width: AppSpacing.spacing5,
                child: Text(
                  '${index + 1}',
                  textAlign: TextAlign.center,
                  style: mutedStyle,
                ),
              ),
              const SizedBox(width: AppSpacing.spacing2),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${formatVideoToolTime(clip.startMs)} → '
                      '${formatVideoToolTime(clip.endMs)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: rangeStyle,
                    ),
                    if (showSource)
                      Text(
                        clip.video.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: mutedStyle,
                      ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.spacing2),
              Text(
                formatVideoToolTime(clip.lengthMs),
                style: mutedStyle?.copyWith(
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              if (index > 0)
                IconButton(
                  tooltip: '上移',
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(
                    minWidth: AppSizes.iconButtonXs,
                    minHeight: AppSizes.iconButtonXs,
                  ),
                  padding: EdgeInsets.zero,
                  iconSize: AppSizes.iconSm,
                  color: iconColor,
                  onPressed: enabled ? () => onMoveUp(index) : null,
                  icon: const Icon(Icons.keyboard_arrow_up_rounded),
                ),
              if (index < clips.length - 1)
                IconButton(
                  tooltip: '下移',
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(
                    minWidth: AppSizes.iconButtonXs,
                    minHeight: AppSizes.iconButtonXs,
                  ),
                  padding: EdgeInsets.zero,
                  iconSize: AppSizes.iconSm,
                  color: iconColor,
                  onPressed: enabled ? () => onMoveDown(index) : null,
                  icon: const Icon(Icons.keyboard_arrow_down_rounded),
                ),
              IconButton(
                tooltip: '删除片段',
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(
                  minWidth: AppSizes.iconButtonXs,
                  minHeight: AppSizes.iconButtonXs,
                ),
                padding: EdgeInsets.zero,
                iconSize: AppSizes.iconSm,
                color: colorScheme.error,
                onPressed: enabled ? () => onRemove(index) : null,
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
