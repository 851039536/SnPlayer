// lib/widgets/video_grid.dart — 视频卡片网格（按筛选列表渲染 + 空态 + 单卡订阅，避免整网格重建）

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/grid_layout.dart';
import '../models/video_item.dart';
import '../models/video_folder.dart';
import '../providers/folder_provider.dart';
import '../providers/video_list_provider.dart';
import '../theme/app_sizes.dart';
import '../theme/app_spacing.dart';
import 'video_card.dart';

/// 视频卡片网格
class VideoGrid extends StatelessWidget {
  final void Function(VideoItem video) onTap;

  const VideoGrid({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    // 仅订阅"当前筛选下的视频列表"这一项：
    // 缩略图就绪会高频 notifyListeners，若用 Consumer2 包整个 sliver，
    // 每次通知都会重建整个网格。Selector 只在列表身份变化时才重建。
    return Selector2<VideoListProvider, FolderProvider, List<VideoItem>>(
      selector: (_, videoProvider, folderProvider) =>
          videoProvider.getVideosInFolder(folderProvider.selectedFolder),
      builder: (context, allVideos, _) {
        // 物理目录名 -> VideoFolder，供卡片渲染文件夹显示名与颜色
        final folderByName = <String, VideoFolder>{
          for (final f in context.read<FolderProvider>().folders) f.name: f,
        };

        if (allVideos.isEmpty) {
          return SliverFillRemaining(
            child: Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.video_library_outlined,
                    size: AppSizes.emptyListIcon,
                    color: Theme.of(context)
                        .colorScheme.onSurfaceVariant.withValues(alpha: 0.3)),
                  const SizedBox(height: AppSpacing.spacing5),
                  Text(
                    '还没有加密视频',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.spacing3),
                  Text(
                    '点击右上角 + 开始加密',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: Theme.of(context)
                          .colorScheme.onSurfaceVariant.withValues(alpha: 0.6),
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        return SliverPadding(
          padding: const EdgeInsets.fromLTRB(
              AppSpacing.spacing4, AppSpacing.spacing4, AppSpacing.spacing4, AppSpacing.spacing4),
          sliver: SliverGrid(
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: GridLayout.crossAxisCount,
              mainAxisSpacing: AppSpacing.spacing2,
              crossAxisSpacing: AppSpacing.spacing2,
              childAspectRatio: GridLayout.cardAspectRatio,
            ),
            delegate: SliverChildBuilderDelegate(
              (context, index) {
                final video = allVideos[index];
                final folder = folderByName[video.folderName];
                return _VideoCardSlot(
                  // key 保证卡片在列表增删时保持元素身份，避免不必要重建
                  key: ValueKey(video.id),
                  video: video,
                  folderLabel: folder?.displayName,
                  folderColor: folder?.color,
                  onTap: () => onTap(video),
                );
              },
              childCount: allVideos.length,
            ),
          ),
        );
      },
    );
  }
}

/// 单个视频卡片槽位
///
/// 只订阅"本视频的缩略图路径 + 处理状态"，使缩略图就绪的高频通知
/// 仅重建对应卡片，而非整个网格。外层的 [Selector2] 负责列表增删/筛选变化。
class _VideoCardSlot extends StatelessWidget {
  final VideoItem video;
  final VoidCallback onTap;

  /// 文件夹显示名与颜色（由外层按 folderName 解析后传入）
  final String? folderLabel;
  final String? folderColor;

  const _VideoCardSlot({
    super.key,
    required this.video,
    required this.onTap,
    this.folderLabel,
    this.folderColor,
  });

  @override
  Widget build(BuildContext context) {
    return Selector<VideoListProvider, ({String? thumb, String? state})>(
      selector: (_, provider) => (
        thumb: video.thumbCachePath,
        state: provider.processingState[video.id],
      ),
      builder: (context, data, _) {
        return VideoCard(
          video: video,
          processingState: data.state,
          onTap: onTap,
          folderLabel: folderLabel,
          folderColor: folderColor,
        );
      },
    );
  }
}
