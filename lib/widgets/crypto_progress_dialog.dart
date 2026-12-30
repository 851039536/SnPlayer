// lib/widgets/crypto_progress_dialog.dart — 加解密模态进度对话框（批量文件计数 + 百分比进度条）

import 'package:flutter/material.dart';

import '../providers/crypto_progress_controller.dart';
import '../utils/percent.dart';
import 'app_progress_dialog.dart';

/// 模态进度对话框
///
/// 不可点击遮罩或返回键关闭。常规场景优先用 [run]：自动完成显示/关闭/释放；
/// 需要在执行中切换文案时也可用 [show]（controller 随弹窗路由完全卸载而释放）。
/// [show] 返回的句柄只关闭本次弹窗自有路由，不会误关覆盖路由。
class CryptoProgressDialog extends StatelessWidget {
  final CryptoProgressController controller;

  const CryptoProgressDialog({super.key, required this.controller});

  /// 显示进度对话框并返回自有路由句柄
  ///
  /// controller 在弹窗路由完全移除后才释放；返回的句柄只关闭本次弹窗自有路由。
  static ProgressDialogHandle show(
    BuildContext context,
    CryptoProgressController controller,
  ) {
    return AppProgressDialog.showWithController<CryptoProgressController>(
      context,
      controller: controller,
      builder: (c) => CryptoProgressDialog(controller: c),
    );
  }

  /// 显示进度对话框并执行 [action]，结束后自动关闭
  ///
  /// 关闭只移除本次弹窗自有路由（不盲目 pop 栈顶）；路由完全移除后 controller
  /// 才释放，避免退场动画期间提前 dispose；页面 context 卸载后也能正常关闭。
  /// [action] 抛出的异常会原样向上抛出，由调用方决定提示方式。
  static Future<T> run<T>(
    BuildContext context, {
    required String label,
    String? fileName,
    double? progress,
    required Future<T> Function(CryptoProgressController controller) action,
  }) async {
    final controller = CryptoProgressController(
      label: label,
      fileName: fileName ?? '',
      progress: progress,
    );
    return AppProgressDialog.runWithController<CryptoProgressController, T>(
      context,
      controller: controller,
      builder: (c) => CryptoProgressDialog(controller: c),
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
        );
      },
    );
  }
}
