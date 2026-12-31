// lib/services/playback_preference_store.dart — 播放偏好持久化（倍速等，JSON 存于应用支持目录）

import 'package:flutter/foundation.dart';

import '../config/playback.dart';
import '../config/storage.dart';
import 'json_map_store.dart';

/// 播放偏好存储
///
/// 持久化跨会话生效的播放偏好（目前为倍速），JSON 存于应用支持目录。
/// 读取/写入失败仅记录日志并回退默认值，不阻断播放。
class PlaybackPreferenceStore {
  static final JsonMapStore<_PreferenceEntry> _store =
      JsonMapStore<_PreferenceEntry>(
    fileName: playbackPreferencesJsonFileName,
    logTag: 'PlaybackPreferenceStore',
    tryParse: _PreferenceEntry.tryParse,
    serialize: (e) => e.toJson(),
  );

  /// 读取保存的倍速；缺失/损坏/越界时回退 1.0x
  static Future<double> loadSpeed() async {
    try {
      final entries = await _store.entries();
      final speed = entries['speed']?.playbackSpeed;
      if (speed == null || !speed.isFinite) {
        return 1.0;
      }
      return speed.clamp(playbackMinSpeed, playbackMaxSpeed).toDouble();
    } catch (e) {
      debugPrint('[SnPlayer] PlaybackPreferenceStore: 读取倍速失败: $e');
      return 1.0;
    }
  }

  /// 保存倍速（夹取到合法范围）
  static Future<void> saveSpeed(double speed) async {
    if (!speed.isFinite) {
      return;
    }
    final clamped = speed.clamp(playbackMinSpeed, playbackMaxSpeed).toDouble();
    try {
      final entries = await _store.entries();
      entries['speed'] = _PreferenceEntry(playbackSpeed: clamped);
      await _store.scheduleWrite();
    } catch (e) {
      debugPrint('[SnPlayer] PlaybackPreferenceStore: 保存倍速失败: $e');
    }
  }
}

/// 单条播放偏好记录
class _PreferenceEntry {
  final double playbackSpeed;

  const _PreferenceEntry({required this.playbackSpeed});

  Map<String, dynamic> toJson() => {'speed': playbackSpeed};

  static _PreferenceEntry? tryParse(dynamic raw) {
    if (raw is! Map) {
      return null;
    }
    final speed = raw['speed'];
    if (speed is! num || !speed.isFinite) {
      return null;
    }
    return _PreferenceEntry(playbackSpeed: speed.toDouble());
  }
}
