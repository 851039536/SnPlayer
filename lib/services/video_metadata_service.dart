// lib/services/video_metadata_service.dart — 视频元信息提取（原生读取 + 加密文件部分解密）

import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/video_metadata.dart';
import 'crypto_service.dart';
import 'file_intent_gateway.dart';
import 'path_provider_service.dart';

/// 视频元信息服务
///
/// 原生 MediaMetadataRetriever 无法直接读取 .enc，需要先部分解密到临时文件；
/// 与缩略图链路复用同一部分解密能力（前 30MB，moov 在前段的视频足够）。
class VideoMetadataService {
  /// 从明文视频文件读取元信息（解析失败返回 null）
  static Future<VideoMetadata?> readFromFile(String videoPath) async {
    final raw = await FileIntentGateway.getVideoMetadata(videoPath);
    if (raw == null) {
      return null;
    }
    final durationMs = raw['durationMs'];
    final width = raw['width'];
    final height = raw['height'];
    if (durationMs is! int || width is! int || height is! int) {
      return null;
    }
    if (durationMs <= 0) {
      return null;
    }
    return VideoMetadata(
      duration: Duration(milliseconds: durationMs),
      width: width,
      height: height,
    );
  }

  /// 从加密视频提取元信息（部分解密 → 原生读取 → 清理临时文件）
  ///
  /// 提取失败（moov 在文件尾部等）返回 null，不抛异常。
  static Future<VideoMetadata?> extractFromEncrypted(
    String encPath,
    String videoId,
  ) async {
    String? tempPath;
    try {
      final cacheDir = await PathProviderService.getCacheDir();
      tempPath = await CryptoService.decryptToTempPartial(
        encPath,
        cacheDir,
        videoId,
      );
      return await readFromFile(tempPath);
    } catch (e) {
      debugPrint('[SnPlayer] VideoMetadataService.extractFromEncrypted: '
          '$videoId: $e');
      return null;
    } finally {
      if (tempPath != null) {
        try {
          await File(tempPath).delete();
        } catch (_) {
          // 临时文件可能已被并发流程清理，忽略
        }
      }
    }
  }
}
