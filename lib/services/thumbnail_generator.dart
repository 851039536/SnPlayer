// lib/services/thumbnail_generator.dart — 加密视频缩略图生成编排（部分解密优先 + 全量回退，编解码复用 ThumbnailService）

import 'dart:io';

import 'package:flutter/foundation.dart';

import '../config/media.dart';
import '../models/video_metadata.dart';
import '../utils/temp_file_names.dart';
import 'crypto_service.dart';
import 'path_provider_service.dart';
import 'thumbnail_service.dart';
import 'video_metadata_service.dart';

/// 缩略图生成结果：缓存路径 + 顺带提取的元信息（可能为 null）
typedef ThumbnailOutcome = ({String? cachePath, VideoMetadata? metadata});

/// 加密视频缩略图生成编排
///
/// 从 v3 加密视频生成缩略图并保存为明文 JPEG `.tenc`：
/// 先部分解密（前 30MB）提取帧并顺带读取元信息，失败回退全量解密。
/// 取帧按 0 秒优先、失败回退 1 秒（对齐 fnEncryptedPlayer）；宽度 320px。
/// 帧提取、`.tenc` 存储与缓存物化复用 [ThumbnailService]。
class ThumbnailGenerator {
  ThumbnailGenerator._();

  /// 从 v3 加密视频生成缩略图并保存为明文 JPEG .tenc（全量解密路径）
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

      final jpegBytes =
          await ThumbnailService.extractThumbnailWithFallback(tempPath);
      if (jpegBytes == null) {
        debugPrint(
            '[SnPlayer] ThumbnailGenerator.generateThumbnailFromEncrypted: '
            '提取帧失败 $videoId');
        return (cachePath: null, metadata: metadata);
      }

      final cachePath = await ThumbnailService.saveThumbnailAndCache(
          jpegBytes, thumbPath, cacheDir, videoId);
      return (cachePath: cachePath, metadata: metadata);
    } catch (e) {
      debugPrint(
          '[SnPlayer] ThumbnailGenerator.generateThumbnailFromEncrypted: $e');
      return (cachePath: null, metadata: metadata);
    } finally {
      if (tempPath != null) {
        try {
          await File(tempPath).delete();
        } catch (e) {
          debugPrint(
              '[SnPlayer] ThumbnailGenerator.generateThumbnailFromEncrypted cleanup: $e');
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
    VideoMetadata? metadata;

    // --- 阶段 1：尝试部分解密 ---
    try {
      final partial = await CryptoService.withPartialDecryptTemp(
        encPath,
        videoId,
        (tempPath) async {
          final meta = await VideoMetadataService.readFromFile(tempPath);
          final bytes =
              await ThumbnailService.extractThumbnailWithFallback(tempPath);
          return (metadata: meta, jpegBytes: bytes);
        },
      );
      metadata = partial.metadata;
      if (partial.jpegBytes != null) {
        final cachePath = await ThumbnailService.saveThumbnailAndCache(
            partial.jpegBytes!, thumbPath, cacheDir, videoId);
        return (cachePath: cachePath, metadata: metadata);
      }
      // extract 返回 null → 视频可能 moov atom 在尾部，需要完整解密
    } catch (e) {
      debugPrint('[SnPlayer] ThumbnailGenerator: 部分解密异常 $videoId: $e');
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
      debugPrint('[SnPlayer] ThumbnailGenerator: 完整解密也失败 $videoId: $e');
      return (cachePath: null, metadata: metadata);
    }
  }
}
