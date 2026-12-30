// lib/services/video_tool_pipeline_stages.dart — 视频工具管线阶段执行（认证命名/解密/转码/加密提交/缩略图/临时租约清理）

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/video_transform_event.dart';
import '../models/video_transform_spec.dart';
import '../utils/enc_v3_types.dart';
import '../utils/video_tool_errors.dart';
import '../utils/video_tool_metrics.dart';
import 'cache_activity_registry.dart';
import 'v3_header_reader.dart';
import 'video_tool_job_token.dart';
import 'video_tool_output.dart';
import 'video_tool_pipeline_deps.dart';

/// 已持有缓存活动租约的视频工具临时件
class PinnedVideoToolTemp {
  final String path;
  final CacheLease lease;

  const PinnedVideoToolTemp(this.path, this.lease);
}

/// 视频工具管线阶段执行器
///
/// 把「认证读取名称 / 解密 / 转码 / 加密提交 / 成功后缩略图 / 临时件删除与租约释放」
/// 从编排中拆出，保持取消检查与错误映射一致；所有依赖均可注入便于单测。
class VideoToolPipelineStages {
  final VideoToolPipelineDeps _deps;

  VideoToolPipelineStages(this._deps);

  /// 通过名称槽 GCM 认证读取显示名（不写解锁缓存；默认密钥文件无需密码）
  Future<String> resolveDisplayName(
    String encPath, {
    required String? password,
    required VideoToolJobToken? token,
  }) async {
    token?.throwIfCancelled();
    try {
      final displayName = await _deps.readDisplayName(
        encPath,
        password: password,
      );
      token?.throwIfCancelled();
      return displayName;
    } on V3PasswordRequiredException {
      throw const VideoToolException(VideoToolErrorMapper.passwordRequired);
    } on V3PasswordException {
      throw const VideoToolException(VideoToolErrorMapper.passwordInvalid);
    } on V3FormatException catch (e) {
      throw VideoToolException(VideoToolErrorMapper.ioError, detail: e.message);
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

  Future<void> decrypt({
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

  /// 执行转码；返回原生完成事件附带的导出诊断（无诊断字段时为 null）
  Future<VideoTransformDiagnostics?> transform({
    required VideoTransformSpec spec,
    required VideoToolJobToken? token,
    required String label,
    required double phaseStart,
    required double phaseEnd,
    required VideoToolProgressCallback onProgress,
    Duration? overallTimeout,
    Duration? stallTimeout,
  }) async {
    token?.throwIfCancelled();
    token?.bind(() => _deps.cancelTransform(spec.taskId));
    VideoTransformDiagnostics? diagnostics;
    try {
      await _deps.runTransform(
        spec,
        onProgress: (progress) {
          onProgress(VideoToolProgressUpdate(
            label,
            VideoToolMetrics.phaseProgress(phaseStart, phaseEnd, progress),
          ));
        },
        overallTimeout: overallTimeout,
        stallTimeout: stallTimeout,
        onDiagnostics: (event) {
          final parsed = VideoTransformDiagnostics.fromEvent(event);
          if (parsed != null) {
            diagnostics = parsed;
          }
        },
      );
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
    return diagnostics;
  }

  Future<void> save({
    required String plainPath,
    required VideoToolOutput output,
    required String displayName,
    required String password,
    required VideoToolJobToken? token,
    required double progressStart,
    required VideoToolProgressCallback onProgress,
  }) async {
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

  /// 缩略图只在提交成功后尽力生成：失败/取消不影响已落盘的成功结果，取消后不再生成
  Future<void> saveThumbnailBestEffort({
    required String plainPath,
    required String thumbCacheDir,
    required VideoToolOutput output,
    required VideoToolJobToken? token,
    required VideoToolProgressCallback onProgress,
  }) async {
    if (token?.isCancelled ?? false) {
      return;
    }
    onProgress(const VideoToolProgressUpdate(
      '正在生成缩略图',
      1.0,
      indeterminate: true,
    ));
    try {
      await _deps.thumbnail(plainPath, thumbCacheDir, output.fileIdHex);
    } catch (_) {
      // 缩略图可由后台队列重建，不阻断成功结果
    }
  }

  /// 删除临时件后释放租约（释放即失去在途保护）；清理异常不影响主结果
  Future<void> cleanupTemps(List<PinnedVideoToolTemp> temps) async {
    for (final temp in temps) {
      try {
        await _deps.deleteFile(temp.path);
      } catch (e) {
        debugPrint('[SnPlayer] VideoToolPipeline: 删除临时件失败 ${temp.path}: $e');
      } finally {
        temp.lease.release();
        CacheActivityRegistry.forget(temp.path);
      }
    }
  }

  void releaseOutputSafely(VideoToolOutput output) {
    try {
      _deps.releaseOutput(output);
    } catch (e) {
      debugPrint('[SnPlayer] VideoToolPipeline: 释放输出租约失败: $e');
    }
  }
}
