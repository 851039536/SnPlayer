// lib/widgets/video_detail_sheet.dart — 视频详细信息底部弹窗（文件名/大小/路径/文件夹/加密日期等）

import 'package:flutter/material.dart';

import '../models/video_item.dart';
import '../utils/file_utils.dart';
import 'app_detail_row.dart';
import 'detail_sheet.dart';

/// 视频详细信息底部弹窗
class VideoDetailSheet {
  VideoDetailSheet._();

  /// 显示视频文件详细信息底部弹窗
  static void show(BuildContext context, VideoItem video) {
    DetailSheet.show(
      context,
      title: video.displayName,
      rows: [
        AppDetailRow(
          icon: Icons.insert_drive_file_outlined,
          label: '文件名',
          value: video.fileName,
        ),
        AppDetailRow(
          icon: Icons.category_outlined,
          label: '文件类型',
          value: video.fileExtension,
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
          value: video.parentPath,
        ),
        AppDetailRow(
          icon: Icons.folder_copy_outlined,
          label: '所属文件夹',
          value: video.folderName ?? '根目录',
        ),
        AppDetailRow(
          icon: Icons.calendar_today_rounded,
          label: '加密日期',
          value: FileUtils.formatDateTime(video.encryptedAt),
        ),
        AppDetailRow(
          icon: Icons.fingerprint,
          label: '视频 ID',
          value: video.id,
        ),
      ],
    );
  }
}
