// lib/widgets/video_tools/video_tool_task_banner.dart — 视频工具后台任务进度横幅（非模态：阶段/文件名/百分比/取消）

import 'package:flutter/material.dart';

import '../../providers/video_tool_task_controller.dart';
import '../../theme/app_font_size.dart';
import '../../theme/app_sizes.dart';
import '../../theme/app_spacing.dart';

/// 非模态后台任务进度横幅：空闲时不占位，任务进行中显示阶段、文件名、进度与取消按钮
class VideoToolTaskBanner extends StatelessWidget {
  final VideoToolTaskController controller;

  const VideoToolTaskBanner({super.key, required this.controller});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final progress = controller.current;
        if (progress == null) {
          return const SizedBox.shrink();
        }
        final colorScheme = Theme.of(context).colorScheme;
        final textTheme = Theme.of(context).textTheme;
        final value = progress.progress;
        final percentText = value == null ? '' : '${(value * 100).round()}%';
        return Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.spacing3,
            vertical: AppSpacing.spacing2,
          ),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerHighest,
            border: Border(
              bottom: BorderSide(color: colorScheme.outlineVariant),
            ),
          ),
          child: Row(
            children: [
              Icon(
                Icons.movie_filter_rounded,
                size: AppSizes.iconXs,
                color: colorScheme.primary,
              ),
              const SizedBox(width: AppSpacing.spacing2),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      progress.fileName.isEmpty
                          ? progress.stageLabel
                          : '${progress.stageLabel} · ${progress.fileName}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.bodySmall?.copyWith(
                        fontSize: AppFontSize.xs,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.spacing1),
                    Row(
                      children: [
                        Expanded(
                          child: LinearProgressIndicator(
                            value: value,
                            minHeight: AppSizes.playerTrackHeight,
                          ),
                        ),
                        if (percentText.isNotEmpty) ...[
                          const SizedBox(width: AppSpacing.spacing2),
                          Text(
                            percentText,
                            style: textTheme.bodySmall?.copyWith(
                              fontSize: AppFontSize.xs,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.spacing2),
              TextButton(
                onPressed:
                    progress.cancelling ? null : controller.requestCancel,
                child: Text(progress.cancelling ? '正在取消…' : '取消'),
              ),
            ],
          ),
        );
      },
    );
  }
}
