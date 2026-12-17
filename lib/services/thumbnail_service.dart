// lib/services/thumbnail_service.dart — 缩略图服务（提帧/加密 .tenc 存储/磁盘缓存/过期清理）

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
/// 负责从视频中提取帧、缩放、编码为 JPEG，
/// 并对缩略图进行加密存储（.tenc 格式）
class ThumbnailService {
  /// 从视频文件中提取缩略图
  ///
  /// 返回 JPEG 格式的缩略图字节数据（尺寸与质量见 config/media.dart）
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

  /// 生成并加密缩略图到指定路径
  ///
  /// 返回加密缩略图路径，失败返回 null
  static Future<String?> generateAndEncryptThumbnail(
    String videoPath,
    String thumbPath,
  ) async {
    try {
      final jpegBytes = await extractThumbnail(videoPath);
      if (jpegBytes == null) {
        return null;
      }

      // 加密缩略图数据
      final encrypted = await CryptoService.encryptBytes(jpegBytes);

      // 写入 .tenc 文件
      final thumbFile = File(thumbPath);
      await thumbFile.parent.create(recursive: true);
      await thumbFile.writeAsBytes(encrypted);

      return thumbPath;
    } catch (e) {
      debugPrint('[SnPlayer] ThumbnailService.generateAndEncryptThumbnail: $e');
      return null;
    }
  }

  /// 加载并解密缩略图
  ///
  /// 返回 JPEG 字节数据，失败返回 null
  static Future<Uint8List?> loadThumbnail(String thumbPath) async {
    try {
      final thumbFile = File(thumbPath);
      if (!await thumbFile.exists()) {
        return null;
      }

      final encrypted = await thumbFile.readAsBytes();
      final decrypted = CryptoService.decryptBytes(encrypted);

      return decrypted;
    } catch (e) {
      debugPrint('[SnPlayer] ThumbnailService.loadThumbnail: $e');
      return null;
    }
  }

  /// 解密缩略图到磁盘缓存文件
  ///
  /// 从 .tenc 解密并写入 thumb_cache/{videoId}.jpg，
  /// 返回缓存文件路径。若缓存已存在直接返回。
  static Future<String?> decryptThumbnailToCache(String videoId, String thumbPath, String cacheDir) async {
    try {
      final cacheFile = File('$cacheDir/$videoId.jpg');

      // 缓存命中直接返回
      if (await cacheFile.exists()) {
        return cacheFile.path;
      }

      final decrypted = await loadThumbnail(thumbPath);
      if (decrypted == null) {
        return null;
      }

      await cacheFile.parent.create(recursive: true);
      await cacheFile.writeAsBytes(decrypted);
      return cacheFile.path;
    } catch (e) {
      debugPrint('[SnPlayer] ThumbnailService.decryptThumbnailToCache: $e');
      return null;
    }
  }

  /// 从加密视频生成缩略图并保存为 .tenc
  ///
  /// 用于处理缺少 .tenc 的第三方 .enc 文件。
  /// 流程：解密到临时文件 → 读取元信息 → 提取帧 → 加密为 .tenc → 解密到缓存 → 清理临时文件
  ///
  /// 返回缓存路径与元信息（元信息可能为 null）
  static Future<ThumbnailOutcome> generateThumbnailFromEncrypted(
    String encPath,
    String thumbPath,
    String cacheDir,
    String videoId,
  ) async {
    String? tempPath;
    VideoMetadata? metadata;
    try {
      // 1. 解密视频到独立命名的临时文件
      //
      // 不能复用 play_{name}.mp4 命名：那是播放缓存路径，
      // 后台缩略图生成会截断正在播放的缓存，finally 还会把它删掉
      final playCacheDir = await PathProviderService.getCacheDir();
      await Directory(playCacheDir).create(recursive: true);
      tempPath = TempFileNames.thumbGen(playCacheDir, videoId);
      await CryptoService.decryptFile(encPath, tempPath);

      // 2. 顺带读取元信息（同一个临时文件，零额外解密开销）
      metadata = await VideoMetadataService.readFromFile(tempPath);

      // 3. 从临时文件提取缩略帧
      final jpegBytes = await extractThumbnail(tempPath);
      if (jpegBytes == null) {
        debugPrint('[SnPlayer] ThumbnailService.generateThumbnailFromEncrypted: '
            '提取帧失败 $videoId');
        return (cachePath: null, metadata: metadata);
      }

      // 4. 加密写入 .tenc，再解密到磁盘缓存供 UI 显示
      final cachePath =
          await _saveThumbnailAndCache(jpegBytes, thumbPath, cacheDir, videoId);
      return (cachePath: cachePath, metadata: metadata);
    } catch (e) {
      debugPrint('[SnPlayer] ThumbnailService.generateThumbnailFromEncrypted: $e');
      return (cachePath: null, metadata: metadata);
    } finally {
      // 5. 删除临时解密文件
      if (tempPath != null) {
        try {
          await File(tempPath).delete();
        } catch (e) {
          debugPrint('[SnPlayer] ThumbnailService.generateThumbnailFromEncrypted cleanup: $e');
        }
      }
    }
  }

  /// 从加密视频生成缩略图（部分解密优化版）
  ///
  /// 先尝试部分解密（仅前 [partialDecryptMaxBytes] 30MB）再提取帧。
  /// 若任一步骤失败（部分解密异常、截断文件无法解析等），自动回退到完整解密。
  ///
  /// 返回缓存路径与元信息（元信息可能为 null）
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
        encPath, playCacheDir, videoId,
      );

      // 顺带读取元信息（同一临时文件）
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
      // 异常也继续走回退路径
    } finally {
      // 清理临时文件
      if (tempPath != null) {
        try { await File(tempPath).delete(); } catch (_) {}
      }
    }

    // --- 阶段 2：回退到完整解密（部分解密未产出帧时才会走到这里）---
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

  /// 加密缩略图源文件（.tenc）是否存在
  static Future<bool> hasEncryptedThumb(String thumbPath) {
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

  /// 加密 JPEG 写入 .tenc，再解密到磁盘缓存供 UI 显示
  static Future<String?> _saveThumbnailAndCache(
    Uint8List jpegBytes,
    String thumbPath,
    String cacheDir,
    String videoId,
  ) async {
    final encrypted = await CryptoService.encryptBytes(jpegBytes);
    final thumbFile = File(thumbPath);
    await thumbFile.parent.create(recursive: true);
    await thumbFile.writeAsBytes(encrypted);
    return decryptThumbnailToCache(videoId, thumbPath, cacheDir);
  }

  /// 清理过期的磁盘缓存文件
  ///
  /// 删除 thumb_cache/ 中超过 [maxAge] 天未修改的文件
  static Future<int> cleanupExpiredCache(String cacheDir, {int maxAgeDays = thumbCacheExpireDays}) async {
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
