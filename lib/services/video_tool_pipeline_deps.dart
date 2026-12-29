// lib/services/video_tool_pipeline_deps.dart — 视频工具管线依赖与结果/进度模型（可注入便于单测）

import '../models/video_item.dart';
import '../models/video_tool_probe.dart';
import '../models/video_transform_spec.dart';
import 'atomic_file_writer.dart';
import 'crypto_service.dart';
import 'path_provider_service.dart';
import 'thumbnail_service.dart';
import 'video_metadata_service.dart';
import 'video_tool_output.dart';
import 'video_tool_password_service.dart';
import 'video_tool_runner.dart';

/// 进度更新载荷
class VideoToolProgressUpdate {
  final String stageLabel;
  final double progress;
  final bool indeterminate;

  const VideoToolProgressUpdate(
    this.stageLabel,
    this.progress, {
    this.indeterminate = false,
  });
}

typedef VideoToolProgressCallback = void Function(VideoToolProgressUpdate update);

/// 处理成功结果
class VideoToolOutcome {
  final String outputPath;
  final String fileIdHex;
  final String displayName;

  const VideoToolOutcome({
    required this.outputPath,
    required this.fileIdHex,
    required this.displayName,
  });
}

/// 管线依赖（全部可注入便于单测）
class VideoToolPipelineDeps {
  final Future<void> Function(String encPath, String plainOut,
      {String? password, void Function(double)? onProgress}) decrypt;
  final Future<void> Function(
    String plainPath,
    VideoToolOutput output,
    String displayName,
    String password, {
    void Function(double)? onProgress,
  }) encrypt;
  final Future<VideoToolProbe?> Function(String plainPath) probe;
  final Future<bool> Function(String encPath) requiresPassword;
  final Future<String> Function(VideoTransformSpec spec,
      {void Function(double)? onProgress}) runTransform;
  final Future<void> Function(String taskId) cancelTransform;
  final Future<String?> Function(String plainPath, String cacheDir, String videoId)
      thumbnail;
  final Future<String> Function() cacheDir;
  final Future<String> Function() thumbCacheDir;
  final Future<VideoToolOutput> Function(VideoItem source) pickOutput;
  final Future<void> Function(String path) deleteFile;
  final DateTime Function() now;

  static final VideoToolRunner _defaultRunner = VideoToolRunner();

  VideoToolPipelineDeps({
    Future<void> Function(String encPath, String plainOut,
            {String? password, void Function(double)? onProgress})? decrypt,
    Future<void> Function(String plainPath, VideoToolOutput output,
            String displayName, String password,
            {void Function(double)? onProgress})? encrypt,
    Future<VideoToolProbe?> Function(String plainPath)? probe,
    Future<bool> Function(String encPath)? requiresPassword,
    Future<String> Function(VideoTransformSpec spec,
            {void Function(double)? onProgress})? runTransform,
    Future<void> Function(String taskId)? cancelTransform,
    Future<String?> Function(String plainPath, String cacheDir, String videoId)?
        thumbnail,
    Future<String> Function()? cacheDir,
    Future<String> Function()? thumbCacheDir,
    Future<VideoToolOutput> Function(VideoItem source)? pickOutput,
    Future<void> Function(String path)? deleteFile,
    DateTime Function()? now,
  })  : decrypt = decrypt ?? _defaultDecrypt,
        encrypt = encrypt ?? _defaultEncrypt,
        probe = probe ?? VideoMetadataService.probeFile,
        requiresPassword =
            requiresPassword ?? VideoToolPasswordService.requiresPassword,
        runTransform = runTransform ?? _defaultRunner.run,
        cancelTransform = cancelTransform ?? _defaultRunner.cancel,
        thumbnail =
            thumbnail ?? ThumbnailService.generateAndSaveThumbnail,
        cacheDir = cacheDir ?? PathProviderService.getCacheDir,
        thumbCacheDir = thumbCacheDir ?? PathProviderService.getThumbCacheDir,
        pickOutput = pickOutput ?? VideoToolOutputService.pickOutput,
        deleteFile = deleteFile ?? AtomicFileWriter.deleteQuietly,
        now = now ?? DateTime.now;

  static Future<void> _defaultDecrypt(
    String encPath,
    String plainOut, {
    String? password,
    void Function(double)? onProgress,
  }) {
    return CryptoService.decryptFile(
      encPath,
      plainOut,
      password: password,
      onProgress: onProgress,
    );
  }

  static Future<void> _defaultEncrypt(
    String plainPath,
    VideoToolOutput output,
    String displayName,
    String password, {
    void Function(double)? onProgress,
  }) {
    return VideoToolOutputService.saveEncrypted(
      plainPath: plainPath,
      output: output,
      displayName: displayName,
      password: password,
      onProgress: onProgress,
    );
  }
}
