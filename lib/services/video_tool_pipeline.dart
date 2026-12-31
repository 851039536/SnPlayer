// lib/services/video_tool_pipeline.dart — 视频工具核心管线（解密 → Media3 处理 → 提交加密 → 缩略图 → 清理）

import '../config/crypto.dart';
import '../config/video_tools.dart';
import '../models/video_crop_range.dart';
import '../models/video_encoder_capabilities.dart';
import '../models/video_item.dart';
import '../models/video_merge_clip.dart';
import '../models/video_tool_options.dart';
import '../models/video_transform_event.dart';
import '../models/video_transform_spec.dart';
import '../utils/temp_file_names.dart';
import '../utils/video_compress_planner.dart';
import '../utils/video_tool_errors.dart';
import '../utils/video_tool_naming.dart';
import 'video_tool_job_token.dart';
import 'video_tool_merge_sources.dart';
import 'video_tool_output.dart';
import 'video_tool_pipeline_deps.dart';
import 'video_tool_pipeline_stages.dart';
import 'video_tool_validation.dart';

export 'video_tool_pipeline_deps.dart'
    show
        VideoToolOutcome,
        VideoToolProgressUpdate,
        VideoToolProgressCallback,
        VideoToolPipelineDeps;

/// 视频工具管线
///
/// 提交时序约束：
/// - 临时解密源/转码输出创建即通过 `pinTemp` 持有缓存活动租约（默认 `CacheActivityRegistry`
///   owner=vtool），finally 中先删除再释放；用户清空缓存/LRU/TTL 不会删在途临时件。
/// - 输出身份由 `pickOutput` 预留路径与文件夹写入租约组成；**所有路径**（成功、失败、
///   取消）都在 finally 调用 `releaseOutput`（默认 `VideoToolOutputService.releaseOutput`，
///   幂等），且绝不盲目删除 `output.encPath`（可能已存在或不属于本次提交）。
/// - 单源解密前先认证名称槽读取显示名（默认密钥省略密码、自定义密码源必须带密码），
///   不写 V3AccessCache，也不使用列表里的锁定占位名。
/// - 缩略图只在加密提交成功后且任务未取消时尽力生成；提交前失败/取消不会产生缩略图。
class VideoToolPipeline {
  final VideoToolPipelineDeps _deps;
  late final VideoToolPipelineStages _stages = VideoToolPipelineStages(_deps);
  static int _taskCounter = 0;

  VideoToolPipeline({VideoToolPipelineDeps? deps})
      : _deps = deps ?? VideoToolPipelineDeps();

  /// 裁剪单个视频（快速模式关键帧对齐+流拷贝；精确模式帧级重编码）
  Future<VideoToolOutcome> crop({
    required VideoItem source,
    required VideoCropRange range,
    String? password,
    VideoTrimMode? mode,
    VideoToolJobToken? token,
    required VideoToolProgressCallback onProgress,
  }) {
    return _runSingle(
      source: source,
      operationLabel: '正在裁剪视频',
      buildDisplayName: VideoToolNaming.cropName,
      password: password,
      range: range,
      trimMode: mode ?? defaultVideoTrimMode(),
      token: token,
      onProgress: onProgress,
    );
  }

  /// 压缩单个视频（固定码率/分辨率）
  Future<VideoToolOutcome> compress({
    required VideoItem source,
    required CompressOptions options,
    String? password,
    VideoToolJobToken? token,
    required VideoToolProgressCallback onProgress,
  }) {
    return _runSingle(
      source: source,
      operationLabel: '正在压缩视频',
      buildDisplayName: VideoToolNaming.compressName,
      password: password,
      compressOptions: options,
      token: token,
      onProgress: onProgress,
    );
  }

