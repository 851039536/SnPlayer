// lib/services/video_tool_runner.dart — 原生视频转换任务封装（事件过滤/进度/取消等待/停滞与整体看门狗/诊断回传）

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../config/video_tools.dart';
import '../models/video_transform_event.dart';
import '../models/video_transform_spec.dart';
import '../utils/video_tool_errors.dart';
import 'file_intent_gateway.dart';

/// 原生视频转换任务运行器
///
/// 将 MethodChannel 的分散事件收敛为一次 Future：
/// - 按 taskId 过滤事件；完成返回输出路径，失败/取消抛 [VideoToolException]
/// - 双层看门狗：整体上限（可按内容时长传入覆盖）与进度停滞上限（连续无任何
///   本任务事件视为挂死），触发时按失败收尾并尽力取消原生任务
/// - 取消必须等原生 Cancelled 事件到达才结束（不设「等待超时就当已取消」的兜底；
///   原生取消调用失败按取消失败报错），取消发生在原生 start 返回前时，
///   start 返回后会补发取消，避免丢失取消请求
/// - 完成/失败事件附带的 ExportResult 诊断字段写入日志，便于定位是否流拷贝
/// - 任何收尾都会清理监听/定时器/活动任务标记（finally），保持 `isBusy` 与监听一致
class VideoToolRunner {
  /// 单次转换任务的整体超时上限（调用方可按内容时长覆盖）
  static const Duration defaultOverallTimeout = Duration(minutes: 30);

  /// 进度停滞超时上限（连续无本任务事件即判挂死）
  static const Duration defaultStallTimeout =
      VideoToolsConfig.transformStallTimeout;

  final Future<void> Function(Map<String, dynamic> args) _startTransform;
  final Future<void> Function(String taskId) _cancelTransform;
  final void Function(void Function(String method, dynamic arguments)?)
      _setListener;
  final Duration overallTimeout;
  final Duration stallTimeout;

  String? _activeTaskId;
  Completer<String>? _activeCompleter;
  Timer? _watchdog;
  Timer? _stallWatchdog;
  DateTime _lastEventAt = DateTime.now();
  Duration _activeStallTimeout = Duration.zero;
  bool _started = false;
  bool _cancelRequested = false;

  VideoToolRunner({
    Future<void> Function(Map<String, dynamic> args)? startTransform,
    Future<void> Function(String taskId)? cancelTransform,
    void Function(void Function(String method, dynamic arguments)?)?
        setListener,
    this.overallTimeout = defaultOverallTimeout,
    this.stallTimeout = defaultStallTimeout,
  })  : _startTransform = startTransform ?? FileIntentGateway.startVideoTransform,
        _cancelTransform =
            cancelTransform ?? FileIntentGateway.cancelVideoTransform,
        _setListener = setListener ?? FileIntentGateway.setVideoTransformListener;

  bool get isBusy => _activeTaskId != null;

