// lib/services/thumbnail_service.dart — 缩略图编解码/存储服务（提帧/明文 JPEG .tenc 存储/磁盘缓存/过期清理）

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:video_thumbnail/video_thumbnail.dart';

import '../config/media.dart';
import '../utils/thumbnail_policy.dart';
import 'directory_walker.dart';

/// 缩略图服务
///
/// 负责从视频中提取帧、缩放、编码为 JPEG，并把缩略图作为普通 JPEG 保存在
/// 与 .enc 同 basename 的 `.tenc` 中（不再使用旧 v2 视频密钥加密缩略图）。
/// 旧 v2 时代遗留的 .tenc 无法作为 JPEG 读取时会被删除并由后台队列重建。
/// 加密视频的生成编排（部分解密/全量回退）见 [ThumbnailGenerator]。
class ThumbnailService {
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

  /// 从普通视频生成并保存缩略图 JPEG 到 .tenc（不依赖视频加密格式）
  static Future<String?> generateAndSaveThumbnail(
    String videoPath,
    String thumbPath,
  ) async {
    try {
      final jpegBytes = await extractThumbnailWithFallback(videoPath);
      if (jpegBytes == null) {
        return null;
      }
      final thumbFile = File(thumbPath);
      await thumbFile.parent.create(recursive: true);
      await thumbFile.writeAsBytes(jpegBytes, flush: true);
      return thumbPath;
    } catch (e) {
      debugPrint('[SnPlayer] ThumbnailService.generateAndSaveThumbnail: $e');
      return null;
    }
  }

  /// 加载缩略图 JPEG 字节；旧格式/损坏/旧规格 .tenc 会被删除并返回 null（可重建）
  static Future<Uint8List?> loadThumbnail(String thumbPath) async {
    try {
      final thumbFile = File(thumbPath);
      if (!await thumbFile.exists()) {
        return null;
      }

      final bytes = await thumbFile.readAsBytes();
      if (bytes.length < 2 || bytes[0] != 0xFF || bytes[1] != 0xD8) {
        // 旧 v2 .tenc（旧加密格式）不是 JPEG：按"旧缩略图可重建"约定删除
        await _deleteQuietly(thumbFile);
        return null;
      }
      if (isOutdatedThumbnail(bytes)) {
        // 历史 480px 规格缩略图：惰性删除，由后台队列按 320px/0s→1s 重建
        await _deleteQuietly(thumbFile);
        return null;
      }
      return bytes;
    } catch (e) {
      debugPrint('[SnPlayer] ThumbnailService.loadThumbnail: $e');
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

  /// 将缩略图源文件（明文 JPEG）复制到磁盘缓存 `thumb_cache/{videoId}.jpg`
  static Future<String?> materializeThumbnailToCache(
    String videoId,
    String thumbPath,
    String cacheDir,
  ) async {
    try {
      final cacheFile = File('$cacheDir/$videoId.jpg');

      // 缓存命中直接返回
      if (await cacheFile.exists()) {
        return cacheFile.path;
      }

      final bytes = await loadThumbnail(thumbPath);
      if (bytes == null) {
        return null;
      }

      await cacheFile.parent.create(recursive: true);
      await cacheFile.writeAsBytes(bytes, flush: true);
      return cacheFile.path;
    } catch (e) {
      debugPrint('[SnPlayer] ThumbnailService.materializeThumbnailToCache: $e');
      return null;
    }
  }

  /// 缩略图源文件（.tenc JPEG）是否存在
  static Future<bool> hasSavedThumb(String thumbPath) {
    return File(thumbPath).exists();
  }

  /// 删除磁盘缓存缩略图（不存在或删除失败均忽略）
  static Future<void> deleteCachedThumbnail(String cachePath) async {
    try {
      await File(cachePath).delete();
    } catch (_) {
      // 缓存文件可能已被清理，忽略
    }
  }

  /// 保存明文 JPEG 缩略图到 .tenc，并复制到磁盘缓存供 UI 显示
  static Future<String?> saveThumbnailAndCache(
    Uint8List jpegBytes,
    String thumbPath,
    String cacheDir,
    String videoId,
  ) async {
    final thumbFile = File(thumbPath);
    await thumbFile.parent.create(recursive: true);
    await thumbFile.writeAsBytes(jpegBytes, flush: true);
    return materializeThumbnailToCache(videoId, thumbPath, cacheDir);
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
