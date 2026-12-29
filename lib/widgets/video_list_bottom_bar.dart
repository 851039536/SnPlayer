// lib/widgets/video_list_bottom_bar.dart — 列表底部统计条（白色扁平底栏 + 顶部边线）

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/video_list_provider.dart';
import '../theme/app_colors.dart';
import '../theme/app_sizes.dart';
import '../theme/app_spacing.dart';
import '../utils/file_utils.dart';

/// 列表底部统计条（对齐 fnEncryptedPlayer 的浅色平面风格，保留存储统计入口）
class VideoListBottomBar extends StatelessWidget {
  final VoidCallback onTap;

  const VideoListBottomBar({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Consumer<VideoListProvider>(
      builder: (context, videoProvider, _) {
        final videos = videoProvider.videos;
        final totalSize = videos.fold<int>(0, (sum, v) => sum + v.fileSize);

        return InkWell(
          onTap: onTap,
          child: Container(
            decoration: const BoxDecoration(
              color: AppColors.surface,
              border: Border(
                top: BorderSide(color: AppColors.borderMuted, width: 1),
              ),
            ),
            padding: EdgeInsets.only(
              left: AppSpacing.spacing4,
              right: AppSpacing.spacing4,
              top: AppSpacing.spacing3,
              bottom:
                  AppSpacing.spacing3 + MediaQuery.viewPaddingOf(context).bottom,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(
                  Icons.videocam_rounded,
                  size: AppSizes.iconXs,
                  color: AppColors.textMuted,
                ),
                const SizedBox(width: AppSpacing.spacing2),
                Flexible(
                  child: Text(
                    '${videos.length} 个加密视频 · ${FileUtils.formatFileSize(totalSize)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: AppColors.textMuted,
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