  /// 执行转换任务，返回原生产出的明文路径
  Future<String> run(
    VideoTransformSpec spec, {
    void Function(double)? onProgress,
    Duration? overallTimeout,
    Duration? stallTimeout,
    void Function(VideoTransformEvent event)? onDiagnostics,
  }) async {
    if (_activeTaskId != null) {
      throw const VideoToolException(VideoToolErrorMapper.busy);
    }
    final effectiveOverall = overallTimeout ?? this.overallTimeout;
    final effectiveStall = stallTimeout ?? this.stallTimeout;
    final completer = Completer<String>();
    _activeTaskId = spec.taskId;
    _activeCompleter = completer;
    _started = false;
    _cancelRequested = false;
    _activeStallTimeout = effectiveStall;
    if (effectiveOverall > Duration.zero) {
      _watchdog = Timer(effectiveOverall, () {
        _failWithTimeout(
          spec.taskId,
          '原生视频处理超时（${effectiveOverall.inSeconds} 秒）',
        );
      });
    }
    _armStallWatchdog(spec.taskId, effectiveStall);
    _setListener((method, arguments) {
      final event = VideoTransformEvent.parse(method, arguments);
      if (event == null || event.taskId != spec.taskId) {
        return;
      }
      _armStallWatchdog(spec.taskId, effectiveStall);
      switch (event.type) {
        case VideoTransformEventType.progress:
          onProgress?.call(event.progress ?? 0);
        case VideoTransformEventType.completed:
          _logDiagnostics(spec.taskId, event);
          onDiagnostics?.call(event);
          if (!completer.isCompleted) {
            completer.complete(event.outputPath ?? spec.outputPath);
          }
        case VideoTransformEventType.failed:
          debugPrint('[SnPlayer] VideoTool ${spec.taskId} failed: '
              'code=${event.errorCode} msg=${event.message}');
          _logDiagnostics(spec.taskId, event);
          onDiagnostics?.call(event);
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
      _started = true;
      // 原生 start 返回前已请求取消/已被看门狗收尾：补发一次取消，避免原生任务残留
      if (_cancelRequested) {
        unawaited(_sendCancel(spec.taskId));
      }
      return await completer.future;
    } on FileIntentException catch (e) {
      throw VideoToolException(
        VideoToolErrorMapper.fromNativeCode(e.code),
        detail: e.message,
      );
    } finally {
      _watchdog?.cancel();
      _watchdog = null;
      _stallWatchdog?.cancel();
      _stallWatchdog = null;
      _activeStallTimeout = Duration.zero;
      _setListener(null);
      _activeTaskId = null;
      _activeCompleter = null;
      _started = false;
      _cancelRequested = false;
    }
  }

  /// 记录事件时间；仅在无待触发定时器时挂一个（触发后按距最后事件的时间决定
  /// 是否顺延或判超时），避免每个进度事件都取消/重建定时器。
  void _armStallWatchdog(String taskId, Duration stall) {
    _lastEventAt = DateTime.now();
    if (stall <= Duration.zero || _stallWatchdog != null) {
      return;
    }
    _stallWatchdog = Timer(stall, () => _onStallTimerFired(taskId));
  }

  void _onStallTimerFired(String taskId) {
    _stallWatchdog = null;
    if (_activeTaskId != taskId || _cancelRequested) {
      return;
    }
    final stall = _activeStallTimeout;
    if (stall <= Duration.zero) {
      return;
    }
    final elapsed = DateTime.now().difference(_lastEventAt);
    if (elapsed < stall) {
      _stallWatchdog = Timer(stall - elapsed, () => _onStallTimerFired(taskId));
      return;
    }
    _failWithTimeout(
      taskId,
      '原生视频处理无进度超时（${stall.inSeconds} 秒）',
    );
  }

  void _failWithTimeout(String taskId, String detail) {
    if (_activeTaskId != taskId || _cancelRequested) {
      return;
    }
    final completer = _activeCompleter;
    if (completer == null || completer.isCompleted) {
      return;
    }
    _cancelRequested = true;
    completer.completeError(
      VideoToolException(VideoToolErrorMapper.unknown, detail: detail),
    );
    if (_started) {
      unawaited(_sendCancel(taskId));
    }
  }

  void _logDiagnostics(String taskId, VideoTransformEvent event) {
    if (event.videoConversionProcess == null &&
        event.audioConversionProcess == null &&
        event.videoEncoderName == null &&
        event.audioEncoderName == null &&
        event.optimizationResult == null) {
      return;
    }
    debugPrint('[SnPlayer] VideoTool $taskId diagnostics: '
        'videoProcess=${event.videoConversionProcess} '
        'audioProcess=${event.audioConversionProcess} '
        'videoEncoder=${event.videoEncoderName} '
        'audioEncoder=${event.audioEncoderName} '
        'optimization=${event.optimizationResult}');
  }

  /// 请求取消当前任务；任务结束以原生 Cancelled 事件为准
  Future<void> cancel(String taskId) async {
    if (_activeTaskId != taskId) {
      return;
    }
    final completer = _activeCompleter;
    if (completer == null || completer.isCompleted) {
      return;
    }
    _cancelRequested = true;
    if (!_started) {
      // 原生 start 尚未返回：run 在 start 返回后会补发取消
      return;
    }
    await _sendCancel(taskId);
  }

  Future<void> _sendCancel(String taskId) async {
    try {
      await _cancelTransform(taskId);
    } catch (e) {
      final completer = _activeCompleter;
      if (_activeTaskId == taskId && completer != null && !completer.isCompleted) {
        completer.completeError(
          VideoToolException(
            VideoToolErrorMapper.cancelFailed,
            detail: e.toString(),
          ),
        );
      }
    }
  }
}
