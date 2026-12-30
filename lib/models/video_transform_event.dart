// lib/models/video_transform_event.dart — 原生视频转换事件解析模型

/// 原生转换事件类型
enum VideoTransformEventType { progress, completed, failed, cancelled, unknown }

/// 原生转换事件（同一 MethodChannel 事件回调）
class VideoTransformEvent {
  /// ExportResult.videoConversionProcess/audioConversionProcess 取值（对应 Media3 1.9）
  static const int conversionProcessNa = 0;
  static const int conversionProcessTranscoded = 1;
  static const int conversionProcessTransmuxed = 2;
  static const int conversionProcessTransmuxedAndTranscoded = 3;

  final VideoTransformEventType type;
  final String taskId;
  final double? progress;
  final String? outputPath;
  final String? errorCode;
  final String? message;
  final String? videoEncoderName;
  final String? audioEncoderName;
  final int? videoConversionProcess;
  final int? audioConversionProcess;
  final int? optimizationResult;

  const VideoTransformEvent({
    required this.type,
    required this.taskId,
    this.progress,
    this.outputPath,
    this.errorCode,
    this.message,
    this.videoEncoderName,
    this.audioEncoderName,
    this.videoConversionProcess,
    this.audioConversionProcess,
    this.optimizationResult,
  });

  /// 解析 `videoTransformXxx` 方法事件；未知/无 taskId 返回 null
  static VideoTransformEvent? parse(String method, dynamic arguments) {
    final args = arguments is Map
        ? arguments.map((key, value) => MapEntry(key.toString(), value))
        : const <String, dynamic>{};
    final taskId = args['taskId']?.toString();
    if (taskId == null || taskId.isEmpty) {
      return null;
    }
    switch (method) {
      case 'videoTransformProgress':
        final raw = args['progress'];
        final value = raw is num ? raw.toDouble() : 0.0;
        return VideoTransformEvent(
          type: VideoTransformEventType.progress,
          taskId: taskId,
          progress: value.clamp(0.0, 1.0),
        );
      case 'videoTransformCompleted':
        return VideoTransformEvent(
          type: VideoTransformEventType.completed,
          taskId: taskId,
          outputPath: args['outputPath']?.toString(),
          videoEncoderName: args['videoEncoderName']?.toString(),
          audioEncoderName: args['audioEncoderName']?.toString(),
          videoConversionProcess: _toInt(args['videoConversionProcess']),
          audioConversionProcess: _toInt(args['audioConversionProcess']),
          optimizationResult: _toInt(args['optimizationResult']),
        );
      case 'videoTransformFailed':
        return VideoTransformEvent(
          type: VideoTransformEventType.failed,
          taskId: taskId,
          errorCode: args['errorCode']?.toString() ?? 'UNKNOWN',
          message: args['message']?.toString(),
          videoEncoderName: args['videoEncoderName']?.toString(),
          audioEncoderName: args['audioEncoderName']?.toString(),
          videoConversionProcess: _toInt(args['videoConversionProcess']),
          audioConversionProcess: _toInt(args['audioConversionProcess']),
          optimizationResult: _toInt(args['optimizationResult']),
        );
      case 'videoTransformCancelled':
        return VideoTransformEvent(
          type: VideoTransformEventType.cancelled,
          taskId: taskId,
        );
      default:
        return null;
    }
  }

  static int? _toInt(dynamic value) => value is num ? value.toInt() : null;
}

/// 原生转换完成后的导出诊断摘要（编码器与转换过程）
class VideoTransformDiagnostics {
  final String? videoEncoderName;
  final String? audioEncoderName;
  final int? videoConversionProcess;
  final int? audioConversionProcess;

  const VideoTransformDiagnostics({
    this.videoEncoderName,
    this.audioEncoderName,
    this.videoConversionProcess,
    this.audioConversionProcess,
  });

  /// 从完成/失败事件解析；不含任何诊断字段时返回 null
  static VideoTransformDiagnostics? fromEvent(VideoTransformEvent event) {
    if (event.videoConversionProcess == null &&
        event.audioConversionProcess == null &&
        event.videoEncoderName == null &&
        event.audioEncoderName == null) {
      return null;
    }
    return VideoTransformDiagnostics(
      videoEncoderName: event.videoEncoderName,
      audioEncoderName: event.audioEncoderName,
      videoConversionProcess: event.videoConversionProcess,
      audioConversionProcess: event.audioConversionProcess,
    );
  }

  /// 视频是否走了流拷贝（transmux，未重编码）；未知返回 null
  bool? get videoTransmuxed {
    final process = videoConversionProcess;
    if (process == null) {
      return null;
    }
    return process == VideoTransformEvent.conversionProcessTransmuxed ||
        process == VideoTransformEvent.conversionProcessTransmuxedAndTranscoded;
  }
}
