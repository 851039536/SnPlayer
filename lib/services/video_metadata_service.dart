// lib/services/video_metadata_service.dart — 视频元信息提取（原生读取 + 加密文件部分解密）

import 'package:flutter/foundation.dart';

import '../models/video_metadata.dart';
import '../models/video_tool_probe.dart';
import 'crypto_service.dart';
import 'file_intent_gateway.dart';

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
    return VideoMetadata.tryBuild(
      durationMs: raw['durationMs'],
      width: raw['width'],
      height: raw['height'],
    );
  }

  /// 读取明文视频的轨道信息（时长/宽高/旋转/有无音视频轨/码率），失败返回 null
  static Future<VideoToolProbe?> probeFile(String plainPath) async {
    final raw = await FileIntentGateway.getVideoToolProbe(plainPath);
    return VideoToolProbe.fromMap(raw);
  }

  /// 从加密视频提取元信息（部分解密 → 原生读取 → 清理临时文件）
  ///
  /// 提取失败（moov 在文件尾部等）返回 null，不抛异常。
  static Future<VideoMetadata?> extractFromEncrypted(
    String encPath,
    String videoId,
  ) async {
    try {
      return await CryptoService.withPartialDecryptTemp(
        encPath,
        videoId,
        (tempPath) => readFromFile(tempPath),
      );
    } catch (e) {
      debugPrint('[SnPlayer] VideoMetadataService.extractFromEncrypted: '
          '$videoId: $e');
      return null;
    }
  }
}
