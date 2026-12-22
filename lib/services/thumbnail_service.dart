// lib/services/thumbnail_service.dart — 缩略图服务（提帧/明文 JPEG .tenc 存储/磁盘缓存/过期清理）

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:video_thumbnail/video_thumbnail.dart';

import '../config/media.dart';
import '../models/video_metadata.dart';
import '../utils/temp_file_names.dart';
import 'crypto_service.dart';
import 'path_provider_service.dart';
import 'video_metadata_service.dart';

/// 缩略图生成结果：缓存路径 + 顺带提取的元信息（可能为 null）
typedef ThumbnailOutcome = ({String? cachePath, VideoMetadata? metadata});

/// 缩略图服务
///
/// 负责从视频中提取帧、缩放、编码为 JPEG，并把缩略图作为普通 JPEG 保存在
/// 与 .enc 同 basename 的 `.tenc` 中（不再使用旧 v2 视频密钥加密缩略图）。
/// 旧 v2 时代遗留的 .tenc 无法作为 JPEG 读取时会被删除并由后台队列重建。
class ThumbnailService {
  /// 从视频文件中提取缩略图（JPEG 字节）
  static Future<Uint8List?> extractThumbnail(String videoPath) async {
    try {
      final thumbnailBytes = await VideoThumbnail.thumbnailData(
        video: videoPath,
        imageFormat: ImageFormat.JPEG,
        maxWidth: thumbnailWidth,
        maxHeight: thumbnailHeight,
        quality: thumbnailQuality,
        timeMs: 1000, // 取视频第 1 秒的帧作为封面
      );

      return thumbnailBytes;
    } catch (e) {
      debugPrint('[SnPlayer] ThumbnailService.extractThumbnail: $e');
      return null;
    }
  }

  /// 从普通视频生成并保存缩略图 JPEG 到 .tenc（不依赖视频加密格式）
  static Future<String?> generateAndSaveThumbnail(
    String videoPath,
    String thumbPath,
  ) async {
    try {
      final jpegBytes = await extractThumbnail(videoPath);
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

  /// 加载缩略图 JPEG 字节；旧格式/损坏 .tenc 会被删除并返回 null（可重建）
  static Future<Uint8List?> loadThumbnail(String thumbPath) async {
    try {
      final thumbFile = File(thumbPath);
      if (!await thumbFile.exists()) {
        return null;
      }

      final bytes = await thumbFile.readAsBytes();
      if (bytes.length < 2 || bytes[0] != 0xFF || bytes[1] != 0xD8) {
        // 旧 v2 .tenc（旧加密格式）不是 JPEG：按"旧缩略图可重建"约定删除
        try {
          await thumbFile.delete();
        } catch (_) {
          // 删除失败不阻断返回 null
        }
        return null;
      }
      return bytes;
    } catch (e) {
      debugPrint('[SnPlayer] ThumbnailService.loadThumbnail: $e');
      return null;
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

  /// 从 v3 加密视频生成缩略图并保存为明文 JPEG .tenc
  ///
  /// 用于处理缺少 .tenc 的加密文件：解密到临时文件 → 读取元信息 → 提取帧 →
  /// 保存缩略图 → 清理临时文件。自定义密码文件须已在本次运行中解锁。
  static Future<ThumbnailOutcome> generateThumbnailFromEncrypted(
    String encPath,
    String thumbPath,
    String cacheDir,
    String videoId,
  ) async {
    String? tempPath;
    VideoMetadata? metadata;
    try {
      final playCacheDir = await PathProviderService.getCacheDir();
      await Directory(playCacheDir).create(recursive: true);
      tempPath = TempFileNames.thumbGen(playCacheDir, videoId);
      await CryptoService.decryptFile(encPath, tempPath);

      metadata = await VideoMetadataService.readFromFile(tempPath);

      final jpegBytes = await extractThumbnail(tempPath);
      if (jpegBytes == null) {
        debugPrint(
            '[SnPlayer] ThumbnailService.generateThumbnailFromEncrypted: '
            '提取帧失败 $videoId');
        return (cachePath: null, metadata: metadata);
      }

      final cachePath =
          await _saveThumbnailAndCache(jpegBytes, thumbPath, cacheDir, videoId);
      return (cachePath: cachePath, metadata: metadata);
    } catch (e) {
      debugPrint(
          '[SnPlayer] ThumbnailService.generateThumbnailFromEncrypted: $e');
      return (cachePath: null, metadata: metadata);
    } finally {
      if (tempPath != null) {
        try {
          await File(tempPath).delete();
        } catch (e) {
          debugPrint(
              '[SnPlayer] ThumbnailService.generateThumbnailFromEncrypted cleanup: $e');
        }
      }
    }
  }

  /// 从 v3 加密视频生成缩略图（部分解密优化版）
  ///
  /// 先尝试部分解密（仅前 [partialDecryptMaxBytes] 30MB）再提取帧；
  /// 失败时自动回退到完整解密。
  static Future<ThumbnailOutcome> generateThumbnailFromEncryptedPartial(
    String encPath,
    String thumbPath,
    String cacheDir,
    String videoId,
  ) async {
    String? tempPath;
    VideoMetadata? metadata;

    // --- 阶段 1：尝试部分解密 ---
    try {
      final playCacheDir = await PathProviderService.getCacheDir();
      tempPath = await CryptoService.decryptToTempPartial(
        encPath,
        playCacheDir,
        videoId,
      );

      metadata = await VideoMetadataService.readFromFile(tempPath);

      final jpegBytes = await extractThumbnail(tempPath);
      if (jpegBytes != null) {
        final cachePath = await _saveThumbnailAndCache(
            jpegBytes, thumbPath, cacheDir, videoId);
        return (cachePath: cachePath, metadata: metadata);
      }
      // extract 返回 null → 视频可能 moov atom 在尾部，需要完整解密
    } catch (e) {
      debugPrint('[SnPlayer] ThumbnailService: 部分解密异常 $videoId: $e');
    } finally {
      if (tempPath != null) {
        try {
          await File(tempPath).delete();
        } catch (_) {}
      }
    }

    // --- 阶段 2：回退到完整解密 ---
    try {
      final outcome = await generateThumbnailFromEncrypted(
          encPath, thumbPath, cacheDir, videoId);
      return (
        cachePath: outcome.cachePath,
        metadata: metadata ?? outcome.metadata,
      );
    } catch (e) {
      debugPrint('[SnPlayer] ThumbnailService: 完整解密也失败 $videoId: $e');
      return (cachePath: null, metadata: metadata);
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
  static Future<String?> _saveThumbnailAndCache(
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
    final dir = Directory(cacheDir);
    if (!await dir.exists()) {
      return 0;
    }

    int deleted = 0;
    final now = DateTime.now();
    final maxAge = Duration(days: maxAgeDays);

    await for (final entity in dir.list()) {
      if (entity is File) {
        try {
          final stat = await entity.stat();
          if (now.difference(stat.modified) > maxAge) {
            await entity.delete();
            deleted++;
          }
        } catch (e) {
          debugPrint('[SnPlayer] ThumbnailService.cleanupExpiredCache: $e');
        }
      }
    }

    return deleted;
  }
}
