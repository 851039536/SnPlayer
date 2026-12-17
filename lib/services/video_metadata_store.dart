// lib/services/video_metadata_store.dart — 视频元信息持久化（JSON 存于应用支持目录，按视频 id 索引）

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../config/storage.dart';
import '../models/video_item.dart';
import '../models/video_metadata.dart';

/// 视频元信息存储
///
/// 记录每个视频的时长/分辨率，避免每次启动都重新解密提取。
/// 内存缓存 + 串行化写盘；条目随视频删除或重新扫描时由调用方清理。
class VideoMetadataStore {
  /// 内存缓存；null 表示尚未从磁盘加载
  static Map<String, VideoMetadata>? _cache;

  /// 串行化写盘，避免并发写损坏文件
  static Future<void> _writeQueue = Future<void>.value();

  /// 读取全部记录（只读副本）
  static Future<Map<String, VideoMetadata>> loadAll() async {
    final entries = await _load();
    return Map.unmodifiable(entries);
  }

  /// 将元信息写入视频模型并持久化（模型字段与存储保持一致）
  static Future<void> applyTo(VideoItem video, VideoMetadata metadata) async {
    video.applyMetadata(metadata);
    await save(video.id, metadata);
  }

  /// 保存一条记录（与现有值相同则不写盘）
  static Future<void> save(String videoId, VideoMetadata metadata) async {
    final entries = await _load();
    final existing = entries[videoId];
    if (existing != null &&
        existing.duration == metadata.duration &&
        existing.width == metadata.width &&
        existing.height == metadata.height) {
      return;
    }
    entries[videoId] = metadata;
    await _scheduleWrite();
  }

  /// 移除记录（视频被删除时调用）
  static Future<void> remove(String videoId) async {
    final entries = await _load();
    if (entries.remove(videoId) == null) {
      return;
    }
    await _scheduleWrite();
  }

  static Future<Map<String, VideoMetadata>> _load() async {
    final cached = _cache;
    if (cached != null) {
      return cached;
    }

    final entries = <String, VideoMetadata>{};
    try {
      final file = await _file();
      if (await file.exists()) {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map<String, dynamic>) {
          for (final e in decoded.entries) {
            final metadata = _tryParse(e.value);
            if (metadata != null) {
              entries[e.key] = metadata;
            }
          }
        }
      }
    } catch (e) {
      debugPrint('[SnPlayer] VideoMetadataStore: 读取失败: $e');
    }
    _cache = entries;
    return entries;
  }

  static Future<void> _scheduleWrite() {
    _writeQueue = _writeQueue.then((_) => _write()).catchError((Object e) {
      debugPrint('[SnPlayer] VideoMetadataStore: 写入失败: $e');
    });
    return _writeQueue;
  }

  static Future<void> _write() async {
    final entries = _cache;
    if (entries == null) {
      return;
    }
    final payload = <String, dynamic>{
      for (final e in entries.entries)
        e.key: {
          'd': e.value.duration.inMilliseconds,
          'w': e.value.width,
          'h': e.value.height,
        },
    };
    final file = await _file();
    await file.parent.create(recursive: true);
    await file.writeAsString(jsonEncode(payload), flush: true);
  }

  static VideoMetadata? _tryParse(dynamic raw) {
    if (raw is! Map) {
      return null;
    }
    final durationMs = raw['d'];
    final width = raw['w'];
    final height = raw['h'];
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

  static Future<File> _file() async {
    final dir = await getApplicationSupportDirectory();
    return File(p.join(dir.path, videoMetadataJsonFileName));
  }
}
