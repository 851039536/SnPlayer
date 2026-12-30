// lib/services/video_tool_pipeline_deps.dart — 视频工具管线依赖与结果/进度模型（可注入便于单测）

import 'dart:io';

import '../models/video_encoder_capabilities.dart';
import '../models/video_item.dart';
import '../models/video_tool_probe.dart';
import '../models/video_transform_event.dart';
import '../models/video_transform_spec.dart';
import 'atomic_file_writer.dart';
import 'cache_activity_registry.dart';
import 'crypto_service.dart';
import 'path_provider_service.dart';
import 'thumbnail_service.dart';
import 'v3_credential_verifier.dart';
import 'video_metadata_service.dart';
import 'video_encoder_capability_service.dart';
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

typedef VideoToolProgressCallback = void Function(
    VideoToolProgressUpdate update);

/// 处理成功结果
class VideoToolOutcome {
  final String outputPath;
  final String fileIdHex;
  final String displayName;

  /// 原生转换是否对视频走了流拷贝（transmux）；未知为 null
  final bool? transmuxed;

  const VideoToolOutcome({
    required this.outputPath,
    required this.fileIdHex,
    required this.displayName,
    this.transmuxed,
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
  final Future<String> Function(
    VideoTransformSpec spec, {
    void Function(double)? onProgress,
    Duration? overallTimeout,
    Duration? stallTimeout,
    void Function(VideoTransformEvent event)? onDiagnostics,
  }) runTransform;
  final Future<void> Function(String taskId) cancelTransform;
  final Future<String?> Function(
      String plainPath, String cacheDir, String videoId) thumbnail;
  final Future<String> Function() cacheDir;
  final Future<String> Function() thumbCacheDir;
  final Future<VideoToolOutput> Function(VideoItem source) pickOutput;

  /// 释放输出路径预留与文件夹写入租约（幂等；成功/失败/取消都必须调用）
  final void Function(VideoToolOutput output) releaseOutput;

  /// 读取已认证的显示名称（不写 V3AccessCache；自定义密码源必须带 password）
  final Future<String> Function(String encPath, {String? password})
      readDisplayName;

  /// 为工具临时件加缓存活动租约（清理方跳过在途文件，finally 中释放）
  final CacheLease Function(String path) pinTemp;

  final Future<void> Function(String path) deleteFile;
  final Future<int> Function(String path) fileLength;
  final Future<int> Function(String encPath) readPlaintextLength;
  final Future<VideoEncoderCapabilities> Function() compressionCapabilities;
  final DateTime Function() now;

  static final VideoToolRunner _defaultRunner = VideoToolRunner();

  VideoToolPipelineDeps({
    Future<void> Function(String encPath, String plainOut,
            {String? password, void Function(double)? onProgress})?
        decrypt,
    Future<void> Function(String plainPath, VideoToolOutput output,
            String displayName, String password,
            {void Function(double)? onProgress})?
        encrypt,
    Future<VideoToolProbe?> Function(String plainPath)? probe,
    Future<bool> Function(String encPath)? requiresPassword,
    Future<String> Function(
      VideoTransformSpec spec, {
      void Function(double)? onProgress,
      Duration? overallTimeout,
      Duration? stallTimeout,
      void Function(VideoTransformEvent event)? onDiagnostics,
    })? runTransform,
    Future<void> Function(String taskId)? cancelTransform,
    Future<String?> Function(String plainPath, String cacheDir, String videoId)?
        thumbnail,
    Future<String> Function()? cacheDir,
    Future<String> Function()? thumbCacheDir,
    Future<VideoToolOutput> Function(VideoItem source)? pickOutput,
    void Function(VideoToolOutput output)? releaseOutput,
    Future<String> Function(String encPath, {String? password})?
        readDisplayName,
    CacheLease Function(String path)? pinTemp,
    Future<void> Function(String path)? deleteFile,
    Future<int> Function(String path)? fileLength,
    Future<int> Function(String encPath)? readPlaintextLength,
    Future<VideoEncoderCapabilities> Function()? compressionCapabilities,
    DateTime Function()? now,
  })  : decrypt = decrypt ?? _defaultDecrypt,
        encrypt = encrypt ?? _defaultEncrypt,
        probe = probe ?? VideoMetadataService.probeFile,
        requiresPassword =
            requiresPassword ?? VideoToolPasswordService.requiresPassword,
        runTransform = runTransform ?? _defaultRunner.run,
        cancelTransform = cancelTransform ?? _defaultRunner.cancel,
        thumbnail = thumbnail ?? ThumbnailService.generateAndSaveThumbnail,
        cacheDir = cacheDir ?? PathProviderService.getCacheDir,
        thumbCacheDir = thumbCacheDir ?? PathProviderService.getThumbCacheDir,
        pickOutput = pickOutput ?? VideoToolOutputService.pickOutput,
        releaseOutput = releaseOutput ?? VideoToolOutputService.releaseOutput,
        readDisplayName = readDisplayName ?? _defaultReadDisplayName,
        pinTemp = pinTemp ?? _defaultPinTemp,
        deleteFile = deleteFile ?? AtomicFileWriter.deleteQuietly,
        fileLength = fileLength ?? _defaultFileLength,
        readPlaintextLength =
            readPlaintextLength ?? _defaultReadPlaintextLength,
        compressionCapabilities =
            compressionCapabilities ?? VideoEncoderCapabilityService.load,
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

  static Future<String> _defaultReadDisplayName(
    String encPath, {
    String? password,
  }) async {
    final metadata = await V3CredentialVerifier.readAuthenticatedMetadata(
      encPath,
      password: password,
    );
    return metadata.displayName;
  }

  static CacheLease _defaultPinTemp(String path) =>
      CacheActivityRegistry.pin(path, owner: 'vtool');

  static Future<int> _defaultFileLength(String path) => File(path).length();

  static Future<int> _defaultReadPlaintextLength(String encPath) async {
    final header = await V3CredentialVerifier.readHeader(encPath);
    return header.plaintextSize;
  }
}
