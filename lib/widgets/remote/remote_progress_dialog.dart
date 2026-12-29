// lib/widgets/remote/remote_progress_dialog.dart — 云空间上传/下载模态进度对话框（可取消）

import 'package:flutter/material.dart';

import '../../providers/remote_transfer_controller.dart';
import '../app_progress_dialog.dart';

/// 云空间传输进度对话框
///
/// 复用 [ProgressDialogBody] 展示标题/文件名/进度条，并附带「取消」按钮；
/// 返回的句柄只关闭自有路由，controller 随路由完全卸载后释放。
class RemoteProgressDialog extends StatelessWidget {
  final RemoteTransferController controller;

  const RemoteProgressDialog({super.key, required this.controller});

  /// 显示进度对话框并执行 [action]，结束后自动关闭
  static Future<T> run<T>(
    BuildContext context, {
    required String label,
    required Future<T> Function(RemoteTransferController controller) action,
  }) async {
    final controller = RemoteTransferController(label: label);
    return AppProgressDialog.runWithController<RemoteTransferController, T>(
      context,
      controller: controller,
      builder: (c) => RemoteProgressDialog(controller: c),
      action: action,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final countText = controller.total > 1
            ? '（${controller.current}/${controller.total}）'
            : '';
        return ProgressDialogBody(
          title: '${controller.label}$countText',
          fileName: controller.fileName,
          progress: controller.progress,
          actions: <Widget>[
            TextButton(
              onPressed: controller.isCancelled ? null : controller.cancel,
              child: Text(controller.isCancelled ? '正在取消…' : '取消'),
            ),
          ],
        );
      },
    );
  }
}
