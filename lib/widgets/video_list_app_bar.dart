// lib/widgets/video_list_app_bar.dart — 列表页顶栏（刷新 / 导入加密 / 更多菜单，GitHub Primer 浅色风格）

import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_sizes.dart';
import '../theme/app_spacing.dart';

/// 列表页 AppBar（对齐 fnEncryptedPlayer 的白色顶栏 + 底部边线）
class VideoListAppBar extends StatelessWidget implements PreferredSizeWidget {
  final VoidCallback onRefresh;
  final VoidCallback onImport;
  final VoidCallback onCleanupCache;
  final VoidCallback onStorageStats;
  final VoidCallback onCloud;

  const VideoListAppBar({
    super.key,
    required this.onRefresh,
    required this.onImport,
    required this.onCleanupCache,
    required this.onStorageStats,
    required this.onCloud,
  });

  @override
  Size get preferredSize => const Size.fromHeight(AppSizes.toolbarHeight);

  @override
  Widget build(BuildContext context) {
    return AppBar(
      toolbarHeight: AppSizes.toolbarHeight,
      title: const Text('SnPlayer'),
      actions: [
        IconButton(
          icon: const Icon(Icons.refresh_rounded, size: AppSizes.iconSm),
          color: AppColors.textMuted,
          tooltip: '刷新',
          onPressed: onRefresh,
        ),
        Padding(
          padding: const EdgeInsets.only(right: AppSpacing.spacing3),
          child: FilledButton.icon(
            onPressed: onImport,
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, AppSizes.buttonHeight),
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.spacing3,
              ),
              visualDensity: VisualDensity.compact,
            ),
            icon: const Icon(Icons.add_rounded, size: AppSizes.iconXs),
            label: const Text('导入'),
          ),
        ),
        PopupMenuButton<_MenuAction>(
          icon: const Icon(
            Icons.more_horiz_rounded,
            size: AppSizes.iconSm,
            color: AppColors.textMuted,
          ),
          tooltip: '更多',
          onSelected: (action) {
            switch (action) {
              case _MenuAction.cloud:
                onCloud();
                break;
              case _MenuAction.cleanupCache:
                onCleanupCache();
                break;
              case _MenuAction.storageStats:
                onStorageStats();
                break;
            }
          },
          itemBuilder: (_) => const [
            PopupMenuItem(
              value: _MenuAction.cloud,
              child: Row(
                children: [
                  Icon(Icons.cloud_queue_rounded, size: AppSizes.iconXs),
                  SizedBox(width: AppSpacing.spacing3),
                  Text('云空间'),
                ],
              ),
            ),
            PopupMenuItem(
              value: _MenuAction.cleanupCache,
              child: Row(
                children: [
                  Icon(Icons.cleaning_services_rounded,
                      size: AppSizes.iconXs),
                  SizedBox(width: AppSpacing.spacing3),
                  Text('清理缓存'),
                ],
              ),
            ),
            PopupMenuItem(
              value: _MenuAction.storageStats,
              child: Row(
                children: [
                  Icon(Icons.storage_rounded, size: AppSizes.iconXs),
                  SizedBox(width: AppSpacing.spacing3),
                  Text('存储统计'),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}

enum _MenuAction { cloud, cleanupCache, storageStats }
