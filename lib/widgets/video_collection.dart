// lib/widgets/video_collection.dart — 视频集合（网格/列表双视图 + 空态 + 单项订阅，避免整集合重建）

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/grid_layout.dart';
import '../config/list_layout.dart';
import '../models/video_folder.dart';
import '../models/video_item.dart';
import '../models/video_sort.dart';
import '../providers/folder_provider.dart';
import '../providers/video_list_provider.dart';
import 'status_view.dart';
import 'video_card.dart';
import 'video_list_tile.dart';

/// 集合渲染输入：筛选后的列表 + 视图模式 + 排序规则
///
/// 排序是原地重排（根目录复用同一 List 实例），因此必须把排序规则也纳入
/// 选择器输出，否则 Selector 会判定值未变而跳过重建。
typedef _CollectionData = ({
  List<VideoItem> videos,
  List<VideoFolder> folders,
  VideoViewMode mode,
  VideoSortOption sort,
  bool searching,
});

/// 视频集合
///
/// 视图模式变化或列表增删/筛选变化时重建；缩略图就绪只重建对应单项。
class VideoCollection extends StatelessWidget {
  final void Function(VideoItem video) onTap;

  const VideoCollection({super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    // 仅订阅"当前筛选下的列表 + 视图模式"：
    // 缩略图就绪会高频 notifyListeners，若包整个 sliver，每次通知都会重建整个集合。
    return Selector2<VideoListProvider, FolderProvider, _CollectionData>(
      selector: (_, videoProvider, folderProvider) => (
        videos: videoProvider.getVideosInFolder(folderProvider.selectedFolder),
        // 文件夹改名/改色会替换列表实例，纳入选择器才能刷新卡片标签
        folders: folderProvider.folders,
        mode: videoProvider.viewMode,
        sort: videoProvider.sortOption,
        searching: videoProvider.isSearching,
      ),
      builder: (context, data, _) {
        if (data.videos.isEmpty) {
          return SliverFillRemaining(
            hasScrollBody: false,
            child: data.searching
                ? const StatusView(
                    icon: Icons.search_off_rounded,
                    title: '没有匹配的视频',
                    message: '试试其他关键词，或清空搜索',
                  )
                : const StatusView(
                    icon: Icons.video_library_outlined,
                    title: '还没有加密视频',
                    message: '点击右上角 + 开始加密',
                  ),
          );
        }

        // 物理目录名 -> VideoFolder，供条目渲染文件夹显示名与颜色
        final folderByName = <String, VideoFolder>{
          for (final f in data.folders) f.name: f,
        };

        return data.mode == VideoViewMode.grid
            ? _buildGrid(context, data.videos, folderByName)
            : _buildList(data.videos, folderByName);
      },
    );
  }

  Widget _buildGrid(
    BuildContext context,
    List<VideoItem> videos,
    Map<String, VideoFolder> folderByName,
  ) {
    // 列数与间距走 GridLayout 单一来源，和 GridGeometry 的可见区估算保持一致
    final columns =
        GridLayout.columnsForWidth(MediaQuery.sizeOf(context).width);

    return SliverPadding(
      padding: const EdgeInsets.all(GridLayout.gridPadding),
      sliver: SliverGrid(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          mainAxisSpacing: GridLayout.gridSpacing,
          crossAxisSpacing: GridLayout.gridSpacing,
          childAspectRatio: GridLayout.cardAspectRatio,
        ),
        delegate: SliverChildBuilderDelegate(
          (context, index) {
            final video = videos[index];
            final folder = folderByName[video.folderName];
            return _VideoCardSlot(
              key: ValueKey(video.id),
              video: video,
              folderLabel: folder?.displayName,
              folderColor: folder?.color,
              onTap: () => onTap(video),
            );
          },
          childCount: videos.length,
        ),
      ),
    );
  }

  Widget _buildList(
    List<VideoItem> videos,
    Map<String, VideoFolder> folderByName,
  ) {
    return SliverFixedExtentList(
      itemExtent: ListLayout.itemExtent,
      delegate: SliverChildBuilderDelegate(
        (context, index) {
          final video = videos[index];
          final folder = folderByName[video.folderName];
          return _VideoListSlot(
            key: ValueKey(video.id),
            video: video,
            folderLabel: folder?.displayName,
            folderColor: folder?.color,
            onTap: () => onTap(video),
          );
        },
        childCount: videos.length,
      ),
    );
  }
}

/// 网格卡片槽位
///
/// 只订阅"本视频的缩略图路径 + 处理状态"，使缩略图就绪的高频通知
/// 仅重建对应卡片，而非整个集合。
class _VideoCardSlot extends StatelessWidget {
  final VideoItem video;
  final VoidCallback onTap;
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
    return Selector<VideoListProvider,
        ({String? thumb, String? state, String? duration})>(
      selector: (_, provider) => (
        thumb: video.thumbCachePath,
        state: provider.processingState[video.id],
        // 元信息（时长）异步补全，纳入选择器才能刷新角标
        duration: video.durationLabel,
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

/// 列表行槽位（订阅粒度与卡片槽位一致）
class _VideoListSlot extends StatelessWidget {
  final VideoItem video;
  final VoidCallback onTap;
  final String? folderLabel;
  final String? folderColor;

  const _VideoListSlot({
    super.key,
    required this.video,
    required this.onTap,
    this.folderLabel,
    this.folderColor,
  });

  @override
  Widget build(BuildContext context) {
    return Selector<VideoListProvider,
        ({String? thumb, String? state, String? duration})>(
      selector: (_, provider) => (
        thumb: video.thumbCachePath,
        state: provider.processingState[video.id],
        duration: video.durationLabel,
      ),
      builder: (context, data, _) {
        return VideoListTile(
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
