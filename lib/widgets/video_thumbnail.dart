// lib/widgets/video_thumbnail.dart — 视频缩略图展示（16:9 / #f6f8fa 浅底 / 锁定挂锁 / 蓝色播放占位）

import 'dart:io';

import 'package:flutter/material.dart';

import '../models/video_item.dart';
import '../theme/app_colors.dart';
import '../theme/app_sizes.dart';

/// 视频缩略图展示组件
///
/// 填充父容器（调用方按 16:9 约束）：就绪显示磁盘缓存图（cover）；
/// 锁定显示灰色挂锁；无缓存/加载中/失败显示蓝色播放占位图标。
class VideoThumbnail extends StatelessWidget {
  final VideoItem video;

  const VideoThumbnail({super.key, required this.video});

  @override
  Widget build(BuildContext context) {
    final cachePath = video.thumbCachePath;
    final locked = video.nameLocked;

    return Container(
      decoration: const BoxDecoration(
        color: AppColors.canvasSubtle,
        border: Border(
          bottom: BorderSide(color: AppColors.borderMuted, width: 1),
        ),
      ),
      alignment: Alignment.center,
      child: _buildContent(locked, cachePath),
    );
  }

  Widget _buildContent(bool locked, String? cachePath) {
    if (locked) {
      return Semantics(
        label: '文件已锁定，解锁后可显示缩略图',
        child: const Icon(
          Icons.lock_rounded,
          size: AppSizes.thumbnailPlaceholderIcon,
          color: AppColors.textMuted,
        ),
      );
    }
    if (cachePath != null) {
      return Image.file(
        File(cachePath),
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        errorBuilder: (_, __, ___) => _buildVideoPlaceholder(),
      );
    }
    return _buildVideoPlaceholder();
  }

  Widget _buildVideoPlaceholder() {
    return const Icon(
      Icons.play_circle_outline_rounded,
      size: AppSizes.thumbnailPlaceholderIcon,
      color: AppColors.brand,
    );
  }
}
