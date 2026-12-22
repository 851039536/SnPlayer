// lib/services/video_import_service.dart — 批量 v3 加密导入事务（随机 fileId 短名 + 临时文件 + 名称槽写入）

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../config/crypto.dart';
import '../utils/crypto_utils.dart';
import '../utils/enc_v3_format.dart';
import '../utils/encrypted_file_naming.dart';
import '../utils/file_utils.dart';
import 'crypto_service.dart';
import 'storage_service.dart';
import 'thumbnail_service.dart';

/// 视频导入服务
///
/// 只负责"源文件 → v3 `.enc` + 缩略图源"的落盘事务，不做列表状态与 UI 通知；
/// 重扫与缩略图预热由调用方（VideoListProvider）编排。
class VideoImportService {
  VideoImportService._();

  /// 批量加密视频文件，返回成功/失败计数
  ///
  /// 加密只写 v3 `.enc`：磁盘名为随机 `sn3_<fileIdHex>.enc`，原始名称
  /// 写入头部 AES-GCM 名称槽。默认使用默认密钥；可通过 [password] 写自定义密码文件。
  static Future<({int success, int failed})> importVideos(
    List<String> paths, {
    String? targetFolder,
    String password = defaultPassword,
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
        final folderName = targetFolder ?? '';
        String? encPath;
        Uint8List? fileId;
        // 128 位随机 fileId 对应磁盘短名；极低概率冲突时重发 ID，绝不覆盖
        for (int attempt = 0; attempt < 5; attempt++) {
          fileId = CryptoUtils.generateRandomBytes(fileIdLength);
          final fileName =
              EncryptedFileNaming.v3FileName(EncV3Format.fileIdHex(fileId));
          final candidate =
              await StorageService.buildEncPath(folderName, fileName);
          if (!await File(candidate).exists()) {
            encPath = candidate;
            break;
          }
        }
        if (encPath == null || fileId == null) {
          throw StateError('无法生成不重复的 v3 加密文件名');
        }

        final thumbPath = StorageService.buildThumbPath(encPath);
        final tmpPath = FileUtils.buildTempSiblingPath(encPath);
        tempPath = tmpPath;

        await CryptoService.encryptFile(
          path,
          tmpPath,
          displayName: baseName,
          password: password,
          fileId: fileId,
          onProgress: onProgress,
        );
        if (await File(encPath).exists()) {
          throw FileSystemException('目标已存在，不覆盖已有文件', encPath);
        }
        await File(tmpPath).rename(encPath);
        tempPath = null;

        // 缩略图源独立于 v3 视频格式（明文 JPEG），失败可后台重建
        final thumbResult =
            await ThumbnailService.generateAndSaveThumbnail(path, thumbPath);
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
