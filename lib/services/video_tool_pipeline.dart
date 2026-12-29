// lib/services/video_tool_pipeline.dart — 视频工具核心管线（解密 → Media3 处理 → 缩略图 → 重新加密 → 清理）

import 'dart:async';

import '../config/crypto.dart';
import '../config/video_tools.dart';
import '../models/video_crop_range.dart';
import '../models/video_item.dart';
import '../models/video_merge_clip.dart';
import '../models/video_tool_options.dart';
import '../models/video_tool_probe.dart';
import '../models/video_transform_spec.dart';
import '../utils/temp_file_names.dart';
import '../utils/video_tool_errors.dart';
import '../utils/video_tool_metrics.dart';
import '../utils/video_tool_naming.dart';
import 'v3_header_reader.dart';
import 'video_tool_job_token.dart';
import 'video_tool_output.dart';
import 'video_tool_pipeline_deps.dart';
import 'video_tool_validation.dart';

export 'video_tool_pipeline_deps.dart'
    show
        VideoToolOutcome,
        VideoToolProgressUpdate,
        VideoToolProgressCallback,
        VideoToolPipelineDeps;

/// 视频工具管线
class VideoToolPipeline {
  final VideoToolPipelineDeps _deps;
  static int _taskCounter = 0;

  VideoToolPipeline({VideoToolPipelineDeps? deps})
      : _deps = deps ?? VideoToolPipelineDeps();

  /// 裁剪单个视频（精确重编码）
  Future<VideoToolOutcome> crop({
    required VideoItem source,
    required VideoCropRange range,
    String? password,
    VideoToolJobToken? token,
    required VideoToolProgressCallback onProgress,
  }) {
    return _runSingle(
      source: source,
      operationLabel: '正在裁剪视频',
      displayName: VideoToolNaming.cropName(source.displayName),
      password: password,
      range: range,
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
      displayName: VideoToolNaming.compressName(source.displayName),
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
    VideoToolJobToken? token,
    required VideoToolProgressCallback onProgress,
  }) async {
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

    final customFlags = <bool>[];
    final decryptPasswords = <String?>[];
    for (final selection in selections) {
      final custom = await _deps.requiresPassword(selection.video.encPath);
      customFlags.add(custom);
      if (custom) {
        final pwd = passwordsByVideoId[selection.video.id];
        if (pwd == null || pwd.isEmpty) {
          throw const VideoToolException(VideoToolErrorMapper.passwordRequired);
        }
        decryptPasswords.add(pwd);
      } else {
        decryptPasswords.add(null);
      }
    }
    final outputPassword =
        customFlags.first ? decryptPasswords.first! : defaultPassword;

    final first = selections.first.video;
    final displayName = VideoToolNaming.mergeName(first.displayName, _deps.now());
    final output = await _deps.pickOutput(first);
    final cacheDir = await _deps.cacheDir();
    final thumbDir = await _deps.thumbCacheDir();
    final sourceTemps = <String>[];
    String? outputTemp;
    bool committed = false;

    try {
      final count = selections.length;
      const decryptWeight = VideoToolsConfig.mergeDecryptWeight;
      for (int i = 0; i < count; i++) {
        token?.throwIfCancelled();
        final clip = selections[i].video;
        final ext = clip.mediaExtension.trim().toLowerCase();
        final temp = TempFileNames.videoToolSource(
          cacheDir,
          clip.id,
          ext.isEmpty ? 'mp4' : ext,
        );
        sourceTemps.add(temp);
        final start = decryptWeight * i / count;
        final end = decryptWeight * (i + 1) / count;
        await _decryptStage(
          encPath: clip.encPath,
          outPath: temp,
          password: decryptPasswords[i],
          phaseStart: start,
          phaseEnd: end,
          label: '正在解密（${i + 1}/$count）',
          onProgress: onProgress,
        );
      }
      token?.throwIfCancelled();

      final probes = <VideoToolProbe>[];
      for (int i = 0; i < count; i++) {
        final probe = VideoToolValidation.requireProbe(
          await _deps.probe(sourceTemps[i]),
          segment: '第 ${i + 1} 段',
        );
        probes.add(probe);
      }
      VideoToolValidation.ensureMergeCompatible(probes);

      final transformClips = <VideoTransformClip>[];
      for (int i = 0; i < count; i++) {
        final range = selections[i].range;
        if (range == null) {
          transformClips.add(VideoTransformClip(path: sourceTemps[i]));
        } else {
          final normalized =
              VideoToolValidation.normalizeRange(range, probes[i].durationMs);
          transformClips.add(VideoTransformClip(
            path: sourceTemps[i],
            startMs: normalized.startMs,
            endMs: normalized.endMs,
          ));
        }
      }

      outputTemp = TempFileNames.videoToolOutput(cacheDir);
      const transformStart = VideoToolsConfig.mergeDecryptWeight;
      const transformEnd =
          transformStart + VideoToolsConfig.mergeTransformWeight;
      final spec = VideoTransformSpec(
        taskId: _newTaskId(),
        clips: transformClips,
        outputPath: outputTemp,
        hasAudio: probes.first.hasAudio,
      );
      await _transformStage(
        spec: spec,
        token: token,
        label: '正在合并视频',
        phaseStart: transformStart,
        phaseEnd: transformEnd,
        onProgress: onProgress,
      );
      await _saveStage(
        plainPath: outputTemp,
        output: output,
        displayName: displayName,
        password: outputPassword,
        thumbCacheDir: thumbDir,
        token: token,
        progressStart: transformEnd,
        onProgress: onProgress,
      );
      token?.throwIfCancelled();
      committed = true;
      return VideoToolOutcome(
        outputPath: output.encPath,
        fileIdHex: output.fileIdHex,
        displayName: displayName,
      );
    } finally {
      for (final temp in sourceTemps) {
        await _deps.deleteFile(temp);
      }
      if (outputTemp != null) {
        await _deps.deleteFile(outputTemp);
      }
      if (!committed) {
        await _deps.deleteFile(output.encPath);
      }
    }
  }

