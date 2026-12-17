// lib/widgets/video_card.dart — 视频卡片（缩略图/标题/大小/文件夹标签/处理状态徽章）

import 'dart:io';

import 'package:flutter/material.dart';

import '../config/media.dart';
import '../models/video_item.dart';
import '../theme/app_colors.dart';
import '../theme/app_radius.dart';
import '../theme/app_sizes.dart';
import '../theme/app_spacing.dart';
import 'folder_tag.dart';
import 'processing_badge.dart';

/// 视频卡片组件
///
/// 展示缩略图 + 标题 + 文件大小 + 处理状态
/// 使用 Image.file + cacheWidth/cacheHeight 替代 Image.memory，
/// 缩略图由 Flutter 内置 ImageCache 管理内存（LRU 淘汰）
class VideoCard extends StatelessWidget {
  final VideoItem video;
  final String? processingState;
  final VoidCallback onTap;

  /// 所属文件夹的显示名（null = 根目录，或未提供）
  ///
  /// 注意不能直接用 [VideoItem.folderName]：那是物理目录名
  /// （如 folder_20260728153000_a1b2c3），对用户无意义。
  final String? folderLabel;

  /// 所属文件夹的颜色（十六进制），与文件夹标签栏保持一致
  final String? folderColor;

  const VideoCard({
    super.key,
    required this.video,
    this.processingState,
    required this.onTap,
    this.folderLabel,
    this.folderColor,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    // 网格卡片高度由宽高比固定，限制超大字号避免信息区溢出
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.3,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 缩略图占满信息区之外的剩余高度：信息区按内容收底，
              // 避免根目录视频（无文件夹标签）在卡片下半部留下大块空白
              Expanded(child: _buildThumbnail(context, colorScheme)),
              _buildInfo(context, colorScheme),
            ],
          ),
        ),
      ),
    );
  }

  /// 信息区域（标题 / 文件大小 / 文件夹标签）
  Widget _buildInfo(BuildContext context, ColorScheme colorScheme) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          AppSpacing.spacing2, AppSpacing.spacing2, AppSpacing.spacing2, AppSpacing.spacing1),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // 标题
          Text(
            video.displayName,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
          ),
          const SizedBox(height: AppSpacing.spacing1),
          // 文件大小 + 处理状态
          Row(
            children: [
              Icon(
                Icons.movie_outlined,
                size: AppSizes.iconSm,
                color: colorScheme.onSurfaceVariant,
              ),
              const SizedBox(width: AppSpacing.spacing1),
              Expanded(
                child: Text(
                  video.formattedSize,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (processingState != null) ...[
                const SizedBox(width: AppSpacing.spacing1),
                ProcessingBadge(state: processingState!),
              ],
            ],
          ),
          if (folderLabel != null) ...[
            const SizedBox(height: AppSpacing.spacing2),
            FolderTag(label: folderLabel!, colorHex: folderColor),
          ],
        ],
      ),
    );
  }

  Widget _buildThumbnail(BuildContext context, ColorScheme colorScheme) {
    // 不再固定 16:9：由父级 Expanded 分配高度，图片裁切填满，避免卡片留白
    return Stack(
      fit: StackFit.expand,
      children: [
          // 磁盘缓存缩略图或占位符
          // 纯内存判断 thumbCachePath != null，避免同步 I/O
          // errorBuilder 兜底：缓存文件被意外清理时回退占位图
          if (video.thumbCachePath != null)
            Image.file(
              File(video.thumbCachePath!),
              fit: BoxFit.cover,
              cacheWidth: thumbnailWidth,
              cacheHeight: thumbnailHeight,
              errorBuilder: (_, __, ___) => _buildPlaceholder(colorScheme),
            )
          else
            _buildPlaceholder(colorScheme),

          // 播放按钮覆盖层
          Positioned.fill(
            child: Center(
              child: Container(
                width: AppSizes.iconButtonMd,
                height: AppSizes.iconButtonMd,
                decoration: BoxDecoration(
                  color: AppColors.playerOverlay,
                  borderRadius: BorderRadius.circular(AppSizes.iconButtonMd / 2),
                ),
                child: const Icon(
                  Icons.play_arrow_rounded,
                  color: AppColors.playerOnAccent,
                  size: AppSizes.iconXl,
                ),
              ),
            ),
          ),

          // 时长角标（元信息就绪后显示）
          if (video.durationLabel != null)
            Positioned(
              right: AppSpacing.spacing1,
              bottom: AppSpacing.spacing1,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.spacing1,
                  vertical: AppSpacing.badgeVertical,
                ),
                decoration: BoxDecoration(
                  color: AppColors.playerOverlay,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Text(
                  video.durationLabel!,
                  style: Theme.of(context)
                      .textTheme
                      .labelSmall
                      ?.copyWith(color: AppColors.playerOnAccent),
                ),
              ),
            ),
      ],
    );
  }

  Widget _buildPlaceholder(ColorScheme colorScheme) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            colorScheme.primaryContainer.withValues(alpha: 0.3),
            colorScheme.secondaryContainer.withValues(alpha: 0.3),
          ],
        ),
      ),
      child: Center(
        child: Icon(
          Icons.video_library_rounded,
          size: AppSizes.iconXxl,
          color: colorScheme.onSurface.withValues(alpha: 0.2),
        ),
      ),
    );
  }
}
