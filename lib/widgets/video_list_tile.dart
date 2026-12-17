// lib/widgets/video_list_tile.dart — 列表视图行（缩略图/标题/大小/文件夹标签/处理状态）

import 'dart:io';

import 'package:flutter/material.dart';

import '../config/list_layout.dart';
import '../config/media.dart';
import '../models/video_item.dart';
import '../theme/app_colors.dart';
import '../theme/app_radius.dart';
import '../theme/app_sizes.dart';
import '../theme/app_spacing.dart';
import 'folder_tag.dart';
import 'processing_badge.dart';

/// 列表视图单行
class VideoListTile extends StatelessWidget {
  final VideoItem video;
  final String? processingState;
  final VoidCallback onTap;

  /// 所属文件夹显示名（null = 根目录或不显示）
  final String? folderLabel;

  /// 所属文件夹颜色（十六进制）
  final String? folderColor;

  const VideoListTile({
    super.key,
    required this.video,
    required this.onTap,
    this.processingState,
    this.folderLabel,
    this.folderColor,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return SizedBox(
      height: ListLayout.itemExtent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: ListLayout.horizontalPadding,
            vertical: ListLayout.verticalPadding,
          ),
          child: Row(
            children: [
              _buildThumbnail(colorScheme),
              const SizedBox(width: AppSpacing.spacing4),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      video.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleSmall,
                    ),
                    const SizedBox(height: AppSpacing.spacing1),
                    Row(
                      children: [
                        Icon(
                          Icons.movie_outlined,
                          size: AppSizes.iconXs,
                          color: colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: AppSpacing.spacing1),
                        Flexible(
                          child: Text(
                            video.formattedSize,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                        if (video.durationLabel != null) ...[
                          const SizedBox(width: AppSpacing.spacing2),
                          Text(
                            video.durationLabel!,
                            style: textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                        if (folderLabel != null) ...[
                          const SizedBox(width: AppSpacing.spacing2),
                          Flexible(
                            child: FolderTag(
                              label: folderLabel!,
                              colorHex: folderColor,
                            ),
                          ),
                        ],
                        if (processingState != null) ...[
                          const SizedBox(width: AppSpacing.spacing2),
                          ProcessingBadge(state: processingState!),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                size: AppSizes.iconSm,
                color: colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildThumbnail(ColorScheme colorScheme) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: SizedBox(
        width: ListLayout.thumbnailWidth,
        height: ListLayout.thumbnailHeight,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (video.thumbCachePath != null)
              Image.file(
                File(video.thumbCachePath!),
                fit: BoxFit.cover,
                cacheWidth: thumbnailWidth,
                cacheHeight: thumbnailHeight,
                errorBuilder: (_, __, ___) => _buildPlaceholder(colorScheme),
              )
            else
              _buildPlaceholder(colorScheme),
            Center(
              child: Container(
                width: AppSizes.iconButtonXs,
                height: AppSizes.iconButtonXs,
                decoration: const BoxDecoration(
                  color: AppColors.playerOverlay,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.play_arrow_rounded,
                  color: AppColors.playerOnAccent,
                  size: AppSizes.iconXs,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPlaceholder(ColorScheme colorScheme) {
    return Container(
      color: colorScheme.surfaceContainerHighest,
      child: Icon(
        Icons.video_library_rounded,
        size: AppSizes.iconMd,
        color: colorScheme.onSurface.withValues(alpha: 0.2),
      ),
    );
  }
}
