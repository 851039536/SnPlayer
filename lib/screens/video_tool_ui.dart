// lib/screens/video_tool_ui.dart — 视频工具共用 UI 辅助（错误弹窗/密码收集/解锁预览/进度与提示回调）

import 'package:flutter/material.dart';

import '../models/video_item.dart';
import '../providers/video_list_provider.dart';
import '../providers/video_tool_progress_controller.dart';
import '../services/video_tool_pipeline.dart';
import '../services/video_tool_password_service.dart';
import '../utils/video_tool_errors.dart';
import '../widgets/app_dialog.dart';
import '../widgets/app_snack_bar.dart';
import '../widgets/video_tools/video_tool_progress_dialog.dart';
import '../widgets/video_dialogs.dart';

/// 带模态进度弹窗地执行视频工具任务（测试可注入不弹窗版本）
typedef VideoToolProgressInvoker = Future<VideoToolOutcome> Function(
  BuildContext context, {
  required String label,
  required String fileName,
  required Future<VideoToolOutcome> Function(
    VideoToolProgressController controller,
  ) action,
});

/// 执行前逐文件收集自定义密码（仅局部返回）
typedef VideoToolPasswordCollector = Future<Map<String, String>> Function(
  BuildContext context,
  List<VideoItem> videos,
);

/// 展示完成/汇总提示
typedef VideoToolNoticePresenter = void Function(
  BuildContext context,
  String message,
);

/// 展示已取消提示
typedef VideoToolCancelledPresenter = void Function(BuildContext context);

/// 视频工具 UI 辅助
class VideoToolUi {
  VideoToolUi._();

  /// 显示处理失败弹窗（错误对象为 VideoToolException 时展示其映射文案）
  static Future<void> showError(BuildContext context, Object error) {
    final message = error is VideoToolException
        ? error.message
        : VideoToolErrorMapper.messageFor(VideoToolErrorMapper.unknown);
    return showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('处理失败'),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  /// 提示已取消
  static void showCancelled(BuildContext context) {
    AppSnackBar.show(context, '已取消');
  }

  /// 展示完成/汇总提示
  static void showNotice(BuildContext context, String message) {
    AppSnackBar.show(context, message);
  }

  /// 弹模态进度窗执行任务（默认实现，测试可替换为不弹窗回调）
  static Future<VideoToolOutcome> runProgress(
    BuildContext context, {
    required String label,
    required String fileName,
    required Future<VideoToolOutcome> Function(
      VideoToolProgressController controller,
    ) action,
  }) {
    return VideoToolProgressDialog.run<VideoToolOutcome>(
      context,
      label: label,
      fileName: fileName,
      action: action,
    );
  }

  /// 裁剪预览前确保自定义密码文件已解锁（写入本次运行内存缓存）
  static Future<bool> ensurePreviewUnlocked(
    BuildContext context,
    VideoItem video,
    VideoListProvider provider,
  ) async {
    if (!video.nameLocked) {
      return true;
    }
    final unlocked = await VideoDialogs.showPasswordDialog(
      context,
      onSubmit: (password) => provider.unlockVideo(video, password),
    );
    return unlocked && context.mounted;
  }

  /// 执行前逐文件收集自定义密码（仅局部返回，不写入任何缓存/状态）
  ///
  /// 取消输入时抛 [VideoToolException]（code = VIDEO_TOOL_CANCELLED）。
  static Future<Map<String, String>> collectPasswords(
    BuildContext context,
    List<VideoItem> videos,
  ) async {
    final passwords = <String, String>{};
    final seen = <String>{};
    for (final video in videos) {
      if (!seen.add(video.id)) {
        continue;
      }
      final bool requires;
      try {
        requires = await VideoToolPasswordService.requiresPassword(video.encPath);
      } catch (e) {
        throw VideoToolException(
          VideoToolErrorMapper.ioError,
          detail: e.toString(),
        );
      }
      if (!requires) {
        continue;
      }
      if (!context.mounted) {
        throw const VideoToolException(VideoToolErrorMapper.cancelled);
      }
      final entered = await AppDialog.prompt<String>(
        context,
        title: '输入文件密码',
        confirmText: '确定',
        hintText: video.displayName,
        obscureText: true,
        trimValue: false,
        onSubmit: (password) async {
          if (password.isEmpty) {
            return (result: null, error: '请输入密码');
          }
          final error =
              await VideoToolPasswordService.verify(video.encPath, password);
          if (error != null) {
            return (result: null, error: error);
          }
          return (result: password, error: null);
        },
      );
      if (entered == null) {
        throw const VideoToolException(VideoToolErrorMapper.cancelled);
      }
      passwords[video.id] = entered;
    }
    return passwords;
  }
}
