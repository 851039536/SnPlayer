// lib/services/video_export_service.dart — v3 解密导出（安全单段名 / 同名序号 / 不覆盖 / 临时文件 + 原子 rename）

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../models/video_item.dart';
import '../utils/export_file_naming.dart';
import '../utils/file_utils.dart';
import 'crypto_service.dart';
import 'path_provider_service.dart';

/// 解密导出服务
class VideoExportService {
  VideoExportService._();

  /// 同名候选最多尝试次数
  static const int _maxNameAttempts = 1000;

  /// 将加密视频解密导出到 UnLockVideo 目录，返回是否成功
  ///
  /// 导出名来自 v3 名称槽的显示名称，经安全清理为单段文件名并自动补媒体扩展名；
  /// 同名目标使用 `name (n).ext`，绝不覆盖已有文件。
  static Future<bool> exportDecrypted(
    VideoItem video, {
    void Function(double progress)? onProgress,
  }) async {
    String? tempPath;
    try {
      if (video.nameLocked) {
        debugPrint('[SnPlayer] VideoExportService: 文件名称尚未解锁，拒绝导出');
        return false;
      }
      final unlockDir = await PathProviderService.getUnlockVideoDir();
      await Directory(unlockDir).create(recursive: true);

      final extension =
          video.mediaExtension.isEmpty ? 'mp4' : video.mediaExtension;
      final preferredName =
          ExportFileNaming.sanitize(video.displayName, extension);
      final exportPath = await _pickAvailablePath(unlockDir, preferredName);
      final tmpPath = FileUtils.buildTempSiblingPath(exportPath);
      tempPath = tmpPath;

      await CryptoService.decryptFile(
        video.encPath,
        tmpPath,
        onProgress: onProgress,
      );
      // 解密期间若目标被占用，重新选一个序号名，绝不覆盖
      final finalPath = await _pickAvailablePath(unlockDir, preferredName);
      await File(tmpPath).rename(finalPath);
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

  /// 选择当前不存在的导出目标路径（按 ` (n)` 递增，绝不覆盖）
  static Future<String> _pickAvailablePath(
      String dir, String preferredName) async {
    for (int attempt = 0; attempt < _maxNameAttempts; attempt++) {
      final name = ExportFileNaming.numbered(preferredName, attempt);
      final path = p.join(dir, name);
      if (!await File(path).exists()) {
        return path;
      }
    }
    throw StateError('同名导出文件过多，无法生成新的文件名');
  }
}
