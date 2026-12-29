// lib/providers/crypto_operations.dart — 加密操作编排（选文件/批量加密导入/解密导出 + 处理状态上报）

import 'dart:async';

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
  final Future<void> Function() _reloadThumbnails;

  CryptoOperations({
    required void Function(String videoId, String state) setProcessingState,
    required void Function(String videoId) removeProcessingState,
    required Future<void> Function() reloadVideos,
    required Future<void> Function() reloadThumbnails,
  })  : _setProcessingState = setProcessingState,
        _removeProcessingState = removeProcessingState,
        _reloadVideos = reloadVideos,
        _reloadThumbnails = reloadThumbnails;

  /// 选择要加密的视频文件，返回路径列表（空列表 = 用户取消）
  Future<List<String>> pickVideoFiles() => VideoFilePicker.pickVideos();

  /// 批量加密视频文件，返回成功/失败计数
  ///
  /// 进度通过 [controller] 上报给模态进度对话框。
  /// 加密期间视频尚未出现在列表中，不写 processingState（卡片徽章无处渲染）。
  Future<({int success, int failed})> encryptVideos(
    List<String> paths, {
    String? targetFolder,
    String? password,
    CryptoProgressController? controller,
  }) async {
    final result = await VideoImportService.importVideos(
      paths,
      targetFolder: targetFolder,
      password: password ?? defaultPassword,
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
    await _reloadVideos();
    // 立即加载缩略图，让新添加的视频可见时就有封面
    unawaited(_reloadThumbnails());

    return result;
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
