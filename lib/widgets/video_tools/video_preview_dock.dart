// lib/widgets/video_tools/video_preview_dock.dart — 视频工具常驻预览（舞台/展开播放条/折叠条）

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../models/video_item.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_font_size.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_sizes.dart';
import '../../theme/app_spacing.dart';
import '../../utils/percent.dart';
import '../../utils/video_tool_time.dart';

/// 预览画面舞台（固定深色播放区，含加载/错误覆盖）
class VideoPreviewStage extends StatelessWidget {
  final VideoPlayerController? controller;
  final bool loading;
  final double? decryptProgress;
  final String? error;
  final VoidCallback? onTapVideo;

  const VideoPreviewStage({
    super.key,
    required this.controller,
    required this.loading,
    this.decryptProgress,
    this.error,
    this.onTapVideo,
  });

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.sizeOf(context);
    final height =
        math.min(screenSize.width * 9 / 16, screenSize.height * 0.38);
    final Widget child;
    final currentError = error;
    if (loading) {
      child = _buildLoading(context);
    } else if (currentError != null) {
      child = _buildError(currentError);
    } else if (controller != null && controller!.value.isInitialized) {
      child = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTapVideo,
        child: Center(
          child: AspectRatio(
            aspectRatio: controller!.value.aspectRatio > 0
                ? controller!.value.aspectRatio
                : 16 / 9,
            child: VideoPlayer(controller!),
          ),
        ),
      );
    } else {
      child = const SizedBox.shrink();
    }
    return Container(
      height: height < 150 ? 150 : height,
      color: AppColors.playerStage,
      alignment: Alignment.center,
      child: child,
    );
  }

  Widget _buildLoading(BuildContext context) {
    final progress = decryptProgress;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.spacing6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (progress == null)
            const SizedBox(
              width: AppSizes.iconLg,
              height: AppSizes.iconLg,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: AppColors.playerAccent,
              ),
            )
          else
            Column(
              children: [
                LinearProgressIndicator(
                  value: progress,
                  minHeight: AppSizes.progressBarHeight,
                  backgroundColor: AppColors.playerTrack,
                  color: AppColors.playerAccent,
                ),
                const SizedBox(height: AppSpacing.spacing2),
                Text(
                  '正在解密 ${PercentFormat.label(progress)}',
                  style: const TextStyle(
                    color: AppColors.playerOnSurfaceMuted,
                    fontSize: AppFontSize.xs,
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildError(String message) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.spacing5),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.error_outline_rounded,
            color: AppColors.playerDanger,
            size: AppSizes.iconXl,
          ),
          const SizedBox(height: AppSpacing.spacing2),
          Text(
            message,
            textAlign: TextAlign.center,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: AppColors.playerOnSurface,
              fontSize: AppFontSize.compact,
            ),
          ),
        ],
      ),
    );
  }
}

/// 展开态紧凑播放器条（跳到起止/播放暂停/时间/来源/更换/清除）
class PreviewPlayerBar extends StatelessWidget {
  final VideoItem source;
  final bool playing;
  final bool enabled;
  final int positionMs;
  final int durationMs;
  final VoidCallback onSeekStart;
  final VoidCallback onTogglePlay;
  final VoidCallback onSeekEnd;
  final VoidCallback? onReplace;
  final VoidCallback? onClear;

