// lib/services/video_tool_job_token.dart — 视频工具任务取消令牌（阶段间检查 + 转码阶段回调取消）

import 'dart:async';

import '../utils/video_tool_errors.dart';

/// 视频任务取消令牌
///
/// 解密/加密阶段无法中断底层 Isolate，只置取消标记并在当前步骤结束后抛出；
/// 转码阶段绑定取消回调后立即取消原生 Media3 任务。
class VideoToolJobToken {
  bool _cancelled = false;
  Future<void> Function()? _activeCancel;

  bool get isCancelled => _cancelled;

  /// 绑定/解绑当前阶段可立即执行的取消动作（转码阶段使用）
  void bind(Future<void> Function()? cancel) {
    _activeCancel = cancel;
    if (_cancelled && cancel != null) {
      unawaited(cancel());
    }
  }

  /// 请求取消（可重复调用，仅首次触发活动取消动作）
  void requestCancel() {
    if (_cancelled) {
      return;
    }
    _cancelled = true;
    final cancel = _activeCancel;
    if (cancel != null) {
      unawaited(cancel());
    }
  }

  /// 已取消则抛出取消异常（在阶段边界调用）
  void throwIfCancelled() {
    if (_cancelled) {
      throw const VideoToolException(VideoToolErrorMapper.cancelled);
    }
  }
}