  /// 合并多个片段（首个片段决定输出文件夹/密码模式/命名）
  Future<VideoToolOutcome> merge({
    required List<MergeClipSelection> selections,
    required Map<String, String> passwordsByVideoId,
    VideoTrimMode? mode,
    VideoToolJobToken? token,
    required VideoToolProgressCallback onProgress,
  }) async {
    final trimMode = mode ?? defaultVideoTrimMode();
    token?.throwIfCancelled();
    if (selections.length < 2) {
      throw const VideoToolException(VideoToolErrorMapper.mergeNotEnough);
    }
    if (selections.length > VideoToolsConfig.mergeMaxClips) {
      throw const VideoToolException(VideoToolErrorMapper.mergeTooMany);
    }
    for (final selection in selections) {
      VideoToolValidation.ensureSupported(selection.video);
    }

    final customByPath = <String, bool>{};
    final passwordByPath = <String, String?>{};
    for (final selection in selections) {
      final encPath = selection.video.encPath;
      if (customByPath.containsKey(encPath)) {
        continue;
      }
      token?.throwIfCancelled();
      final custom = await _deps.requiresPassword(encPath);
      token?.throwIfCancelled();
      customByPath[encPath] = custom;
      if (custom) {
        final pwd = passwordsByVideoId[selection.video.id];
        if (pwd == null || pwd.isEmpty) {
          throw const VideoToolException(VideoToolErrorMapper.passwordRequired);
        }
        passwordByPath[encPath] = pwd;
      } else {
        passwordByPath[encPath] = null;
      }
    }
    final decryptPasswords = [
      for (final selection in selections)
        passwordByPath[selection.video.encPath],
    ];
    final outputPassword = customByPath[selections.first.video.encPath]!
        ? decryptPasswords.first!
        : defaultPassword;

    final first = selections.first.video;
    // 显示名不信任内存缓存/被锁占位名：用密码认证名称槽（默认密钥文件省略密码）
    final baseDisplayName = await _stages.resolveDisplayName(
      first.encPath,
      password: decryptPasswords.first,
      token: token,
    );
    token?.throwIfCancelled();
    final displayName = VideoToolNaming.mergeName(baseDisplayName, _deps.now());

    final pinnedTemps = <PinnedVideoToolTemp>[];
    VideoToolOutput? output;
    try {
      output = await _deps.pickOutput(first);
      final cacheDir = await _deps.cacheDir();
      final thumbDir = await _deps.thumbCacheDir();
      token?.throwIfCancelled();

      final count = selections.length;
      final sources =
          await VideoToolMergeSources(_deps, _stages).decryptAndProbe(
        clips: [for (final selection in selections) selection.video],
        passwords: decryptPasswords,
        pinnedTemps: pinnedTemps,
        cacheDir: cacheDir,
        token: token,
        onProgress: onProgress,
        fastMode: trimMode.isFast,
      );
      final probes = sources.probes;
      token?.throwIfCancelled();

      final transformClips = <VideoTransformClip>[];
      var contentDurationMs = 0;
      for (int i = 0; i < count; i++) {
        final range = selections[i].range;
        if (range == null) {
          contentDurationMs += probes[i].durationMs;
          transformClips.add(VideoTransformClip(path: sources.tempPaths[i]));
        } else {
          final normalized =
              VideoToolValidation.normalizeRange(range, probes[i].durationMs);
          contentDurationMs += normalized.endMs - normalized.startMs;
          transformClips.add(VideoTransformClip(
            path: sources.tempPaths[i],
            startMs: normalized.startMs,
            endMs: normalized.endMs,
          ));
        }
      }

      token?.throwIfCancelled();
      final outputTemp = TempFileNames.videoToolOutput(cacheDir);
      pinnedTemps
          .add(PinnedVideoToolTemp(outputTemp, _deps.pinTemp(outputTemp)));
      const transformStart = VideoToolsConfig.mergeDecryptWeight;
      const transformEnd =
          1.0 - VideoToolsConfig.mergeEncryptWeight;
      final spec = VideoTransformSpec(
        taskId: _newTaskId(),
        clips: transformClips,
        outputPath: outputTemp,
        hasAudio: probes.first.hasAudio,
        fastMode: trimMode.isFast,
      );
      final diagnostics = await _stages.transform(
        spec: spec,
        token: token,
        label: '正在合并视频',
        phaseStart: transformStart,
        phaseEnd: transformEnd,
        onProgress: onProgress,
        overallTimeout:
            VideoToolsConfig.transformOverallTimeout(contentDurationMs),
        stallTimeout: VideoToolsConfig.transformStallTimeout,
      );
      token?.throwIfCancelled();
      await _stages.save(
        plainPath: outputTemp,
        output: output,
        displayName: displayName,
        password: outputPassword,
        token: token,
        progressStart: transformEnd,
        onProgress: onProgress,
      );
      await _stages.saveThumbnailBestEffort(
        plainPath: outputTemp,
        thumbCacheDir: thumbDir,
        output: output,
        token: token,
        onProgress: onProgress,
      );
      return VideoToolOutcome(
        outputPath: output.encPath,
        fileIdHex: output.fileIdHex,
        displayName: displayName,
        transmuxed: diagnostics?.videoTransmuxed,
      );
    } finally {
      await _stages.cleanupTemps(pinnedTemps);
      final picked = output;
      if (picked != null) {
        _stages.releaseOutputSafely(picked);
      }
    }
  }

