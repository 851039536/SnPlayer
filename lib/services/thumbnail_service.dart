// lib/services/thumbnail_service.dart — 缩略图服务（提帧/原子缓存写入/规格校验/孤儿与过期清理/临时件清扫）

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:video_thumbnail/video_thumbnail.dart';

import '../config/media.dart';
import '../utils/temp_file_names.dart';
import '../utils/thumbnail_policy.dart';
import 'atomic_file_writer.dart';
import 'directory_walker.dart';
import 'temp_file_sweeper.dart';

/// 缩略图服务
///
/// 对齐 fnEncryptedPlayer：缩略图只作为可再生的临时缓存存放于应用缓存目录
/// `thumb_cache/{videoId}.jpg`，不再在加密视频所在媒体目录生成 `.tenc` 文件。
/// 加密视频的生成编排（部分解密/全量回退）见 [ThumbnailGenerator]。
class ThumbnailService {
  /// 应用缓存目录下的缩略图路径
  static String cachePathFor(String cacheDir, String videoId) {
    return '$cacheDir/$videoId.jpg';
  }

  /// 从视频文件的指定时间点提取缩略图（JPEG 字节，宽度 320px 等比）
  static Future<Uint8List?> extractThumbnail(
    String videoPath, {
    int timeMs = thumbnailPrimaryTimeMs,
  }) async {
    try {
      return await VideoThumbnail.thumbnailData(
        video: videoPath,
        imageFormat: ImageFormat.JPEG,
        maxWidth: thumbnailWidth,
        quality: thumbnailQuality,
        timeMs: timeMs,
      );
    } catch (e) {
      debugPrint('[SnPlayer] ThumbnailService.extractThumbnail: $e');
      return null;
    }
  }

  /// 提取缩略图：按候选时间依次尝试（0 秒失败回退 1 秒）
  static Future<Uint8List?> extractThumbnailWithFallback(String videoPath) async {
    for (final timeMs in thumbnailCandidateTimes()) {
      final bytes = await extractThumbnail(videoPath, timeMs: timeMs);
      if (bytes != null && bytes.isNotEmpty) {
        return bytes;
      }
    }
    return null;
  }

  /// 从普通视频生成缩略图并直接写入应用缓存目录（不落盘到媒体目录）
  static Future<String?> generateAndSaveThumbnail(
    String videoPath,
    String cacheDir,
    String videoId,
  ) async {
    try {
      final jpegBytes = await extractThumbnailWithFallback(videoPath);
      if (jpegBytes == null) {
        return null;
      }
      return saveThumbnailToCache(jpegBytes, cacheDir, videoId);
    } catch (e) {
      debugPrint('[SnPlayer] ThumbnailService.generateAndSaveThumbnail: $e');
      return null;
    }
  }

  /// 保存明文 JPEG 缩略图到应用缓存目录，返回缓存路径
  ///
  /// 原子写：先写 `TempFileNames.thumbnailStaging` 临时件（登记在途标记，启动清扫
  /// 不会误删），完整写入后 rename 到 `{videoId}.jpg`；失败清理临时件并返回 null。
  /// 半成品永远不会出现在正式缓存路径上被 `loadCachedThumbnail` 误判为有效缓存。
  static Future<String?> saveThumbnailToCache(
    Uint8List jpegBytes,
    String cacheDir,
    String videoId,
  ) async {
    if (jpegBytes.isEmpty) {
      return null;
    }
    final cachePath = cachePathFor(cacheDir, videoId);
    try {
      await Directory(cacheDir).create(recursive: true);
      return await AtomicFileWriter.write(
        targetPath: cachePath,
        tempPathOf: (_) => TempFileNames.thumbnailStaging(cacheDir, videoId),
        writeTemp: (tmpPath) =>
            File(tmpPath).writeAsBytes(jpegBytes, flush: true),
      );
    } catch (e) {
      debugPrint('[SnPlayer] ThumbnailService.saveThumbnailToCache: $e');
      return null;
    }
  }

