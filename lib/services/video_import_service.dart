// lib/services/video_import_service.dart — 批量加密导入事务（临时文件 + 原子 rename + 缩略图生成）

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../utils/file_utils.dart';
import 'crypto_service.dart';
import 'storage_service.dart';
import 'thumbnail_service.dart';

/// 视频导入服务
///
/// 只负责"源文件 → .enc + .tenc"的落盘事务，不做列表状态与 UI 通知；
/// 重扫与缩略图预热由调用方（VideoListProvider）编排。
class VideoImportService {
  VideoImportService._();

  /// 批量加密视频文件，返回成功/失败计数
  static Future<({int success, int failed})> importVideos(
    List<String> paths, {
    String? targetFolder,
    void Function({
      required String fileName,
      required int current,
      required int total,
    })? onFileStart,
    void Function(double progress)? onProgress,
  }) async {
    int success = 0;
    int failed = 0;

    for (int i = 0; i < paths.length; i++) {
      final path = paths[i];
      final baseName = p.basename(path);
      onFileStart?.call(
        fileName: baseName,
        current: i + 1,
        total: paths.length,
      );

      String? tempPath;
      try {
        // 生成加密文件名
        final encryptedName =
            StorageService.generateEncryptedFileName(baseName);

        final folderName = targetFolder ?? '';
        final encPath =
            await StorageService.buildEncPath(folderName, encryptedName);
        final thumbPath = StorageService.buildThumbPath(encPath);
        final tmpPath = FileUtils.buildTempSiblingPath(encPath);
        tempPath = tmpPath;

        // 加密视频文件（先写临时文件，成功后原子替换）
        await CryptoService.encryptFile(
          path,
          tmpPath,
          onProgress: onProgress,
        );
        await File(tmpPath).rename(encPath);
        tempPath = null;

        // 生成加密缩略图
        final thumbResult =
            await ThumbnailService.generateAndEncryptThumbnail(path, thumbPath);
        if (thumbResult == null) {
          debugPrint('[SnPlayer] VideoImportService.importVideos: '
              '缩略图生成失败 $path');
        }
        success++;
      } catch (e) {
        if (tempPath != null) {
          await _deleteTempOutputQuietly(tempPath);
        }
        debugPrint('[SnPlayer] VideoImportService.importVideos: $e');
        failed++;
      }
    }

    return (success: success, failed: failed);
  }

  /// 静默删除失败留下的临时输出
  static Future<void> _deleteTempOutputQuietly(String tempPath) async {
    try {
      await File(tempPath).delete();
    } catch (_) {
      // 临时文件可能尚未创建
    }
  }
}
