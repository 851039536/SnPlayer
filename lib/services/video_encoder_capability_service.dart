// lib/services/video_encoder_capability_service.dart — 压缩编码设备能力查询（进程内缓存，失败按不支持处理）

import 'package:flutter/foundation.dart';

import '../models/video_encoder_capabilities.dart';
import 'file_intent_gateway.dart';

/// 压缩编码设备能力服务
class VideoEncoderCapabilityService {
  VideoEncoderCapabilityService._();

  static Future<VideoEncoderCapabilities>? _cached;

  /// 查询并缓存 HEVC 硬件编解码能力；任何失败都只关闭 HEVC 选项，不影响 H.264
  static Future<VideoEncoderCapabilities> load() {
    return _cached ??= _load();
  }

  static Future<VideoEncoderCapabilities> _load() async {
    try {
      final raw = await FileIntentGateway.getVideoCompressionCapabilities();
      return VideoEncoderCapabilities.fromMap(raw);
    } catch (e) {
      debugPrint('[SnPlayer] VideoEncoderCapabilityService.load: $e');
      return VideoEncoderCapabilities.none;
    }
  }

  @visibleForTesting
  static void resetCacheForTest() {
    _cached = null;
  }
}