  /// 校验并返回已有缩略图缓存路径
  ///
  /// 文件不存在、非 JPEG（历史损坏缓存）或宽度超过当前规格（历史 480px）时
  /// 删除并返回 null，由后台队列按 320px 重新生成。
  static Future<String?> loadCachedThumbnail(
    String cacheDir,
    String videoId,
  ) async {
    final cacheFile = File(cachePathFor(cacheDir, videoId));
    try {
      if (!await cacheFile.exists()) {
        return null;
      }
      final bytes = await cacheFile.readAsBytes();
      if (bytes.length < 2 || bytes[0] != 0xFF || bytes[1] != 0xD8) {
        await _deleteQuietly(cacheFile);
        return null;
      }
      if (isOutdatedThumbnail(bytes)) {
        await _deleteQuietly(cacheFile);
        return null;
      }
      return cacheFile.path;
    } catch (e) {
      debugPrint('[SnPlayer] ThumbnailService.loadCachedThumbnail: $e');
      return null;
    }
  }

  static Future<void> _deleteQuietly(File file) async {
    try {
      await file.delete();
    } catch (_) {
      // 删除失败不阻断返回 null
    }
  }

  /// 删除磁盘缓存缩略图（不存在或删除失败均忽略）
  static Future<void> deleteCachedThumbnail(String cachePath) async {
    try {
      await File(cachePath).delete();
    } catch (_) {
      // 缓存文件可能已被清理，忽略
    }
  }

  /// 清理不再对应任何存活视频的孤儿缩略图（`{videoId}.jpg`）
  ///
  /// 只检查缓存目录顶层 `.jpg` 正式产物：临时件、其它扩展名与目录不触碰。
  /// [shouldContinue] 返回 false（新扫描已开始）时立即停止，避免旧清理误删新数据。
  static Future<int> cleanupOrphanedCache(
    String cacheDir,
    Set<String> liveVideoIds, {
    bool Function()? shouldContinue,
  }) async {
    int deleted = 0;
    final dir = Directory(cacheDir);
    if (!await dir.exists()) {
      return 0;
    }
    try {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) {
          continue;
        }
        if (shouldContinue != null && !shouldContinue()) {
          break;
        }
        final name = p.basename(entity.path);
        if (!name.endsWith('.jpg')) {
          continue;
        }
        final videoId = name.substring(0, name.length - 4);
        if (videoId.isEmpty || liveVideoIds.contains(videoId)) {
          continue;
        }
        try {
          await entity.delete();
          deleted++;
        } catch (e) {
          debugPrint('[SnPlayer] ThumbnailService.cleanupOrphanedCache: $e');
        }
      }
    } catch (e) {
      debugPrint('[SnPlayer] ThumbnailService.cleanupOrphanedCache: $e');
    }
    return deleted;
  }

  /// 清扫缩略图缓存目录内的临时件（严格命名 + 跳过在途标记）
  static Future<TempSweepReport> sweepTempFiles(String cacheDir) {
    return TempFileSweeper.sweepDirectories([cacheDir]);
  }

  /// 清理过期的磁盘缓存文件
  static Future<int> cleanupExpiredCache(
    String cacheDir, {
    int maxAgeDays = thumbCacheExpireDays,
  }) async {
    int deleted = 0;
    final now = DateTime.now();
    final maxAge = Duration(days: maxAgeDays);

    await forEachTopLevelFile(
      cacheDir,
      (entity) async {
        // 临时件由启动清扫/孤儿回收单独管理，不在过期清理中误删
        if (TempFileNames.isTempName(p.basename(entity.path))) {
          return;
        }
        final stat = await entity.stat();
        if (now.difference(stat.modified) > maxAge) {
          await entity.delete();
          deleted++;
        }
      },
      logTag: 'ThumbnailService.cleanupExpiredCache',
    );

    return deleted;
  }
}
