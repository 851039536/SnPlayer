// lib/services/video_export_service.dart — 解密导出事务（输出到 UnLockVideo，临时文件 + 原子 rename）

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../models/video_item.dart';
import '../utils/file_utils.dart';
import 'crypto_service.dart';
import 'path_provider_service.dart';

/// 解密导出服务
class VideoExportService {
  VideoExportService._();

  /// 将加密视频解密导出到 UnLockVideo 目录，返回是否成功
  static Future<bool> exportDecrypted(
    VideoItem video, {
    void Function(double progress)? onProgress,
  }) async {
    String? tempPath;
    try {
      final unlockDir = await PathProviderService.getUnlockVideoDir();
      await Directory(unlockDir).create(recursive: true);

      final exportPath = p.join(unlockDir, '${video.displayName}.mp4');
      final tmpPath = FileUtils.buildTempSiblingPath(exportPath);
      tempPath = tmpPath;

      await CryptoService.decryptFile(
        video.encPath,
        tmpPath,
        onProgress: onProgress,
      );
      await File(tmpPath).rename(exportPath);
      tempPath = null;

      return true;
    } catch (e) {
      if (tempPath != null) {
        try {
          await File(tempPath).delete();
        } catch (_) {
          // 临时文件可能尚未创建
        }
      }
      debugPrint('[SnPlayer] VideoExportService.exportDecrypted: $e');
      return false;
    }
  }
}
