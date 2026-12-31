// lib/services/compress_options_store.dart — 压缩参数持久化（应用内支持目录 JSON，重启后恢复上次选项）

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/video_tool_options.dart';
import '../config/video_tools.dart';
import 'json_map_store.dart';

/// 压缩参数持久化存储
///
/// 只保存压缩参数（分辨率/视频码率/音频码率/编码/帧率上限），位于应用内
/// 支持目录 `compress_options.json`，应用重启后自动恢复；读取失败或数据非法
/// 时返回 null 由调用方使用默认选项。
class CompressOptionsStore {
  CompressOptionsStore({
    JsonMapStore<CompressOptions>? store,
    FutureOr<Directory> Function()? directoryProvider,
  }) : _store = store ?? _defaultStore(directoryProvider);

  static const String _entryKey = 'options';

  final JsonMapStore<CompressOptions> _store;

  static JsonMapStore<CompressOptions> _defaultStore(
    FutureOr<Directory> Function()? directoryProvider,
  ) {
    return JsonMapStore<CompressOptions>(
      fileName: 'compress_options.json',
      directoryProvider: directoryProvider,
      tryParse: (raw) {
        if (raw is! Map) {
          return null;
        }
        return _fromJson(Map<String, dynamic>.from(raw));
      },
      serialize: _toJson,
      logTag: 'CompressOptionsStore',
    );
  }

  static Map<String, dynamic> _toJson(CompressOptions options) {
    return <String, dynamic>{
      'resolution': options.resolution.name,
      'videoBitrateKbps': options.videoBitrateKbps,
      'audioBitrateKbps': options.audioBitrateKbps,
      'codec': options.codec.name,
      'frameRateCap': options.frameRateCap,
    };
  }

  static CompressOptions? _fromJson(Map<String, dynamic> raw) {
    final defaults = CompressOptions.defaults();
    final resolution = raw.containsKey('resolution')
        ? _enumByNameOrNull(CompressResolution.values, raw['resolution'])
        : defaults.resolution;
    if (resolution == null) {
      return null;
    }
    final codec = raw.containsKey('codec')
        ? _enumByNameOrNull(CompressCodec.values, raw['codec'])
        : defaults.codec;
    if (codec == null) {
      return null;
    }
    final options = CompressOptions(
      resolution: resolution,
      videoBitrateKbps:
          (raw['videoBitrateKbps'] as num?)?.toInt() ?? defaults.videoBitrateKbps,
      audioBitrateKbps:
          (raw['audioBitrateKbps'] as num?)?.toInt() ?? defaults.audioBitrateKbps,
      codec: codec,
      frameRateCap: (raw['frameRateCap'] as num?)?.toInt() ??
          VideoToolsConfig.defaultFrameRateCap,
    );
    if (options.validate() != null) {
      return null;
    }
    return options;
  }

  /// 按枚举名解析；字段值非法/类型不符返回 null（整份配置按损坏处理，不静默回退）
  static T? _enumByNameOrNull<T extends Enum>(List<T> values, Object? raw) {
    if (raw is String) {
      for (final value in values) {
        if (value.name == raw) {
          return value;
        }
      }
    }
    return null;
  }

  /// 读取上次保存的压缩参数；不存在/损坏/读取失败返回 null
  Future<CompressOptions?> load() async {
    try {
      final entries = await _store.entries();
      return entries[_entryKey];
    } catch (e) {
      debugPrint('[SnPlayer] CompressOptionsStore.load: $e');
      return null;
    }
  }

  /// 保存压缩参数（失败仅记录日志，不阻断界面操作）
  Future<void> save(CompressOptions options) async {
    try {
      final entries = await _store.entries();
      entries[_entryKey] = options;
      await _store.scheduleWrite();
    } catch (e) {
      debugPrint('[SnPlayer] CompressOptionsStore.save: $e');
    }
  }
}
