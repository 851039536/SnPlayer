// lib/widgets/video_list_bottom_bar.dart — 列表底部统计条（视频数量与占用空间汇总）

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/video_list_provider.dart';
import '../theme/app_radius.dart';
import '../theme/app_sizes.dart';
import '../theme/app_spacing.dart';
import '../utils/file_utils.dart';

/// 列表底部统计条
class VideoListBottomBar extends StatelessWidget {
  final VoidCallback onTap;

  const VideoListBottomBar({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Consumer<VideoListProvider>(
      builder: (context, videoProvider, _) {
        final videos = videoProvider.videos;
        final totalSize = videos.fold<int>(0, (sum, v) => sum + v.fileSize);
        final colorScheme = Theme.of(context).colorScheme;

        return GestureDetector(
          onTap: onTap,
          child: Container(
            margin: EdgeInsets.fromLTRB(
              AppSpacing.spacing4,
              0,
              AppSpacing.spacing4,
              // 叠加系统手势条高度，避免被遮挡或误触
              AppSpacing.spacing2 + MediaQuery.viewPaddingOf(context).bottom,
            ),
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.spacing4, vertical: AppSpacing.spacing1),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHigh.withValues(alpha: 0.9),
              borderRadius: BorderRadius.circular(AppRadius.xl),
              border: Border.all(color: colorScheme.outlineVariant),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.videocam_rounded,
                  size: AppSizes.iconSm,
                  color: colorScheme.primary),
                const SizedBox(width: AppSpacing.spacing2),
                Flexible(
                  child: Text(
                    '${videos.length} 个加密视频 · ${FileUtils.formatFileSize(totalSize)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
