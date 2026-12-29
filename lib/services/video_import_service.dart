// lib/services/video_import_service.dart — 批量 v3 加密导入事务（统一输出分配/加密/不覆盖提交 + 名称槽写入）

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../config/crypto.dart';
import 'output_path_coordinator.dart';
import 'path_provider_service.dart';
import 'thumbnail_service.dart';
import 'v3_output_writer.dart';

/// 视频导入服务
///
/// 只负责"源文件 → v3 `.enc` + 应用缓存缩略图"的落盘事务，不做列表状态与 UI
/// 通知；重扫与缩略图预热由调用方（VideoListProvider）编排。
class VideoImportService {
  VideoImportService._();

  /// 批量加密视频文件，返回成功/失败计数
  ///
  /// 加密只写 v3 `.enc`：磁盘名为随机 `sn3_<fileIdHex>.enc`，原始名称
  /// 写入头部 AES-GCM 名称槽。默认使用默认密钥；可通过 [password] 写自定义密码文件。
  /// 输出分配/加密/提交统一委托 [V3OutputWriter]（随机 fileId 冲突重试、
  /// 路径预留、临时件原子 rename、不覆盖已有文件）。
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
    final cacheDir = await PathProviderService.getThumbCacheDir();

    for (int i = 0; i < paths.length; i++) {
      final path = paths[i];
      final baseName = p.basename(path);
      onFileStart?.call(
        fileName: baseName,
        current: i + 1,
        total: paths.length,
      );

      try {
        final written = await V3OutputWriter.createInFolder(
          folderName: targetFolder ?? '',
          plainPath: path,
          displayName: baseName,
          password: password,
          onProgress: onProgress,
        );

        // 缩略图只写应用缓存目录（可清理可再生），不再在媒体目录生成 .tenc
        final thumbCachePath = await ThumbnailService.generateAndSaveThumbnail(
          path,
          cacheDir,
          written.fileIdHex,
        );
        if (thumbCachePath == null) {
          debugPrint('[SnPlayer] VideoImportService.importVideos: '
              '缩略图生成失败 $path');
        }
        success++;
      } on OutputPathConflictException catch (e) {
        // 目标被并发写入占用：按既有行为失败而不是覆盖
        debugPrint('[SnPlayer] VideoImportService.importVideos: '
            '目标已存在，不覆盖已有文件 ${e.path}');
        failed++;
      } catch (e) {
        debugPrint('[SnPlayer] VideoImportService.importVideos: $e');
        failed++;
      }
    }

    return (success: success, failed: failed);
  }
}
