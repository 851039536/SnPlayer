// lib/widgets/video_tools/video_tool_progress_dialog.dart — 视频工具模态进度弹窗（阶段文案/百分比/取消）

import 'package:flutter/material.dart';

import '../../providers/video_tool_progress_controller.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_sizes.dart';
import '../../theme/app_spacing.dart';
import '../../utils/percent.dart';

/// 视频工具模态进度弹窗
///
/// 不可遮罩/返回键关闭；显示阶段文案、文件名、线性进度与「取消」按钮。
/// controller 随弹窗路由完全卸载而释放，避免退场动画期间提前 dispose。
class VideoToolProgressDialog extends StatelessWidget {
  final VideoToolProgressController controller;

  const VideoToolProgressDialog({super.key, required this.controller});

  static void show(
    BuildContext context,
    VideoToolProgressController controller,
  ) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => _Owner(
        controller: controller,
        child: PopScope(
          canPop: false,
          child: VideoToolProgressDialog(controller: controller),
        ),
      ),
    );
  }

  /// 显示进度弹窗并执行 [action]，结束后关闭弹窗并返回结果
  static Future<T> run<T>(
    BuildContext context, {
    required String label,
    required String fileName,
    required Future<T> Function(VideoToolProgressController controller) action,
  }) async {
    final controller = VideoToolProgressController(
      label: label,
      fileName: fileName,
    );
    show(context, controller);
    try {
      return await action(controller);
    } finally {
      if (context.mounted) {
        Navigator.pop(context);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;

    return AlertDialog(
      content: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final progress = controller.progress;
          final percentText =
              progress == null ? '' : PercentFormat.label(progress);
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                controller.stageLabel,
                style: textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              if (controller.fileName.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.spacing2),
                Text(
                  controller.fileName,
                  style: textTheme.bodySmall
                      ?.copyWith(color: colorScheme.onSurfaceVariant),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
              const SizedBox(height: AppSpacing.spacing4),
              ClipRRect(
                borderRadius: BorderRadius.circular(AppRadius.sm),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: AppSizes.progressBarHeight,
                ),
              ),
              if (percentText.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.spacing2),
                Align(
                  alignment: Alignment.centerRight,
                  child: Text(
                    percentText,
                    style: textTheme.labelMedium?.copyWith(
                      color: colorScheme.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ],
          );
        },
      ),
      actions: [
        ListenableBuilder(
          listenable: controller,
          builder: (context, _) {
            return TextButton(
              onPressed: controller.cancelling ? null : controller.requestCancel,
              child: Text(controller.cancelling ? '正在取消…' : '取消'),
            );
          },
        ),
      ],
    );
  }
}

class _Owner extends StatefulWidget {
  final VideoToolProgressController controller;
  final Widget child;

  const _Owner({required this.controller, required this.child});

  @override
  State<_Owner> createState() => _OwnerState();
}

class _OwnerState extends State<_Owner> {
  @override
  void dispose() {
    widget.controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
