// lib/widgets/remote/remote_progress_dialog.dart — 云空间上传/下载模态进度对话框（可取消）

import 'package:flutter/material.dart';

import '../../providers/remote_transfer_controller.dart';
import '../../utils/percent.dart';
import '../app_progress_dialog.dart';

/// 云空间传输进度对话框
///
/// 复用 [ProgressDialogBody] 展示标题/文件名/进度条，并附带「取消」按钮；
/// 返回的句柄只关闭自有路由，controller 随路由完全卸载后释放。
class RemoteProgressDialog extends StatelessWidget {
  final RemoteTransferController controller;

  /// 标题前置语义图标（上传/下载/移动/删除各用对应图标）
  final IconData icon;

  /// 危险操作（如远端删除）图标使用错误色
  final bool destructive;

  const RemoteProgressDialog({
    super.key,
    required this.controller,
    this.icon = Icons.cloud_sync_rounded,
    this.destructive = false,
  });

  /// 显示进度对话框并执行 [action]，结束后自动关闭
  static Future<T> run<T>(
    BuildContext context, {
    required String label,
    IconData icon = Icons.cloud_sync_rounded,
    bool destructive = false,
    required Future<T> Function(RemoteTransferController controller) action,
  }) async {
    final controller = RemoteTransferController(label: label);
    return AppProgressDialog.runWithController<RemoteTransferController, T>(
      context,
      controller: controller,
      builder: (c) => RemoteProgressDialog(
        controller: c,
        icon: icon,
        destructive: destructive,
      ),
      action: action,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        return ProgressDialogBody(
          title: formatProgressTitle(
            controller.label,
            controller.current,
            controller.total,
          ),
          fileName: controller.fileName,
          progress: controller.progress,
          icon: icon,
          destructive: destructive,
          actions: <Widget>[
            TextButton(
              onPressed: controller.isCancelled || !controller.cancelable
                  ? null
                  : controller.cancel,
              child: Text(
                controller.isCancelled
                    ? '正在取消…'
                    : (controller.cancelable ? '取消' : '加密中不可中断'),
              ),
            ),
          ],
        );
      },
    );
  }
}