  Future<VideoToolOutcome> _runSingle({
    required VideoItem source,
    required String operationLabel,
    required String Function(String baseDisplayName) buildDisplayName,
    String? password,
    VideoCropRange? range,
    CompressOptions? compressOptions,
    VideoTrimMode trimMode = VideoTrimMode.precise,
    VideoToolJobToken? token,
    required VideoToolProgressCallback onProgress,
  }) async {
    token?.throwIfCancelled();
    VideoToolValidation.ensureSupported(source);
    final custom = await _deps.requiresPassword(source.encPath);
    token?.throwIfCancelled();
    if (custom && (password == null || password.isEmpty)) {
      throw const VideoToolException(VideoToolErrorMapper.passwordRequired);
    }
    final decryptPassword = custom ? password : null;
    final outputPassword = custom ? password! : defaultPassword;
    VideoEncoderCapabilities? compressionCapabilities;
    if (compressOptions != null) {
      final error = compressOptions.validate();
      if (error != null) {
        throw VideoToolException(
          VideoToolErrorMapper.invalidOptions,
          detail: error,
        );
      }
      // HEVC 能力在解密前校验，避免不支持的设备白解密整个源文件（批量时逐项重复）
      if (compressOptions.codec == CompressCodec.hevc) {
        token?.throwIfCancelled();
        final capabilities = await _deps.compressionCapabilities();
        token?.throwIfCancelled();
        if (!capabilities.hevcHardwareSupported) {
          throw const VideoToolException(
            VideoToolErrorMapper.videoCodecUnsupported,
          );
        }
        compressionCapabilities = capabilities;
      }
    }
    final baseDisplayName = await _stages.resolveDisplayName(
      source.encPath,
      password: decryptPassword,
      token: token,
    );
    token?.throwIfCancelled();
    final displayName = buildDisplayName(baseDisplayName);

    final pinnedTemps = <PinnedVideoToolTemp>[];
    VideoToolOutput? output;
    try {
      final picked = await _deps.pickOutput(source);
      output = picked;
      final cacheDir = await _deps.cacheDir();
      final thumbDir = await _deps.thumbCacheDir();
      token?.throwIfCancelled();

      final ext = source.mediaExtension.trim().toLowerCase();
      final sourceTemp = TempFileNames.videoToolSource(
        cacheDir,
        source.id,
        ext.isEmpty ? 'mp4' : ext,
      );
      pinnedTemps
          .add(PinnedVideoToolTemp(sourceTemp, _deps.pinTemp(sourceTemp)));
      const decryptEnd = VideoToolsConfig.singleDecryptWeight;
      onProgress(const VideoToolProgressUpdate('正在解密', 0));
      token?.throwIfCancelled();
      await _stages.decrypt(
        encPath: source.encPath,
        outPath: sourceTemp,
        password: decryptPassword,
        phaseStart: 0,
        phaseEnd: decryptEnd,
        label: '正在解密',
        onProgress: onProgress,
      );
      token?.throwIfCancelled();

      final probe = VideoToolValidation.requireProbe(
        await _deps.probe(sourceTemp),
      );
      token?.throwIfCancelled();
      if (trimMode.isFast) {
        VideoToolValidation.ensureFastCopySupported(probe);
      }
      int? clipStart;
      int? clipEnd;
      if (range != null) {
        final normalized =
            VideoToolValidation.normalizeRange(range, probe.durationMs);
        clipStart = normalized.startMs;
        clipEnd = normalized.endMs;
      }
      CompressPlan? compressPlan;
      int? sourcePlainBytes;
      if (compressOptions != null) {
        final int sourceBytes;
        try {
          sourceBytes = await _deps.readPlaintextLength(source.encPath);
        } catch (e) {
          if (e is VideoToolException) {
            rethrow;
          }
          throw VideoToolException(
            VideoToolErrorMapper.ioError,
            detail: e.toString(),
          );
        }
        token?.throwIfCancelled();
        final plan = VideoCompressPlanner.plan(
          probe: probe,
          options: compressOptions,
          mediaExtension: source.mediaExtension,
          sourcePlainBytes: sourceBytes,
          capabilities: compressionCapabilities ?? VideoEncoderCapabilities.none,
        );
        if (plan.skipBeforeTransform) {
          throw const VideoToolException(
            VideoToolErrorMapper.compressPreflightNoGain,
          );
        }
        compressPlan = plan;
        sourcePlainBytes = sourceBytes;
      }

      final outputTemp = TempFileNames.videoToolOutput(cacheDir);
      pinnedTemps
          .add(PinnedVideoToolTemp(outputTemp, _deps.pinTemp(outputTemp)));
      const transformStart = VideoToolsConfig.singleDecryptWeight;
      const transformEnd =
          1.0 - VideoToolsConfig.singleEncryptWeight;
      final int contentDurationMs;
      if (compressOptions != null) {
        contentDurationMs = probe.durationMs;
      } else if (clipStart != null && clipEnd != null) {
        contentDurationMs = clipEnd - clipStart;
      } else {
        contentDurationMs = probe.durationMs;
      }
      final spec = VideoTransformSpec(
        taskId: _newTaskId(),
        clips: [
          VideoTransformClip(
            path: sourceTemp,
            startMs: clipStart,
            endMs: clipEnd,
          ),
        ],
        outputPath: outputTemp,
        hasAudio: probe.hasAudio,
        videoBitrateKbps:
            compressPlan == null ? null : compressOptions!.videoBitrateKbps,
        audioBitrateKbps: compressPlan?.audioBitrateKbps,
        targetWidth: compressPlan?.targetWidth,
        targetHeight: compressPlan?.targetHeight,
        fastMode: trimMode.isFast,
        frameRateCap: compressPlan?.frameRateCap,
        videoCodec: compressPlan?.codec ?? CompressCodec.h264,
        copyAudio: compressPlan?.copyAudio ?? false,
      );
      VideoTransformDiagnostics? diagnostics;
      diagnostics = await _stages.transform(
        spec: spec,
        token: token,
        label: operationLabel,
        phaseStart: transformStart,
        phaseEnd: transformEnd,
        onProgress: onProgress,
        overallTimeout:
            VideoToolsConfig.transformOverallTimeout(contentDurationMs),
        stallTimeout: VideoToolsConfig.transformStallTimeout,
      );
      token?.throwIfCancelled();
      if (compressPlan != null) {
        final int outputBytes;
        try {
          outputBytes = await _deps.fileLength(outputTemp);
        } catch (e) {
          throw VideoToolException(
            VideoToolErrorMapper.ioError,
            detail: e.toString(),
          );
        }
        token?.throwIfCancelled();
        if (!VideoCompressPlanner.hasMeaningfulSaving(
          sourcePlainBytes: sourcePlainBytes!,
          outputPlainBytes: outputBytes,
        )) {
          throw const VideoToolException(VideoToolErrorMapper.compressNoGain);
        }
      }
      await _stages.save(
        plainPath: outputTemp,
        output: picked,
        displayName: displayName,
        password: outputPassword,
        token: token,
        progressStart: transformEnd,
        onProgress: onProgress,
      );
      // 加密提交成功即成为最终结果：此后的取消不再回滚成品，只跳过缩略图。
      await _stages.saveThumbnailBestEffort(
        plainPath: outputTemp,
        thumbCacheDir: thumbDir,
        output: picked,
        token: token,
        onProgress: onProgress,
      );
      return VideoToolOutcome(
        outputPath: picked.encPath,
        fileIdHex: picked.fileIdHex,
        displayName: displayName,
        transmuxed: diagnostics?.videoTransmuxed,
      );
    } finally {
      await _stages.cleanupTemps(pinnedTemps);
      final picked = output;
      if (picked != null) {
        _stages.releaseOutputSafely(picked);
      }
    }
  }

  static String _newTaskId() {
    _taskCounter++;
    return 'vt_${DateTime.now().microsecondsSinceEpoch}_$_taskCounter';
  }
}
