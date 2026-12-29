// lib/models/video_transform_event.dart — 原生视频转换事件解析模型

/// 原生转换事件类型
enum VideoTransformEventType { progress, completed, failed, cancelled, unknown }

/// 原生转换事件（同一 MethodChannel 事件回调）
class VideoTransformEvent {
  final VideoTransformEventType type;
  final String taskId;
  final double? progress;
  final String? outputPath;
  final String? errorCode;
  final String? message;

  const VideoTransformEvent({
    required this.type,
    required this.taskId,
    this.progress,
    this.outputPath,
    this.errorCode,
    this.message,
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
        );
      case 'videoTransformFailed':
        return VideoTransformEvent(
          type: VideoTransformEventType.failed,
          taskId: taskId,
          errorCode: args['errorCode']?.toString() ?? 'UNKNOWN',
          message: args['message']?.toString(),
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
}
