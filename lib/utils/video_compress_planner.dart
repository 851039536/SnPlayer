// lib/utils/video_compress_planner.dart — 压缩策略计算（目标尺寸/限帧/音频直通/收益门槛/HEVC 能力校验）

import '../config/video_tools.dart';
import '../models/video_encoder_capabilities.dart';
import '../models/video_tool_options.dart';
import '../models/video_tool_probe.dart';
import 'video_tool_errors.dart';
import 'video_tool_metrics.dart';

/// 一次压缩的执行计划（纯计算，Dart 与原生共用同一套输入语义）
class CompressPlan {
  final TargetVideoSize? targetSize;
  final int? frameRateCap;
  final CompressCodec codec;
  final bool copyAudio;
  final int? audioBitrateKbps;
  final int predictedOutputBytes;
  final bool skipBeforeTransform;

  const CompressPlan({
    required this.targetSize,
    required this.frameRateCap,
    required this.codec,
    required this.copyAudio,
    required this.audioBitrateKbps,
    required this.predictedOutputBytes,
    required this.skipBeforeTransform,
  });

  int? get targetWidth => targetSize?.width;
  int? get targetHeight => targetSize?.height;
}

/// 压缩策略计算
class VideoCompressPlanner {
  VideoCompressPlanner._();

  /// 生成压缩计划；设备不支持 HEVC 时直接拒绝，不静默降级
  static CompressPlan plan({
    required VideoToolProbe probe,
    required CompressOptions options,
    required String mediaExtension,
    required int sourcePlainBytes,
    required VideoEncoderCapabilities capabilities,
  }) {
    if (options.codec == CompressCodec.hevc &&
        !capabilities.hevcHardwareSupported) {
      throw const VideoToolException(
          VideoToolErrorMapper.videoCodecUnsupported);
    }
    if (options.frameRateCap > 0 && probe.frameRate <= 0) {
      throw const VideoToolException(
        VideoToolErrorMapper.invalidOptions,
        detail: '无法读取源视频帧率，无法应用帧率上限；请改为保持源帧率后重试',
      );
    }
    final extension =
        mediaExtension.trim().toLowerCase().replaceFirst(RegExp(r'^\.'), '');
    final copyAudio = shouldCopyAudio(
      probe: probe,
      options: options,
      mediaExtension: extension,
    );
    final audioBps = !probe.hasAudio
        ? 0
        : copyAudio
            ? probe.audioBitrateBps
            : options.audioBitrateKbps * 1000;
    final totalBps = options.videoBitrateKbps * 1000 + audioBps;
    final predicted = (totalBps * probe.durationMs / 8000).round();
    return CompressPlan(
      targetSize: VideoToolMetrics.computeCompressTargetSize(
        probe.width,
        probe.height,
        options.resolution,
      ),
      frameRateCap:
          effectiveFrameRateCap(probe.frameRate, options.frameRateCap),
      codec: options.codec,
      copyAudio: copyAudio,
      audioBitrateKbps:
          !probe.hasAudio || copyAudio ? null : options.audioBitrateKbps,
      predictedOutputBytes: predicted,
      skipBeforeTransform: wouldSkipBeforeTransform(predicted,
          sourcePlainBytes: sourcePlainBytes),
    );
  }

  /// 仅当源视频帧率明确高于上限时丢帧；源帧率未知由 [plan] 先行报错，不超过上限则保持源帧率
  static int? effectiveFrameRateCap(double sourceFrameRate, int cap) {
    if (cap <= 0 || sourceFrameRate <= cap) {
      return null;
    }
    return cap;
  }

  /// AAC + MP4 家族且目标码率不更低时保留音轨，其余情况仍转 AAC
  static bool shouldCopyAudio({
    required VideoToolProbe probe,
    required CompressOptions options,
    required String mediaExtension,
  }) {
    final extension =
        mediaExtension.trim().toLowerCase().replaceFirst(RegExp(r'^\.'), '');
    if (!probe.hasAudio ||
        !VideoToolsConfig.compressAudioCopyExtensions.contains(extension) ||
        probe.audioCodecMime.toLowerCase() !=
            VideoToolsConfig.aacAudioCodecMime ||
        probe.audioBitrateBps <= 0) {
      return false;
    }
    return options.audioBitrateKbps * 1000 >= probe.audioBitrateBps;
  }

  /// 预测体积超过源文件 110% 时在转码前跳过，避免明显无收益的任务
  static bool wouldSkipBeforeTransform(
    int predictedOutputBytes, {
    required int sourcePlainBytes,
  }) {
    if (predictedOutputBytes <= 0 || sourcePlainBytes <= 0) {
      return false;
    }
    return predictedOutputBytes * 100 >
        sourcePlainBytes * VideoToolsConfig.compressPreflightSkipPercent;
  }

  /// 实际输出至少比源文件小 5% 才视为有效压缩
  static bool hasMeaningfulSaving({
    required int sourcePlainBytes,
    required int outputPlainBytes,
  }) {
    if (sourcePlainBytes <= 0 || outputPlainBytes <= 0) {
      return false;
    }
    return outputPlainBytes * 100 <=
        sourcePlainBytes * (100 - VideoToolsConfig.compressMinSavingPercent);
  }
}
