// lib/widgets/video_card.dart — 视频卡片（16:9 缩略图 / 名称 / 大小·时间，GitHub Primer 对齐 fnEncryptedPlayer）

import 'package:flutter/material.dart';

import '../config/grid_layout.dart';
import '../models/video_item.dart';
import '../theme/app_colors.dart';
import '../theme/app_font_size.dart';
import '../theme/app_spacing.dart';
import '../utils/file_utils.dart';
import 'processing_badge.dart';
import 'video_thumbnail.dart';

/// 视频卡片组件
///
/// 白底 6px 圆角 + 弱边框；上部 16:9 缩略图（无圆角、底部分隔线），
/// 信息区为名称（最多 2 行）+「大小 · 时间」；点击打开操作面板。
class VideoCard extends StatelessWidget {
  final VideoItem video;
  final String? processingState;
  final VoidCallback onTap;

  const VideoCard({
    super.key,
    required this.video,
    this.processingState,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildThumbnail(),
              Expanded(child: _buildInfo(context)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildThumbnail() {
    return AspectRatio(
      aspectRatio: GridLayout.thumbnailAspectRatio,
      child: Stack(
        fit: StackFit.expand,
        children: [
          VideoThumbnail(video: video),
          if (processingState != null)
            Positioned(
              top: AppSpacing.spacing2,
              right: AppSpacing.spacing2,
              child: ProcessingBadge(state: processingState!),
            ),
        ],
      ),
    );
  }

  Widget _buildInfo(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final titleStyle = textTheme.titleSmall?.copyWith(
      fontSize: AppFontSize.sm,
      fontWeight: FontWeight.w600,
      color: AppColors.textPrimary,
      height: 1.35,
    );
    final meta =
        '${video.formattedSize} · ${FileUtils.formatDateTimeMinute(video.encryptedAt)}';

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.spacing4,
        AppSpacing.spacing3,
        AppSpacing.spacing4,
        AppSpacing.spacing3,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: video.displayName),
                  if (video.nameLocked)
                    TextSpan(
                      text: '（解锁后显示原名称）',
                      style: titleStyle?.copyWith(
                        color: AppColors.textMuted,
                        fontWeight: FontWeight.w400,
                        fontSize: AppFontSize.xs,
                      ),
                    ),
                ],
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: titleStyle,
            ),
          ),
          const SizedBox(height: AppSpacing.spacing1),
          Text(
            meta,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: textTheme.bodySmall?.copyWith(color: AppColors.textMuted),
          ),
        ],
      ),
    );
  }
}
