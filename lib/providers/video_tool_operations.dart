// lib/providers/video_tool_operations.dart — 视频工具操作编排（互斥/徽章/进度/列表刷新）

import 'package:flutter/foundation.dart';

import '../models/video_crop_range.dart';
import '../models/video_item.dart';
import '../models/video_merge_clip.dart';
import '../models/video_tool_options.dart';
import '../services/video_tool_job_token.dart';
import '../services/video_tool_pipeline.dart';
import '../utils/percent.dart';
import '../utils/video_tool_errors.dart';
import 'video_tool_progress_controller.dart';

/// 视频工具操作编排
///
/// 与 [CryptoOperations] 同范式：单任务互斥、processingState 徽章、
/// 调用管线并在成功后刷新列表与缩略图。
class VideoToolOperations {
  final void Function(String videoId, String state) _setProcessingState;
  final void Function(String videoId) _removeProcessingState;
  final Future<void> Function() _reloadVideos;
  final Future<void> Function()? _reloadThumbnails;
  final VideoToolPipeline _pipeline;

  bool _busy = false;

  VideoToolOperations({
    required void Function(String videoId, String state) setProcessingState,
    required void Function(String videoId) removeProcessingState,
    required Future<void> Function() reloadVideos,
    Future<void> Function()? reloadThumbnails,
    VideoToolPipeline? pipeline,
  })  : _setProcessingState = setProcessingState,
        _removeProcessingState = removeProcessingState,
        _reloadVideos = reloadVideos,
        _reloadThumbnails = reloadThumbnails,
        _pipeline = pipeline ?? VideoToolPipeline();

  /// 是否有视频处理任务进行中
  bool get isBusy => _busy;

  /// 裁剪视频
  Future<VideoToolOutcome> crop(
    VideoItem video,
    VideoCropRange range, {
    String? password,
    VideoTrimMode? mode,
    required VideoToolProgressController controller,
  }) {
    final ids = [video.id];
    final onProgress = _progressHandler(ids, controller, '裁剪中');
    return _run(
      badge: '正在裁剪...',
      sourceIds: ids,
      controller: controller,
      action: (token) => _pipeline.crop(
        source: video,
        range: range,
        password: password,
        mode: mode,
        token: token,
        onProgress: onProgress,
      ),
    );
  }

  /// 压缩视频
  Future<VideoToolOutcome> compress(
    VideoItem video,
    CompressOptions options, {
    String? password,
    required VideoToolProgressController controller,
  }) {
    final ids = [video.id];
    final onProgress = _progressHandler(ids, controller, '压缩中');
    return _run(
      badge: '正在压缩...',
      sourceIds: ids,
      controller: controller,
      action: (token) => _pipeline.compress(
        source: video,
        options: options,
        password: password,
        token: token,
        onProgress: onProgress,
      ),
    );
  }

  /// 合并视频
  Future<VideoToolOutcome> merge(
    List<MergeClipSelection> selections,
    Map<String, String> passwordsByVideoId, {
    VideoTrimMode? mode,
    required VideoToolProgressController controller,
  }) {
    final ids = <String>[];
    for (final selection in selections) {
      if (!ids.contains(selection.video.id)) {
        ids.add(selection.video.id);
      }
    }
    final onProgress = _progressHandler(ids, controller, '合并中');
    return _run(
      badge: '正在合并...',
      sourceIds: ids,
      controller: controller,
      action: (token) => _pipeline.merge(
        selections: selections,
        passwordsByVideoId: passwordsByVideoId,
        mode: mode,
        token: token,
        onProgress: onProgress,
      ),
    );
  }

  VideoToolProgressCallback _progressHandler(
    List<String> ids,
    VideoToolProgressController controller,
    String badge,
  ) {
    String? lastBadgeText;
    return (update) {
      controller.setStage(
        update.stageLabel,
        indeterminate: update.indeterminate,
      );
      if (!update.indeterminate) {
        controller.updateProgress(update.progress);
        final text = '$badge ${PercentFormat.labelRounded(update.progress)}';
        if (text != lastBadgeText) {
          lastBadgeText = text;
          for (final id in ids) {
            _setProcessingState(id, text);
          }
        }
      }
    };
  }

  Future<VideoToolOutcome> _run({
    required String badge,
    required List<String> sourceIds,
    required VideoToolProgressController controller,
    required Future<VideoToolOutcome> Function(VideoToolJobToken token) action,
  }) async {
    if (_busy) {
      throw const VideoToolException(VideoToolErrorMapper.busy);
    }
    _busy = true;
    final token = VideoToolJobToken();
    controller.bindCancel(token.requestCancel);
    for (final id in sourceIds) {
      _setProcessingState(id, badge);
    }
    try {
      final outcome = await action(token);
      // 提交后刷新为 best-effort：输出已成功落盘，刷新失败不翻转成功结果。
      try {
        await _reloadVideos();
      } catch (e) {
        debugPrint('[SnPlayer] VideoToolOperations: 提交后刷新列表失败（输出保持）: $e');
      }
      final reloadThumbnails = _reloadThumbnails;
      if (reloadThumbnails != null) {
        try {
          await reloadThumbnails();
        } catch (e) {
          debugPrint('[SnPlayer] VideoToolOperations: 提交后刷新缩略图失败: $e');
        }
      }
      return outcome;
    } on VideoToolException {
      rethrow;
    } catch (e) {
      throw VideoToolException(
        VideoToolErrorMapper.unknown,
        detail: e.toString(),
      );
    } finally {
      controller.bindCancel(null);
      for (final id in sourceIds) {
        _removeProcessingState(id);
      }
      _busy = false;
    }
  }
}