  Future<VideoToolOutcome> _runSingle({
    required VideoItem source,
    required String operationLabel,
    required String displayName,
    String? password,
    VideoCropRange? range,
    CompressOptions? compressOptions,
    VideoToolJobToken? token,
    required VideoToolProgressCallback onProgress,
  }) async {
    token?.throwIfCancelled();
    VideoToolValidation.ensureSupported(source);
    final custom = await _deps.requiresPassword(source.encPath);
    if (custom && (password == null || password.isEmpty)) {
      throw const VideoToolException(VideoToolErrorMapper.passwordRequired);
    }
    final decryptPassword = custom ? password : null;
    final outputPassword = custom ? password! : defaultPassword;
    if (compressOptions != null) {
      final error = compressOptions.validate();
      if (error != null) {
        throw VideoToolException(
          VideoToolErrorMapper.invalidOptions,
          detail: error,
        );
      }
    }

    final output = await _deps.pickOutput(source);
    final cacheDir = await _deps.cacheDir();
    final thumbDir = await _deps.thumbCacheDir();
    String? sourceTemp;
    String? outputTemp;
    bool committed = false;

    try {
      final ext = source.mediaExtension.trim().toLowerCase();
      sourceTemp = TempFileNames.videoToolSource(
        cacheDir,
        source.id,
        ext.isEmpty ? 'mp4' : ext,
      );
      const decryptEnd = VideoToolsConfig.singleDecryptWeight;
      onProgress(const VideoToolProgressUpdate('正在解密', 0));
      await _decryptStage(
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
      int? clipStart;
      int? clipEnd;
      if (range != null) {
        final normalized =
            VideoToolValidation.normalizeRange(range, probe.durationMs);
        clipStart = normalized.startMs;
        clipEnd = normalized.endMs;
      }
      int? targetWidth;
      int? targetHeight;
      int? videoBitrate;
      int? audioBitrate;
      if (compressOptions != null) {
        final size = VideoToolMetrics.computeCompressTargetSize(
          probe.width,
          probe.height,
          compressOptions.resolution,
        );
        targetWidth = size?.width;
        targetHeight = size?.height;
        videoBitrate = compressOptions.videoBitrateKbps;
        audioBitrate =
            probe.hasAudio ? compressOptions.audioBitrateKbps : null;
      }

      outputTemp = TempFileNames.videoToolOutput(cacheDir);
      const transformStart = VideoToolsConfig.singleDecryptWeight;
      const transformEnd =
          transformStart + VideoToolsConfig.singleTransformWeight;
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
        videoBitrateKbps: videoBitrate,
        audioBitrateKbps: audioBitrate,
        targetWidth: targetWidth,
        targetHeight: targetHeight,
      );
      await _transformStage(
        spec: spec,
        token: token,
        label: operationLabel,
        phaseStart: transformStart,
        phaseEnd: transformEnd,
        onProgress: onProgress,
      );
      await _saveStage(
        plainPath: outputTemp,
        output: output,
        displayName: displayName,
        password: outputPassword,
        thumbCacheDir: thumbDir,
        token: token,
        progressStart: transformEnd,
        onProgress: onProgress,
      );
      token?.throwIfCancelled();
      committed = true;
      return VideoToolOutcome(
        outputPath: output.encPath,
        fileIdHex: output.fileIdHex,
        displayName: displayName,
      );
    } finally {
      if (sourceTemp != null) {
        await _deps.deleteFile(sourceTemp);
      }
      if (outputTemp != null) {
        await _deps.deleteFile(outputTemp);
      }
      if (!committed) {
        await _deps.deleteFile(output.encPath);
      }
    }
  }

