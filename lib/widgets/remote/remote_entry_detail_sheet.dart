// lib/widgets/remote/remote_entry_detail_sheet.dart — 云空间条目详情底部弹窗（类型/格式/大小/时间/密码状态/位置）

import 'package:flutter/material.dart';

import '../../models/remote_video.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_sizes.dart';
import '../../theme/app_spacing.dart';
import '../../utils/file_utils.dart';
import '../../utils/remote_path.dart';
import '../app_bottom_sheet.dart';
import '../app_detail_row.dart';
import '../app_icon_tile.dart';

/// 云空间条目详情弹窗
class RemoteEntryDetailSheet {
  RemoteEntryDetailSheet._();

  /// 显示云空间条目详情
  static void show(BuildContext context, RemoteEntry entry) {
    final rows = _buildRows(entry);
    AppBottomSheet.show<void>(
      context,
      builder: (ctx) => AppBottomSheet(
        title: entry.displayName,
        leading: const AppIconTile(
          icon: Icons.info_outline_rounded,
          color: AppColors.brand,
          size: AppSizes.iconXxl,
          iconSize: AppSizes.iconMd,
          alpha: 0.12,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final row in rows)
              AppDetailRow(icon: row.icon, label: row.label, value: row.value),
            const SizedBox(height: AppSpacing.spacing2),
            Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: AppSpacing.spacing4),
              child: SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(ctx),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                        vertical: AppSpacing.spacing3),
                  ),
                  child: const Text('关闭'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static List<({IconData icon, String label, String value})> _buildRows(
    RemoteEntry entry,
  ) {
    final ext = remoteFileExtension(entry.key);
    final rows = <({IconData icon, String label, String value})>[
      (
        icon: Icons.category_outlined,
        label: '类型',
        value: _kindLabel(entry.kind),
      ),
      if (entry.isMedia)
        (
          icon: Icons.movie_outlined,
          label: '视频格式',
          value: entry.header?.mediaExtension.toUpperCase() ??
              (ext.isEmpty ? '未知' : ext.toUpperCase()),
        ),
      (
        icon: Icons.storage_rounded,
        label: '文件大小',
        value: entry.isFolder ? '—' : FileUtils.formatFileSize(entry.size),
      ),
      if (entry.isVideo && entry.header != null)
        (
          icon: Icons.video_file_outlined,
          label: '视频大小',
          value: FileUtils.formatFileSize(entry.header!.plaintextSize),
        ),
      if (entry.lastModified != null)
        (
          icon: Icons.schedule_rounded,
          label: '修改时间',
          value: FileUtils.formatDateTimeMinute(
            entry.lastModified!.toLocal(),
          ),
        ),
      if (entry.isVideo)
        (
          icon: Icons.lock_outline_rounded,
          label: '密码状态',
          value: _passwordLabel(entry),
        ),
      (
        icon: Icons.folder_outlined,
        label: entry.isFolder ? '目录前缀' : '对象 key',
        value: entry.key,
      ),
      if (entry.isUnsupported && entry.headerError != null)
        (
          icon: Icons.error_outline_rounded,
          label: '读取结果',
          value: entry.headerError!,
        ),
    ];
    return rows;
  }

  static String _kindLabel(RemoteEntryKind kind) {
    return switch (kind) {
      RemoteEntryKind.folder => '文件夹',
      RemoteEntryKind.video => '加密视频',
      RemoteEntryKind.plainVideo => '普通视频',
      RemoteEntryKind.unsupported => '其他文件',
    };
  }

  static String _passwordLabel(RemoteEntry entry) {
    final header = entry.header;
    if (header == null) {
      return '未知';
    }
    if (header.isDefaultKey) {
      return '默认密钥';
    }
    return entry.nameLocked ? '自定义密码（未解锁）' : '自定义密码（已解锁）';
  }
}
