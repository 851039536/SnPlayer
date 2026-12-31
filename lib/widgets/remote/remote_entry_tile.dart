// lib/widgets/remote/remote_entry_tile.dart — 云空间目录条目行（文件夹/读取中/加密视频/普通视频/其他文件与详情/移动/删除菜单）

import 'package:flutter/material.dart';

import '../../models/remote_video.dart';
import '../../theme/app_sizes.dart';
import '../../utils/file_utils.dart';
import '../app_icon_tile.dart';
import '../app_menu_item.dart';

enum _EntryAction { detail, move, delete }

/// 云空间条目列表行
class RemoteEntryTile extends StatelessWidget {
  final RemoteEntry entry;
  final VoidCallback? onTap;
  final VoidCallback? onDetail;
  final VoidCallback? onDownload;
  final VoidCallback? onMove;
  final VoidCallback? onDelete;

  /// 该条目是否为当前云空间正在播放的视频（显示「播放中」标识）
  final bool playing;

  const RemoteEntryTile({
    super.key,
    required this.entry,
    this.onTap,
    this.onDetail,
    this.onDownload,
    this.onMove,
    this.onDelete,
    this.playing = false,
  });

  @override
  Widget build(BuildContext context) {
    if (entry.isFolder) {
      return ListTile(
        leading: const _EntryIcon(icon: Icons.folder_rounded),
        title: Text(
          entry.displayName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: const Text('文件夹'),
        trailing: _buildMenu(context),
        onTap: onTap,
      );
    }
    if (!entry.headerResolved) {
      return ListTile(
        leading: const SizedBox(
          width: AppSizes.iconLg,
          height: AppSizes.iconLg,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        title: Text(
          entry.baseName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: const Text('正在读取名称…'),
      );
    }
    if (entry.isMedia) {
      return _buildMediaTile(context);
    }
    return ListTile(
      leading: const _EntryIcon(
        icon: Icons.insert_drive_file_outlined,
        muted: true,
      ),
      title: Text(
        entry.displayName,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: const Text(
        '不是受支持的视频文件',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: _buildMenu(context),
    );
  }

  Widget _buildMediaTile(BuildContext context) {
    final subtitle = <String>[
      if (playing) '播放中',
      if (entry.isPlainVideo)
        '普通视频'
      else if (entry.nameLocked)
        '自定义密码',
      FileUtils.formatFileSize(entry.size),
      if (entry.lastModified != null)
        FileUtils.formatDateTimeMinute(entry.lastModified!.toLocal()),
    ].join(' · ');
    final icon = entry.isPlainVideo
        ? Icons.video_file_outlined
        : (entry.nameLocked ? Icons.lock_rounded : Icons.movie_rounded);
    return ListTile(
      leading: _EntryIcon(icon: icon),
      title: Text(
        entry.displayName,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(subtitle),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 始终占位（忙碌/播放中禁用置灰），避免按钮消失导致行宽跳动
          IconButton(
            tooltip: '下载到本地视频库',
            icon: const Icon(Icons.download_rounded),
            onPressed: onDownload,
          ),
          _buildMenu(context),
        ],
      ),
      onTap: onTap,
    );
  }

  Widget _buildMenu(BuildContext context) {
    final canDetail = onDetail != null;
    final canMove = onMove != null;
    final canDelete = onDelete != null;
    if (!canDetail && !canMove && !canDelete) {
      return const SizedBox.shrink();
    }
    return PopupMenuButton<_EntryAction>(
      tooltip: '更多操作',
      icon: const Icon(Icons.more_vert_rounded),
      onSelected: (action) {
        switch (action) {
          case _EntryAction.detail:
            onDetail?.call();
            break;
          case _EntryAction.move:
            onMove?.call();
            break;
          case _EntryAction.delete:
            onDelete?.call();
            break;
        }
      },
      itemBuilder: (_) => [
        if (canDetail)
          const PopupMenuItem<_EntryAction>(
            value: _EntryAction.detail,
            child: AppMenuItem(
              icon: Icons.info_outline_rounded,
              label: '详情',
            ),
          ),
        if (canMove)
          const PopupMenuItem<_EntryAction>(
            value: _EntryAction.move,
            child: AppMenuItem(
              icon: Icons.drive_file_move_outline,
              label: '移动到…',
            ),
          ),
        if (canDelete)
          const PopupMenuItem<_EntryAction>(
            value: _EntryAction.delete,
            child: AppMenuItem(
              icon: Icons.delete_outline_rounded,
              label: '删除',
              destructive: true,
            ),
          ),
      ],
    );
  }
}

/// 条目行左侧图标底板（与文件夹管理列表风格一致）
class _EntryIcon extends StatelessWidget {
  final IconData icon;
  final bool muted;

  const _EntryIcon({required this.icon, this.muted = false});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return AppIconTile(
      icon: icon,
      color: muted ? colorScheme.onSurfaceVariant : colorScheme.primary,
      size: AppSizes.iconButtonSm,
      iconSize: AppSizes.iconMd,
      alpha: 0.12,
    );
  }
}