  const PreviewPlayerBar({
    super.key,
    required this.source,
    required this.playing,
    required this.enabled,
    required this.positionMs,
    required this.durationMs,
    required this.onSeekStart,
    required this.onTogglePlay,
    required this.onSeekEnd,
    required this.onReplace,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    final meta = [
      if (source.resolutionLabel != null) source.resolutionLabel!,
      source.formattedSize,
    ].join(' · ');
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.spacing3,
        vertical: AppSpacing.spacing2,
      ),
      decoration: const BoxDecoration(
        color: AppColors.playerSurface,
        border: Border(
          bottom: BorderSide(color: AppColors.playerBorder, width: 1),
        ),
      ),
      // 上下两行固定分区：上行为选区定位/播放控制，下行为来源信息与更换/清除；
      // 窄屏不再用 Wrap 乱序折行，文件名与元信息收缩省略即可。
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              _iconButton(
                icon: Icons.skip_previous_rounded,
                tooltip: '跳到选区起点',
                onPressed: enabled ? onSeekStart : null,
              ),
              const SizedBox(width: AppSpacing.spacing1),
              SizedBox(
                width: AppSizes.iconButtonSm,
                height: AppSizes.iconButtonSm,
                child: IconButton(
                  tooltip: playing ? '暂停' : '播放',
                  padding: EdgeInsets.zero,
                  iconSize: AppSizes.iconSm,
                  style: IconButton.styleFrom(
                    backgroundColor: AppColors.playerAccent,
                    foregroundColor: AppColors.playerOnAccent,
                    shape: const CircleBorder(),
                  ),
                  onPressed: enabled ? onTogglePlay : null,
                  icon: Icon(
                    playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.spacing1),
              _iconButton(
                icon: Icons.skip_next_rounded,
                tooltip: '跳到选区终点',
                onPressed: enabled ? onSeekEnd : null,
              ),
              const SizedBox(width: AppSpacing.spacing2),
              Text(
                '${formatVideoToolTime(positionMs)} / '
                '${formatVideoToolTime(durationMs)}',
                style: const TextStyle(
                  color: AppColors.playerOnSurface,
                  fontSize: AppFontSize.xs,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.spacing2),
          Row(
            children: [
              // 文件名与元信息按约 3:2 让出宽度：窄屏/大字体会收缩省略，
              // 避免把右侧「更换/清除」按钮挤出预览条。
              Flexible(
                flex: 3,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 140),
                  child: Text(
                    source.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    softWrap: false,
                    style: const TextStyle(
                      color: AppColors.playerOnSurface,
                      fontSize: AppFontSize.xs,
                    ),
                  ),
                ),
              ),
              if (meta.isNotEmpty) ...[
                const SizedBox(width: AppSpacing.spacing2),
                Flexible(
                  flex: 2,
                  child: Text(
                    meta,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    softWrap: false,
                    style: const TextStyle(
                      color: AppColors.playerOnSurfaceMuted,
                      fontSize: AppFontSize.xs,
                    ),
                  ),
                ),
              ],
              const SizedBox(width: AppSpacing.spacing2),
              _textButton(
                icon: Icons.swap_horiz_rounded,
                label: '更换',
                onPressed: onReplace,
              ),
              _textButton(
                icon: Icons.close_rounded,
                label: '清除',
                color: AppColors.playerDanger,
                onPressed: onClear,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _iconButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback? onPressed,
  }) {
    return IconButton(
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints(
        minWidth: AppSizes.iconButtonSm,
        minHeight: AppSizes.iconButtonSm,
      ),
      padding: EdgeInsets.zero,
      iconSize: AppSizes.iconSm,
      color: AppColors.playerOnSurface,
      onPressed: onPressed,
      icon: Icon(icon),
    );
  }

  Widget _textButton({
    required IconData icon,
    required String label,
    required VoidCallback? onPressed,
    Color color = AppColors.playerOnSurface,
  }) {
    return TextButton.icon(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: color,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.spacing2),
        minimumSize: const Size(0, AppSizes.iconButtonXs),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      icon: Icon(icon, size: AppSizes.iconXs),
      label: Text(label, style: const TextStyle(fontSize: AppFontSize.xs)),
    );
  }
}

/// 折叠态紧凑预览条（其他页签时显示，点击可返回裁剪）
class CollapsedPreviewBar extends StatelessWidget {
  final VideoItem source;
  final bool playing;
  final int positionMs;
  final int durationMs;
  final VoidCallback onTogglePlay;
  final VoidCallback onBackToTrim;

  /// 高频播放位置通知源；提供后仅时间文字跟随它重建
  final ValueListenable<int>? positionListenable;

  const CollapsedPreviewBar({
    super.key,
    required this.source,
    required this.playing,
    required this.positionMs,
    required this.durationMs,
    required this.onTogglePlay,
    required this.onBackToTrim,
    this.positionListenable,
  });

  Widget _buildTimeText(BuildContext context, TextTheme textTheme) {
    final colorScheme = Theme.of(context).colorScheme;
    Widget text(int ms) => Text(
          '${formatVideoToolTime(ms)} / '
          '${formatVideoToolTime(durationMs)}',
          style: textTheme.bodySmall?.copyWith(
            color: colorScheme.primary,
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        );
    final listenable = positionListenable;
    if (listenable == null) {
      return text(positionMs);
    }
    return ValueListenableBuilder<int>(
      valueListenable: listenable,
      builder: (context, ms, _) => text(ms),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.spacing3,
        vertical: AppSpacing.spacing2,
      ),
      decoration: BoxDecoration(
        color: AppColors.canvasSubtle,
        border: Border.all(color: colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      child: Row(
        children: [
          SizedBox(
            width: AppSizes.iconButtonXs,
            height: AppSizes.iconButtonXs,
            child: IconButton(
              tooltip: playing ? '暂停' : '播放',
              padding: EdgeInsets.zero,
              iconSize: AppSizes.iconSm,
              style: IconButton.styleFrom(
                backgroundColor: colorScheme.primary,
                foregroundColor: colorScheme.onPrimary,
                shape: const CircleBorder(),
              ),
              onPressed: onTogglePlay,
              icon: Icon(
                playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.spacing2),
          _buildTimeText(context, textTheme),
          const SizedBox(width: AppSpacing.spacing2),
          Expanded(
            child: Text(
              source.displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.spacing2),
          OutlinedButton(
            onPressed: onBackToTrim,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, AppSizes.iconButtonXs),
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.spacing3,
              ),
            ),
            child: const Text('返回裁剪'),
          ),
        ],
      ),
    );
  }
}
