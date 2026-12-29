// lib/widgets/video_tools/merge_clip_list.dart — 合并片段列表（序号/缩略图/区间/排序/裁剪/移除）

import 'dart:io';

import 'package:flutter/material.dart';

import '../../config/grid_layout.dart';
import '../../models/video_merge_clip.dart';
import '../../theme/app_font_size.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_sizes.dart';
import '../../theme/app_spacing.dart';
import '../../utils/video_tool_time.dart';

/// 合并片段列表
class MergeClipList extends StatelessWidget {
  final List<MergeClipSelection> clips;
  final void Function(int index) onMoveUp;
  final void Function(int index) onMoveDown;
  final void Function(int index) onCrop;
  final void Function(int index) onRemove;

  const MergeClipList({
    super.key,
    required this.clips,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.onCrop,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    return ListView.separated(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.spacing4),
      itemCount: clips.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (context, index) {
        return _buildItem(context, index, clips[index]);
      },
    );
  }

  Widget _buildItem(BuildContext context, int index, MergeClipSelection clip) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final video = clip.video;
    final range = clip.range;
    final rangeText = range == null
        ? (video.durationMs == null ? '整段（时长未知）' : '整段')
        : '${formatVideoToolTime(range.startMs)} - ${formatVideoToolTime(range.endMs)}';

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.spacing3),
      child: Row(
        children: [
          SizedBox(
            width: AppSpacing.spacing7,
            child: Text(
              '${index + 1}',
              textAlign: TextAlign.center,
              style: textTheme.labelMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.spacing2),
          _buildThumbnail(context, video.thumbCachePath),
          const SizedBox(width: AppSpacing.spacing3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  video.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurface,
                    fontSize: AppFontSize.compact,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: AppSpacing.spacing1),
                Text(
                  rangeText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: '上移',
            visualDensity: VisualDensity.compact,
            iconSize: AppSizes.iconSm,
            color: colorScheme.onSurfaceVariant,
            onPressed: index == 0 ? null : () => onMoveUp(index),
            icon: const Icon(Icons.arrow_upward_rounded),
          ),
          IconButton(
            tooltip: '下移',
            visualDensity: VisualDensity.compact,
            iconSize: AppSizes.iconSm,
            color: colorScheme.onSurfaceVariant,
            onPressed: index == clips.length - 1 ? null : () => onMoveDown(index),
            icon: const Icon(Icons.arrow_downward_rounded),
          ),
          IconButton(
            tooltip: '裁剪片段',
            visualDensity: VisualDensity.compact,
            iconSize: AppSizes.iconSm,
            color: colorScheme.primary,
            onPressed: () => onCrop(index),
            icon: const Icon(Icons.content_cut_rounded),
          ),
          IconButton(
            tooltip: '移除',
            visualDensity: VisualDensity.compact,
            iconSize: AppSizes.iconSm,
            color: colorScheme.error,
            onPressed: () => onRemove(index),
            icon: const Icon(Icons.close_rounded),
          ),
        ],
      ),
    );
  }

  Widget _buildThumbnail(BuildContext context, String? cachePath) {
    final colorScheme = Theme.of(context).colorScheme;
    final placeholder = ColoredBox(
      color: colorScheme.surfaceContainerHighest,
      child: Icon(
        Icons.video_library_outlined,
        size: AppSizes.iconSm,
        color: colorScheme.onSurfaceVariant,
      ),
    );
    return SizedBox(
      height: AppSizes.playerTopBarButton,
      child: AspectRatio(
        aspectRatio: GridLayout.thumbnailAspectRatio,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.sm),
          child: cachePath == null
              ? placeholder
              : Image.file(
                  File(cachePath),
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => placeholder,
                ),
        ),
      ),
    );
  }
}
