// lib/widgets/remote/remote_entry_tile.dart — 云空间目录条目行（文件夹/读取中/加密视频/不支持文件）

import 'package:flutter/material.dart';

import '../../models/remote_video.dart';
import '../../utils/file_utils.dart';

/// 云空间条目列表行
class RemoteEntryTile extends StatelessWidget {
  final RemoteEntry entry;
  final VoidCallback? onTap;
  final VoidCallback? onDownload;

  const RemoteEntryTile({
    super.key,
    required this.entry,
    this.onTap,
    this.onDownload,
  });

  @override
  Widget build(BuildContext context) {
    if (entry.isFolder) {
      return ListTile(
        leading: const Icon(Icons.folder_rounded),
        title: Text(
          entry.displayName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: const Text('文件夹'),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: onTap,
      );
    }
    if (!entry.headerResolved) {
      return ListTile(
        leading: const SizedBox(
          width: 24,
          height: 24,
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
    if (entry.isVideo) {
      final subtitle = <String>[
        if (entry.nameLocked) '自定义密码',
        FileUtils.formatFileSize(entry.size),
        if (entry.lastModified != null) _formatTime(entry.lastModified!),
      ].join(' · ');
      return ListTile(
        leading: Icon(
          entry.nameLocked ? Icons.lock_rounded : Icons.movie_rounded,
        ),
        title: Text(
          entry.displayName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(subtitle),
        trailing: IconButton(
          tooltip: '下载到本地视频库',
          icon: const Icon(Icons.download_rounded),
          onPressed: onDownload,
        ),
        onTap: onTap,
      );
    }
    return ListTile(
      enabled: false,
      leading: const Icon(Icons.insert_drive_file_outlined),
      title: Text(
        entry.displayName,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        entry.headerError ?? '不是受支持的加密视频',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }

  static String _formatTime(DateTime time) {
    final local = time.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}';
  }
}
