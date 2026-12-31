// lib/services/video_import_service.dart — 批量 v3 加密导入事务（统一输出分配/加密/不覆盖提交 + 名称槽写入）

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../config/crypto.dart';
import 'file_intent_gateway.dart';
import 'output_path_coordinator.dart';
import 'path_provider_service.dart';
import 'safe_delete_helper.dart';
import 'thumbnail_service.dart';
import 'v3_output_writer.dart';

/// 视频导入服务
///
/// 只负责"源文件 → v3 `.enc` + 应用缓存缩略图"的落盘事务，不做列表状态与 UI
/// 通知；重扫与缩略图预热由调用方（VideoListProvider）编排。
class VideoImportService {
  VideoImportService._();

  /// 批量加密视频文件，返回成功/失败/删除计数
  ///
  /// 加密只写 v3 `.enc`：磁盘名为随机 `sn3_<fileIdHex>.enc`，原始名称
  /// 写入头部 AES-GCM 名称槽。默认使用默认密钥；可通过 [password] 写自定义密码文件。
  /// 输出分配/加密/提交统一委托 [V3OutputWriter]（随机 fileId 冲突重试、
  /// 路径预留、临时件原子 rename、不覆盖已有文件）。
  ///
  /// [deleteSourceOnSuccess] 为 true 时，仅在单个文件**加密提交成功**（且缩略图
  /// 尽力生成完成）后删除其源文件；失败的文件保留源文件。删除走快速删除（不做
  /// 零覆写），并拒绝删除受管目录（加密库/导出/缓存）内的路径。
  ///
  /// [sourceIdentifiers] 为「读取路径 → 原始文件标识（Android content:// URI）」。
  /// Android 上 file_picker 只返回应用缓存副本路径，必须按原始 URI 解析真实
  /// 源文件后再删除。
  static Future<({int success, int failed, int deleted, int deleteFailed})>
      importVideos(
    List<String> paths, {
    String? targetFolder,
    String password = defaultPassword,
    bool deleteSourceOnSuccess = false,
    Map<String, String> sourceIdentifiers = const {},
    void Function({
      required String fileName,
      required int current,
      required int total,
    })? onFileStart,
    void Function(double progress)? onProgress,
  }) async {
    int success = 0;
    int failed = 0;
    int deleted = 0;
    int deleteFailed = 0;
    final cacheDir = await PathProviderService.getThumbCacheDir();
    final protectedDirs = deleteSourceOnSuccess
        ? await _protectedSourceDirs(cacheDir)
        : null;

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
        // 仅本文件已完成加密提交（且不再需要源文件生成缩略图）才删除源文件
        if (deleteSourceOnSuccess) {
          final removed = await _deleteSourceAfterImport(
            path,
            sourceIdentifiers[path],
            protectedDirs,
          );
          if (removed) {
            deleted++;
          } else {
            deleteFailed++;
          }
        }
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

    return (
      success: success,
      failed: failed,
      deleted: deleted,
      deleteFailed: deleteFailed,
    );
  }

  /// 受管目录清单（加密库/导出/缓存）；无法解析时返回 null（调用方据此跳过删除）
  static Future<List<String>?> _protectedSourceDirs(String cacheDir) async {
    try {
      return [
        await PathProviderService.getVaultDir(),
        await PathProviderService.getExportDir(),
        await PathProviderService.getAppCacheRoot(),
        cacheDir,
      ];
    } catch (e) {
      debugPrint('[SnPlayer] VideoImportService: 无法解析受管目录，跳过源文件删除: $e');
      return null;
    }
  }

  /// 导入成功后删除源文件：受管目录内或无法确认路径时拒绝删除
  static Future<bool> _deleteSourceAfterImport(
    String readPath,
    String? sourceIdentifier,
    List<String>? protectedDirs,
  ) async {
    if (protectedDirs == null) {
      debugPrint('[SnPlayer] VideoImportService: 无法确认受管目录，跳过删除 $readPath');
      return false;
    }
    var targetPath = readPath;
    if (sourceIdentifier != null &&
        sourceIdentifier.startsWith('content://')) {
      final resolved =
          await FileIntentGateway.resolvePickedDocumentPath(sourceIdentifier);
      if (resolved == null) {
        debugPrint('[SnPlayer] VideoImportService: 无法从原始标识解析源文件路径 '
            '$sourceIdentifier');
        return false;
      }
      targetPath = resolved;
      if (_isInsideAny(targetPath, protectedDirs)) {
        debugPrint(
            '[SnPlayer] VideoImportService: 源文件位于受管目录，跳过删除 $targetPath');
        return false;
      }
      final removed = await FileIntentGateway.deletePickedSource(
        uri: sourceIdentifier,
        path: targetPath,
      );
      if (!removed) {
        debugPrint('[SnPlayer] VideoImportService: 原生删除源文件失败 $targetPath');
        return false;
      }
      if (targetPath != readPath) {
        // 顺手清理 picker 缓存副本（真实源文件已删除）
        await SafeDeleteHelper.fastDelete(readPath);
      }
      return true;
    }
    if (_isInsideAny(targetPath, protectedDirs)) {
      debugPrint('[SnPlayer] VideoImportService: 源文件位于受管目录，跳过删除 $targetPath');
      return false;
    }
    final removed = await SafeDeleteHelper.fastDelete(targetPath);
    if (!removed) {
      debugPrint('[SnPlayer] VideoImportService: 删除源文件失败 $targetPath');
      return false;
    }
    return true;
  }

  static bool _isInsideAny(String filePath, List<String> dirs) {
    final normalized = p.normalize(p.absolute(filePath));
    for (final dir in dirs) {
      final root = p.normalize(p.absolute(dir));
      if (p.equals(normalized, root) || p.isWithin(root, normalized)) {
        return true;
      }
    }
    return false;
  }
}
