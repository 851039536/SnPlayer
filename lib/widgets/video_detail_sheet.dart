// lib/widgets/video_detail_sheet.dart — 视频详细信息底部弹窗（文件名/大小/路径/文件夹/加密日期等）

import 'package:flutter/material.dart';

import '../models/video_item.dart';
import '../theme/app_colors.dart';
import '../theme/app_sizes.dart';
import '../theme/app_spacing.dart';
import '../utils/file_utils.dart';
import 'app_bottom_sheet.dart';
import 'app_detail_row.dart';
import 'app_icon_tile.dart';

/// 视频详细信息底部弹窗
class VideoDetailSheet {
  VideoDetailSheet._();

  /// 显示视频文件详细信息底部弹窗
  static void show(BuildContext context, VideoItem video) {
    final fileName = video.fileName;
    final ext = video.fileExtension;
    final parentPath = video.parentPath;
    final folderLabel = video.folderName ?? '根目录';

    // 格式化日期
    final dateStr = FileUtils.formatDateTime(video.encryptedAt);

    AppBottomSheet.show<void>(
      context,
      builder: (ctx) => AppBottomSheet(
        title: video.displayName,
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
            AppDetailRow(
              icon: Icons.insert_drive_file_outlined,
              label: '文件名',
              value: fileName,
            ),
            AppDetailRow(
              icon: Icons.category_outlined,
              label: '文件类型',
              value: ext,
            ),
            AppDetailRow(
              icon: Icons.storage_rounded,
              label: '文件大小',
              value: video.formattedSize,
            ),
            AppDetailRow(
              icon: Icons.schedule_rounded,
              label: '视频时长',
              value: video.durationLabel ?? '未知',
            ),
            AppDetailRow(
              icon: Icons.aspect_ratio_rounded,
              label: '分辨率',
              value: video.resolutionLabel ?? '未知',
            ),
            AppDetailRow(
              icon: Icons.folder_outlined,
              label: '存储路径',
              value: parentPath,
            ),
            AppDetailRow(
              icon: Icons.folder_copy_outlined,
              label: '所属文件夹',
              value: folderLabel,
            ),
            AppDetailRow(
              icon: Icons.calendar_today_rounded,
              label: '加密日期',
              value: dateStr,
            ),
            AppDetailRow(
              icon: Icons.fingerprint,
              label: '视频 ID',
              value: video.id,
            ),

            // 关闭按钮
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
}
