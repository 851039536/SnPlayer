// lib/widgets/video_detail_sheet.dart — 视频详细信息底部弹窗（文件名/大小/路径/文件夹/加密日期等）

import 'package:flutter/material.dart';

import '../models/video_item.dart';
import '../theme/app_colors.dart';
import '../theme/app_radius.dart';
import '../theme/app_sizes.dart';
import '../theme/app_spacing.dart';
import 'app_bottom_sheet.dart';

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
    final dt = video.encryptedAt;
    final dateStr =
        '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} '
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}:'
        '${dt.second.toString().padLeft(2, '0')}';

    AppBottomSheet.show<void>(
      context,
      builder: (ctx) => AppBottomSheet(
        title: video.displayName,
        leading: Container(
          width: AppSizes.iconXxl,
          height: AppSizes.iconXxl,
          decoration: BoxDecoration(
            color: AppColors.brand.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(AppRadius.lg),
          ),
          child: const Icon(
            Icons.info_outline_rounded,
            color: AppColors.brand,
            size: AppSizes.iconMd,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildDetailRow(ctx, Icons.insert_drive_file_outlined, '文件名', fileName),
            _buildDetailRow(ctx, Icons.category_outlined, '文件类型', ext),
            _buildDetailRow(ctx, Icons.storage_rounded, '文件大小', video.formattedSize),
            _buildDetailRow(ctx, Icons.schedule_rounded, '视频时长',
                video.durationLabel ?? '未知'),
            _buildDetailRow(ctx, Icons.aspect_ratio_rounded, '分辨率',
                video.resolutionLabel ?? '未知'),
            _buildDetailRow(ctx, Icons.folder_outlined, '存储路径', parentPath),
            _buildDetailRow(ctx, Icons.folder_copy_outlined, '所属文件夹', folderLabel),
            _buildDetailRow(ctx, Icons.calendar_today_rounded, '加密日期', dateStr),
            _buildDetailRow(ctx, Icons.fingerprint, '视频 ID', video.id),

            // 关闭按钮
            const SizedBox(height: AppSpacing.spacing2),
            Padding(
              padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.spacing4),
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

  /// 详情行：左侧图标 + 标签 + 右侧值
  static Widget _buildDetailRow(
    BuildContext ctx,
    IconData icon,
    String label,
    String value,
  ) {
    final colorScheme = Theme.of(ctx).colorScheme;

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sheetHorizontal,
        vertical: AppSpacing.spacing3,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: AppSizes.iconXs, color: colorScheme.onSurfaceVariant),
          const SizedBox(width: AppSpacing.spacing4),
          SizedBox(
            width: AppSizes.detailLabelWidth,
            child: Text(
              label,
              style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.spacing3),
          Expanded(
            child: Text(
              value,
              style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
