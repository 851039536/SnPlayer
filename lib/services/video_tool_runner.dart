// lib/services/video_tool_runner.dart — 原生视频转换任务封装（事件过滤/进度/取消等待）

import 'dart:async';

import '../models/video_transform_event.dart';
import '../models/video_transform_spec.dart';
import '../utils/video_tool_errors.dart';
import 'file_intent_gateway.dart';

/// 原生视频转换任务运行器
///
/// 将 MethodChannel 的分散事件收敛为一次 Future：按 taskId 过滤，
/// 完成返回输出路径，失败/取消抛 [VideoToolException]。
class VideoToolRunner {
  final Future<void> Function(Map<String, dynamic> args) _startTransform;
  final Future<void> Function(String taskId) _cancelTransform;
  final void Function(void Function(String method, dynamic arguments)?)
      _setListener;

  String? _activeTaskId;
  Completer<String>? _activeCompleter;
  Timer? _cancelFallback;

  VideoToolRunner({
    Future<void> Function(Map<String, dynamic> args)? startTransform,
    Future<void> Function(String taskId)? cancelTransform,
    void Function(void Function(String method, dynamic arguments)?)?
        setListener,
  })  : _startTransform = startTransform ?? FileIntentGateway.startVideoTransform,
        _cancelTransform =
            cancelTransform ?? FileIntentGateway.cancelVideoTransform,
        _setListener = setListener ?? FileIntentGateway.setVideoTransformListener;

  bool get isBusy => _activeTaskId != null;

  /// 执行转换任务，返回原生产出的明文路径
  Future<String> run(
    VideoTransformSpec spec, {
    void Function(double progress)? onProgress,
  }) async {
    if (_activeTaskId != null) {
      throw const VideoToolException(VideoToolErrorMapper.busy);
    }
    final completer = Completer<String>();
    _activeTaskId = spec.taskId;
    _activeCompleter = completer;
    _setListener((method, arguments) {
      final event = VideoTransformEvent.parse(method, arguments);
      if (event == null || event.taskId != spec.taskId) {
        return;
      }
      switch (event.type) {
        case VideoTransformEventType.progress:
          onProgress?.call(event.progress ?? 0);
        case VideoTransformEventType.completed:
          if (!completer.isCompleted) {
            completer.complete(event.outputPath ?? spec.outputPath);
          }
        case VideoTransformEventType.failed:
          if (!completer.isCompleted) {
            completer.completeError(VideoToolException(
              VideoToolErrorMapper.fromNativeCode(event.errorCode),
              detail: event.message,
            ));
          }
        case VideoTransformEventType.cancelled:
          if (!completer.isCompleted) {
            completer.completeError(
              const VideoToolException(VideoToolErrorMapper.cancelled),
            );
          }
        case VideoTransformEventType.unknown:
          break;
      }
    });
    try {
      await _startTransform(spec.toMap());
      return await completer.future;
    } on FileIntentException catch (e) {
      throw VideoToolException(
        VideoToolErrorMapper.fromNativeCode(e.code),
        detail: e.message,
      );
    } finally {
      _cancelFallback?.cancel();
      _cancelFallback = null;
      _setListener(null);
      _activeTaskId = null;
      _activeCompleter = null;
    }
  }

  /// 请求取消当前任务；等待原生 Cancelled 事件，3 秒未到则按取消完成
  Future<void> cancel(String taskId) async {
    if (_activeTaskId != taskId) {
      return;
    }
    try {
      await _cancelTransform(taskId);
    } catch (_) {
      _completeCancelled(taskId);
      return;
    }
    _cancelFallback?.cancel();
    _cancelFallback = Timer(const Duration(seconds: 3), () {
      _completeCancelled(taskId);
    });
  }

  void _completeCancelled(String taskId) {
    final completer = _activeCompleter;
    if (_activeTaskId == taskId && completer != null && !completer.isCompleted) {
      completer.completeError(
        const VideoToolException(VideoToolErrorMapper.cancelled),
      );
    }
  }
}
