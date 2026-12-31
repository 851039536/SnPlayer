// lib/widgets/video_list_bottom_bar.dart — 列表底部统计条（当前筛选统计 / 浅色扁平底栏，保留存储统计入口）

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/folder_provider.dart';
import '../providers/video_list_provider.dart';
import '../theme/app_colors.dart';
import '../theme/app_sizes.dart';
import '../theme/app_spacing.dart';
import '../utils/file_utils.dart';

/// 列表底部统计条（对齐 fnEncryptedPlayer 的浅色平面风格，保留存储统计入口）
///
/// 统计跟随当前文件夹/搜索筛选结果；有筛选时显示「当前 m / 共 N 个」。
class VideoListBottomBar extends StatelessWidget {
  final VoidCallback onTap;

  const VideoListBottomBar({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Consumer2<VideoListProvider, FolderProvider>(
      builder: (context, videoProvider, folderProvider, _) {
        final allCount = videoProvider.videos.length;
        final visible =
            videoProvider.getVideosInFolder(folderProvider.selectedFolder);
        final visibleSize = visible.fold<int>(0, (sum, v) => sum + v.fileSize);
        final filtering = visible.length != allCount;
        final label = filtering
            ? '当前 ${visible.length} / 共 $allCount 个 · '
                '${FileUtils.formatFileSize(visibleSize)}'
            : '${visible.length} 个加密视频 · '
                '${FileUtils.formatFileSize(visibleSize)}';

        return Material(
          color: AppColors.surface,
          child: InkWell(
            onTap: onTap,
            child: Container(
              decoration: const BoxDecoration(
                border: Border(
                  top: BorderSide(color: AppColors.borderMuted, width: 1),
                ),
              ),
              padding: EdgeInsets.only(
                left: AppSpacing.spacing4,
                right: AppSpacing.spacing4,
                top: AppSpacing.spacing3,
                bottom: AppSpacing.spacing3 +
                    MediaQuery.viewPaddingOf(context).bottom,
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
                      label,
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
          ),
        );
      },
    );
  }
}
