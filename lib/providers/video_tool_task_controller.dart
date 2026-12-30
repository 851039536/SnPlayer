// lib/providers/video_tool_task_controller.dart — 视频工具后台任务状态（非模态进度/取消；单任务串行）

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../services/file_intent_gateway.dart';
import '../services/video_tool_pipeline.dart';
import '../utils/video_tool_errors.dart';
import 'video_tool_progress_controller.dart';

/// 视频工具任务进度门面（非模态）
///
/// 任务在后台运行，不弹模态窗、不阻塞页面；当前任务的阶段/进度/取消状态
/// 集中在此，由任意页面的进度横幅监听展示。同一时间只允许一个任务。
class VideoToolTaskController extends ChangeNotifier {
  VideoToolProgressController? _current;

  /// 当前任务进度（null 表示空闲）
  VideoToolProgressController? get current => _current;

  /// 是否有任务进行中
  bool get active => _current != null;

  /// 以非模态方式执行任务：进度经 [current] 通知，结束（成功/失败/取消）后自动清空
  Future<VideoToolOutcome> run(
    String label,
    String fileName,
    Future<VideoToolOutcome> Function(VideoToolProgressController controller)
        action,
  ) async {
    if (_current != null) {
      throw const VideoToolException(VideoToolErrorMapper.busy);
    }
    final controller = VideoToolProgressController(
      label: label,
      fileName: fileName,
    );
    _current = controller;
    controller.addListener(_forwardProgress);
    notifyListeners();
    // 息屏/切后台保活：原生前台服务持有 CPU 唤醒锁，覆盖解密、转换与重加密全过程
    unawaited(FileIntentGateway.setVideoToolTaskActive(true));
    try {
      return await action(controller);
    } finally {
      controller.removeListener(_forwardProgress);
      _current = null;
      notifyListeners();
      controller.dispose();
      unawaited(FileIntentGateway.setVideoToolTaskActive(false));
    }
  }

  /// 请求取消当前任务（幂等；具体取消由任务绑定的取消回调执行）
  void requestCancel() {
    _current?.requestCancel();
  }

  void _forwardProgress() {
    notifyListeners();
  }
}
