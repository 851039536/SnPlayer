// lib/providers/crypto_operations.dart — 加密操作编排（选文件/批量加密导入/解密导出 + 处理状态上报）

import 'package:flutter/foundation.dart';

import '../config/crypto.dart';
import '../models/video_item.dart';
import '../services/video_export_service.dart';
import '../services/video_file_picker.dart';
import '../services/video_import_service.dart';
import '../utils/percent.dart';
import 'crypto_progress_controller.dart';

/// 加密操作编排
///
/// 承载选文件、批量加密导入与解密导出流程；进度双通道（模态对话框 +
/// processingState 卡片徽章）与列表刷新经由构造时注入的回调交由门面处理。
class CryptoOperations {
  final void Function(String videoId, String state) _setProcessingState;
  final void Function(String videoId) _removeProcessingState;
  final Future<void> Function() _reloadVideos;
  final Future<void> Function()? _reloadThumbnails;

  CryptoOperations({
    required void Function(String videoId, String state) setProcessingState,
    required void Function(String videoId) removeProcessingState,
    required Future<void> Function() reloadVideos,
    Future<void> Function()? reloadThumbnails,
  })  : _setProcessingState = setProcessingState,
        _removeProcessingState = removeProcessingState,
        _reloadVideos = reloadVideos,
        _reloadThumbnails = reloadThumbnails;

  /// 选择要加密的视频文件，返回读取路径与原始 URI（空列表 = 用户取消）
  Future<List<PickedVideo>> pickVideoFiles() =>
      VideoFilePicker.pickVideoSources();

  /// 批量加密视频文件，返回成功/失败/删除计数
  ///
  /// 进度通过 [controller] 上报给模态进度对话框。
  /// 加密期间视频尚未出现在列表中，不写 processingState（卡片徽章无处渲染）。
  /// [deleteSourceOnSuccess] 为 true 时仅在单个文件导入成功后删除其源文件。
  Future<({int success, int failed, int deleted, int deleteFailed})>
      encryptVideos(
    List<PickedVideo> sources, {
    String? targetFolder,
    String? password,
    bool deleteSourceOnSuccess = false,
    CryptoProgressController? controller,
  }) async {
    final result = await VideoImportService.importVideos(
      [for (final source in sources) source.path],
      sourceIdentifiers: {
        for (final source in sources)
          if (source.sourceIdentifier != null)
            source.path: source.sourceIdentifier!,
      },
      targetFolder: targetFolder,
      password: password ?? defaultPassword,
      deleteSourceOnSuccess: deleteSourceOnSuccess,
      onFileStart: ({
        required String fileName,
        required int current,
        required int total,
      }) {
        controller?.nextFile(
          fileName: fileName,
          current: current,
          total: total,
        );
      },
      onProgress: (progress) => controller?.updateProgress(progress),
    );

    // 循环结束后只扫描一次
    await _refreshAfterCommit();

    return result;
  }

  /// 提交后刷新（best-effort）
  ///
  /// 导入结果已经落盘，刷新列表/缩略图失败只记录日志，绝不把已成功的导入翻转成
  /// 失败。列表刷新成功时由 [loadVideos] 统一触发全量缩略图 + 元信息恢复；
  /// `reloadThumbnails` 仅保留给旧调用方，可为空。
  Future<void> _refreshAfterCommit() async {
    try {
      await _reloadVideos();
    } catch (e) {
      debugPrint('[SnPlayer] CryptoOperations: 导入后刷新列表失败（导入结果保持）: $e');
    }
    final reloadThumbnails = _reloadThumbnails;
    if (reloadThumbnails != null) {
      try {
        await reloadThumbnails();
      } catch (e) {
        debugPrint('[SnPlayer] CryptoOperations: 导入后刷新缩略图失败: $e');
      }
    }
  }

  /// 解密视频到导出目录
  ///
  /// 进度双通道：卡片徽章（processingState 文本）+ 模态进度对话框（[controller]）
  Future<bool> decryptAndExport(
    VideoItem video, {
    CryptoProgressController? controller,
  }) async {
    final videoId = video.id;
    _setProcessingState(videoId, '正在解密...');

    try {
      final success = await VideoExportService.exportDecrypted(
        video,
        onProgress: (progress) {
          controller?.updateProgress(progress);
          _setProcessingState(
              videoId, '解密中 ${PercentFormat.labelRounded(progress)}');
        },
      );
      if (!success) {
        _setProcessingState(videoId, '解密失败');
        await Future.delayed(const Duration(seconds: 3));
      }
      return success;
    } finally {
      _removeProcessingState(videoId);
    }
  }
}
