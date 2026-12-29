// lib/services/video_metadata_store.dart — 视频元信息持久化（JSON 存于应用支持目录，按视频 id 索引）

import 'dart:async';

import '../config/storage.dart';
import '../models/video_item.dart';
import '../models/video_metadata.dart';
import 'json_map_store.dart';

/// 视频元信息存储
///
/// 记录每个视频的时长/分辨率，避免每次启动都重新解密提取。
/// 内存缓存 + 串行化写盘；条目随视频删除或重新扫描时由调用方清理。
class VideoMetadataStore {
  static final JsonMapStore<VideoMetadata> _store = JsonMapStore<VideoMetadata>(
    fileName: videoMetadataJsonFileName,
    logTag: 'VideoMetadataStore',
    tryParse: _tryParse,
    serialize: (m) => {
      'd': m.duration.inMilliseconds,
      'w': m.width,
      'h': m.height,
    },
  );

  /// 读取全部记录（只读副本）
  static Future<Map<String, VideoMetadata>> loadAll() async {
    final entries = await _store.entries();
    return Map.unmodifiable(entries);
  }

  /// 将元信息写入视频模型并持久化（模型字段与存储保持一致）
  static Future<void> applyTo(VideoItem video, VideoMetadata metadata) async {
    video.applyMetadata(metadata);
    await save(video.id, metadata);
  }

  /// 保存一条记录（与现有值相同则不写盘）
  static Future<void> save(String videoId, VideoMetadata metadata) async {
    final entries = await _store.entries();
    final existing = entries[videoId];
    if (existing != null &&
        existing.duration == metadata.duration &&
        existing.width == metadata.width &&
        existing.height == metadata.height) {
      return;
    }
    entries[videoId] = metadata;
    await _store.scheduleWrite();
  }

  /// 移除记录（视频被删除时调用）
  static Future<void> remove(String videoId) async {
    final entries = await _store.entries();
    if (entries.remove(videoId) == null) {
      return;
    }
    await _store.scheduleWrite();
  }

  static VideoMetadata? _tryParse(dynamic raw) {
    if (raw is! Map) {
      return null;
    }
    return VideoMetadata.tryBuild(
      durationMs: raw['d'],
      width: raw['w'],
      height: raw['h'],
    );
  }
}
