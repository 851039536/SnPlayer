// lib/widgets/video_collection.dart — 视频集合（网格/紧凑双视图 + 空态 + 单项订阅，避免整集合重建）

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/grid_layout.dart';
import '../config/list_layout.dart';
import '../models/video_item.dart';
import '../models/video_sort.dart';
import '../providers/folder_provider.dart';
import '../providers/video_list_provider.dart';
import '../theme/app_sizes.dart';
import '../utils/grid_geometry.dart';
import 'status_view.dart';
import 'video_card.dart';
import 'video_list_tile.dart';

/// 集合渲染输入：筛选后的列表 + 视图模式 + 排序规则
///
/// 排序是原地重排（根目录复用同一 List 实例），因此必须把排序规则也纳入
/// 选择器输出，否则 Selector 会判定值未变而跳过重建。
typedef _CollectionData = ({
  List<VideoItem> videos,
  VideoViewMode mode,
  VideoSortOption sort,
  bool searching,
  int revision,
});

/// 视频集合
///
/// 视图模式变化或列表增删/筛选变化时重建；缩略图就绪只重建对应单项。
class VideoCollection extends StatelessWidget {
  final void Function(VideoItem video) onTap;

  /// 空目录态「导入视频」按钮回调（为空时不显示按钮）
  final VoidCallback? onImport;

  const VideoCollection({super.key, required this.onTap, this.onImport});

  @override
  Widget build(BuildContext context) {
    // 仅订阅"当前筛选下的列表 + 视图模式"：
    // 缩略图就绪会高频 notifyListeners，若包整个 sliver，每次通知都会重建整个集合。
    return Selector2<VideoListProvider, FolderProvider, _CollectionData>(
      selector: (_, videoProvider, folderProvider) => (
        videos: videoProvider.getVideosInFolder(folderProvider.selectedFolder),
        mode: videoProvider.viewMode,
        sort: videoProvider.sortOption,
        searching: videoProvider.isSearching,
        revision: videoProvider.listRevision,
      ),
      builder: (context, data, _) {
        if (data.videos.isEmpty) {
          return SliverFillRemaining(
            hasScrollBody: false,
            child: data.searching
                ? const StatusView(
                    icon: Icons.search_off_rounded,
                    title: '没有匹配的视频',
                    message: '换个关键词，或清除搜索查看全部内容',
                  )
                : StatusView(
                    icon: Icons.video_library_outlined,
                    title: '此目录为空',
                    message: '导入加密视频后会显示在这里',
                    action: onImport == null
                        ? null
                        : FilledButton.icon(
                            onPressed: onImport,
                            icon: const Icon(
                              Icons.add_rounded,
                              size: AppSizes.iconXs,
                            ),
                            label: const Text('导入视频'),
                          ),
                  ),
          );
        }

        return data.mode == VideoViewMode.grid
            ? _buildGrid(context, data.videos)
            : _buildList(data.videos);
      },
    );
  }

  Widget _buildGrid(BuildContext context, List<VideoItem> videos) {
    // 列数、间距与项高走 GridLayout/GridGeometry 单一来源，与可见区估算保持一致；
    // 信息区高度随系统文字缩放变化（封顶 1.3 与卡片内一致），可见区调度器传同一值。
    final textScaler = MediaQuery.textScalerOf(context)
        .clamp(maxScaleFactor: GridGeometry.cardMaxTextScaleFactor);
    final infoHeight = GridGeometry.cardInfoHeight(textScaler);
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.crossAxisExtent;
        final columns = GridLayout.columnsForWidth(width);
        const paddingTotal = GridLayout.gridPadding * 2;
        final spacingTotal = GridLayout.gridSpacing * (columns - 1);
        final itemWidth = (width - paddingTotal - spacingTotal) / columns;

        return SliverPadding(
          padding: const EdgeInsets.all(GridLayout.gridPadding),
          sliver: SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              mainAxisSpacing: GridLayout.gridSpacing,
              crossAxisSpacing: GridLayout.gridSpacing,
              mainAxisExtent: GridGeometry.itemHeight(itemWidth, infoHeight),
            ),
            delegate: SliverChildBuilderDelegate(
              (context, index) {
                final video = videos[index];
                return _VideoSlot(
                  key: ValueKey(video.id),
                  video: video,
                  builder: (context, processingState) => VideoCard(
                    video: video,
                    processingState: processingState,
                    onTap: () => onTap(video),
                  ),
                );
              },
              childCount: videos.length,
            ),
          ),
        );
      },
    );
  }

  Widget _buildList(List<VideoItem> videos) {
    return SliverFixedExtentList(
      itemExtent: ListLayout.itemExtent,
      delegate: SliverChildBuilderDelegate(
        (context, index) {
          final video = videos[index];
          return _VideoSlot(
            key: ValueKey(video.id),
            video: video,
            builder: (context, processingState) => VideoListTile(
              video: video,
              processingState: processingState,
              onTap: () => onTap(video),
            ),
          );
        },
        childCount: videos.length,
      ),
    );
  }
}

/// 单项槽位
///
/// 只订阅"本视频的缩略图路径 + 处理状态 + 名称/锁定态"，使缩略图就绪、
/// 改名、解锁等变化仅重建对应条目，而非整个集合。
class _VideoSlot extends StatelessWidget {
  final VideoItem video;
  final Widget Function(BuildContext context, String? processingState) builder;

  const _VideoSlot({
    super.key,
    required this.video,
    required this.builder,
  });

  @override
  Widget build(BuildContext context) {
    return Selector<VideoListProvider, ({
      String displayName,
      bool locked,
      String? thumb,
      String? state,
    })>(
      selector: (_, provider) => (
        displayName: video.displayName,
        locked: video.nameLocked,
        thumb: video.thumbCachePath,
        state: provider.processingState[video.id],
      ),
      builder: (context, data, _) => builder(context, data.state),
    );
  }
}
