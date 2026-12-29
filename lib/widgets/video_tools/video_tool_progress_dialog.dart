// lib/widgets/video_tools/video_tool_progress_dialog.dart — 视频工具模态进度弹窗（阶段文案/百分比/取消）

import 'package:flutter/material.dart';

import '../../providers/video_tool_progress_controller.dart';
import '../app_progress_dialog.dart';

/// 视频工具模态进度弹窗
///
/// 不可遮罩/返回键关闭；显示阶段文案、文件名、线性进度与「取消」按钮。
/// controller 随弹窗路由完全卸载而释放；[show] 返回的句柄只关闭本次弹窗自有路由。
class VideoToolProgressDialog extends StatelessWidget {
  final VideoToolProgressController controller;

  const VideoToolProgressDialog({super.key, required this.controller});

  /// 显示进度弹窗并返回自有路由句柄
  static ProgressDialogHandle show(
    BuildContext context,
    VideoToolProgressController controller,
  ) {
    return AppProgressDialog.showWithController<VideoToolProgressController>(
      context,
      controller: controller,
      builder: (c) => VideoToolProgressDialog(controller: c),
    );
  }

  /// 显示进度弹窗并执行 [action]，结束后关闭弹窗并返回结果
  ///
  /// 关闭只移除本次弹窗自有路由；路由完全移除后 controller 才释放。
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
    return AppProgressDialog.runWithController<VideoToolProgressController, T>(
      context,
      controller: controller,
      builder: (c) => VideoToolProgressDialog(controller: c),
      action: action,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        return ProgressDialogBody(
          title: controller.stageLabel,
          fileName: controller.fileName,
          progress: controller.progress,
          actions: [
            TextButton(
              onPressed:
                  controller.cancelling ? null : controller.requestCancel,
              child: Text(controller.cancelling ? '正在取消…' : '取消'),
            ),
          ],
        );
      },
    );
  }
}
