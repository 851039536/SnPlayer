// lib/widgets/video_list_app_bar.dart — 列表页顶栏（导入 / 视图切换 / 排序与工具菜单）

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/video_sort.dart';
import '../providers/video_list_provider.dart';
import '../theme/app_sizes.dart';
import '../theme/app_spacing.dart';

/// 列表页 AppBar
class VideoListAppBar extends StatelessWidget implements PreferredSizeWidget {
  final VoidCallback onImport;
  final VoidCallback onToggleViewMode;
  final ValueChanged<VideoSortOption> onSortSelected;
  final VoidCallback onCleanupCache;
  final VoidCallback onStorageStats;

  const VideoListAppBar({
    super.key,
    required this.onImport,
    required this.onToggleViewMode,
    required this.onSortSelected,
    required this.onCleanupCache,
    required this.onStorageStats,
  });

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    return AppBar(
      // 标题样式由 AppBarTheme.titleTextStyle 统一提供
      title: const Text('SnPlayer'),
      actions: [
        IconButton(
          icon: const Icon(Icons.add_rounded, size: AppSizes.iconSm),
          tooltip: '导入并加密视频',
          onPressed: onImport,
        ),
        Selector<VideoListProvider, VideoViewMode>(
          selector: (_, provider) => provider.viewMode,
          builder: (context, mode, _) {
            final isGrid = mode == VideoViewMode.grid;
            return IconButton(
              icon: Icon(
                isGrid ? Icons.view_list_rounded : Icons.grid_view_rounded,
                size: AppSizes.iconSm,
              ),
              tooltip: isGrid ? '切换为列表视图' : '切换为网格视图',
              onPressed: onToggleViewMode,
            );
          },
        ),
        PopupMenuButton<_MenuAction>(
          icon: const Icon(Icons.more_vert_rounded, size: AppSizes.iconSm),
          tooltip: '更多',
          onSelected: (action) {
            final sort = action.sortOption;
            if (sort != null) {
              onSortSelected(sort);
              return;
            }
            switch (action) {
              case _MenuAction.cleanupCache:
                onCleanupCache();
                break;
              case _MenuAction.storageStats:
                onStorageStats();
                break;
              default:
                break;
            }
          },
          itemBuilder: (context) {
            final current = context.read<VideoListProvider>().sortOption;
            return [
              _buildSortItem(context, _MenuAction.sortByEncryptedAt,
                  VideoSortOption.encryptedAtDesc, current),
              _buildSortItem(
                  context, _MenuAction.sortByName, VideoSortOption.nameAsc, current),
              _buildSortItem(context, _MenuAction.sortBySize,
                  VideoSortOption.sizeDesc, current),
              const PopupMenuDivider(),
              const PopupMenuItem(
                value: _MenuAction.cleanupCache,
                child: Row(
                  children: [
                    Icon(Icons.cleaning_services_rounded,
                        size: AppSizes.iconSm),
                    SizedBox(width: AppSpacing.spacing3),
                    Text('清理缓存'),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: _MenuAction.storageStats,
                child: Row(
                  children: [
                    Icon(Icons.storage_rounded, size: AppSizes.iconSm),
                    SizedBox(width: AppSpacing.spacing3),
                    Text('存储统计'),
                  ],
                ),
              ),
            ];
          },
        ),
      ],
    );
  }

  /// 排序菜单项（当前规则打勾）
  PopupMenuItem<_MenuAction> _buildSortItem(
    BuildContext context,
    _MenuAction action,
    VideoSortOption option,
    VideoSortOption current,
  ) {
    final selected = option == current;
    final colorScheme = Theme.of(context).colorScheme;

    return PopupMenuItem(
      value: action,
      child: Row(
        children: [
          Icon(
            selected ? Icons.check_rounded : Icons.sort_rounded,
            size: AppSizes.iconSm,
            color: selected ? colorScheme.primary : colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: AppSpacing.spacing3),
          Text('按${option.label}排序'),
        ],
      ),
    );
  }
}

/// 顶栏菜单动作
enum _MenuAction {
  sortByEncryptedAt(VideoSortOption.encryptedAtDesc),
  sortByName(VideoSortOption.nameAsc),
  sortBySize(VideoSortOption.sizeDesc),
  cleanupCache(null),
  storageStats(null);

  /// 排序动作对应的规则；非排序动作（清理/统计）为 null
  final VideoSortOption? sortOption;

  const _MenuAction(this.sortOption);
}
