// lib/services/video_encoder_capability_service.dart — 压缩编码设备能力查询（仅缓存成功结果，失败不缓存可重试）

import 'package:flutter/foundation.dart';

import '../models/video_encoder_capabilities.dart';
import 'file_intent_gateway.dart';

/// 压缩编码设备能力服务
class VideoEncoderCapabilityService {
  VideoEncoderCapabilityService._();

  static Future<VideoEncoderCapabilities>? _cached;
  static Future<VideoEncoderCapabilities>? _inflight;

  /// 查询 HEVC 硬件编解码能力；成功结果进程内缓存，查询失败本次按不支持返回但不缓存
  /// （下次调用会重新探测，不把瞬时失败永久当成设备不支持）。
  static Future<VideoEncoderCapabilities> load() {
    final cached = _cached;
    if (cached != null) {
      return cached;
    }
    return _inflight ??= _load();
  }

  static Future<VideoEncoderCapabilities> _load() async {
    try {
      final raw = await FileIntentGateway.getVideoCompressionCapabilities();
      if (raw == null) {
        throw StateError('压缩编码能力查询无结果');
      }
      final capabilities = VideoEncoderCapabilities.fromMap(raw);
      _cached = Future.value(capabilities);
      return capabilities;
    } catch (e) {
      debugPrint('[SnPlayer] VideoEncoderCapabilityService.load: $e');
      return VideoEncoderCapabilities.none;
    } finally {
      _inflight = null;
    }
  }

  @visibleForTesting
  static void resetCacheForTest() {
    _cached = null;
    _inflight = null;
  }
}