  Future<void> _decryptStage({
    required String encPath,
    required String outPath,
    required String? password,
    required double phaseStart,
    required double phaseEnd,
    required String label,
    required VideoToolProgressCallback onProgress,
  }) async {
    try {
      await _deps.decrypt(
        encPath,
        outPath,
        password: password,
        onProgress: (progress) {
          onProgress(VideoToolProgressUpdate(
            label,
            VideoToolMetrics.phaseProgress(phaseStart, phaseEnd, progress),
          ));
        },
      );
    } on TimeoutException {
      throw const VideoToolException(VideoToolErrorMapper.decryptTimeout);
    } on V3PasswordException {
      throw const VideoToolException(VideoToolErrorMapper.passwordInvalid);
    } on V3PasswordRequiredException {
      throw const VideoToolException(VideoToolErrorMapper.passwordRequired);
    } catch (e) {
      if (e is VideoToolException) {
        rethrow;
      }
      throw VideoToolException(
        VideoToolErrorMapper.ioError,
        detail: e.toString(),
      );
    }
  }

  Future<void> _transformStage({
    required VideoTransformSpec spec,
    required VideoToolJobToken? token,
    required String label,
    required double phaseStart,
    required double phaseEnd,
    required VideoToolProgressCallback onProgress,
  }) async {
    token?.throwIfCancelled();
    token?.bind(() => _deps.cancelTransform(spec.taskId));
    try {
      await _deps.runTransform(spec, onProgress: (progress) {
        onProgress(VideoToolProgressUpdate(
          label,
          VideoToolMetrics.phaseProgress(phaseStart, phaseEnd, progress),
        ));
      });
    } on VideoToolException {
      rethrow;
    } catch (e) {
      throw VideoToolException(
        VideoToolErrorMapper.unknown,
        detail: e.toString(),
      );
    } finally {
      token?.bind(null);
    }
    token?.throwIfCancelled();
  }

  Future<void> _saveStage({
    required String plainPath,
    required VideoToolOutput output,
    required String displayName,
    required String password,
    required String thumbCacheDir,
    required VideoToolJobToken? token,
    required double progressStart,
    required VideoToolProgressCallback onProgress,
  }) async {
    token?.throwIfCancelled();
    onProgress(VideoToolProgressUpdate(
      '正在生成缩略图',
      progressStart,
      indeterminate: true,
    ));
    try {
      await _deps.thumbnail(plainPath, thumbCacheDir, output.fileIdHex);
    } catch (_) {
      // 缩略图可由后台队列重建，不阻断保存
    }
    token?.throwIfCancelled();
    onProgress(VideoToolProgressUpdate('正在保存加密文件', progressStart));
    try {
      await _deps.encrypt(
        plainPath,
        output,
        displayName,
        password,
        onProgress: (progress) {
          onProgress(VideoToolProgressUpdate(
            '正在保存加密文件',
            VideoToolMetrics.phaseProgress(progressStart, 1.0, progress),
          ));
        },
      );
    } on TimeoutException {
      throw const VideoToolException(VideoToolErrorMapper.encryptTimeout);
    } catch (e) {
      if (e is VideoToolException) {
        rethrow;
      }
      throw VideoToolException(
        VideoToolErrorMapper.ioError,
        detail: e.toString(),
      );
    }
  }

  static String _newTaskId() {
    _taskCounter++;
    return 'vt_${DateTime.now().microsecondsSinceEpoch}_$_taskCounter';
  }
}
