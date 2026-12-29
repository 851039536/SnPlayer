// lib/widgets/video_list_tile.dart — 紧凑列表行（44px 高、无缩略图，名称 + 大小·时间）

import 'package:flutter/material.dart';

import '../config/list_layout.dart';
import '../models/video_item.dart';
import '../theme/app_colors.dart';
import '../theme/app_font_size.dart';
import '../theme/app_spacing.dart';
import '../utils/file_utils.dart';
import 'processing_badge.dart';

/// 紧凑列表单行（对齐 fnEncryptedPlayer 紧凑行）
class VideoListTile extends StatelessWidget {
  final VideoItem video;
  final String? processingState;
  final VoidCallback onTap;

  const VideoListTile({
    super.key,
    required this.video,
    required this.onTap,
    this.processingState,
  });

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final titleStyle = textTheme.bodyMedium?.copyWith(
      fontSize: AppFontSize.compact,
      color: AppColors.textPrimary,
    );
    final meta =
        '${video.formattedSize} · ${FileUtils.formatDateTimeMinute(video.encryptedAt)}';

    return SizedBox(
      height: ListLayout.itemExtent,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(
            horizontal: ListLayout.horizontalPadding,
          ),
          decoration: const BoxDecoration(
            border: Border(
              bottom: BorderSide(color: AppColors.borderMuted, width: 1),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: video.nameLocked ? '名称已锁定' : video.displayName,
                        style: titleStyle,
                      ),
                      if (video.nameLocked)
                        TextSpan(
                          text: '（解锁后显示原名称）',
                          style: titleStyle?.copyWith(
                            color: AppColors.textMuted,
                            fontSize: AppFontSize.xs,
                          ),
                        ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (processingState != null) ...[
                const SizedBox(width: AppSpacing.spacing2),
                ProcessingBadge(state: processingState!),
              ],
              const SizedBox(width: AppSpacing.spacing3),
              Text(
                meta,
                maxLines: 1,
                style: textTheme.bodySmall?.copyWith(
                  color: AppColors.textMuted,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
