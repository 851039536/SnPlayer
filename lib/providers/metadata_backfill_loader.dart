// lib/providers/metadata_backfill_loader.dart — 视频元信息后台补全（缺少时长/分辨率的视频逐条部分解密提取并持久化）

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/video_item.dart';
import '../services/video_metadata_service.dart';
import '../services/video_metadata_store.dart';
import '../utils/cancellable.dart';
import 'sequential_task_queue.dart';

/// 元信息补全协作对象
///
/// 由 [ThumbnailLoader] 在缺失缩略图后台队列之后串行调用，避免与缩略图生成
/// 重复部分解密同一视频；部分解密无法解析（moov 在尾部）时留空，交由播放时补全。
class MetadataBackfillLoader {
  final CancellationToken _token;
  final bool Function(String videoId) _isInFlight;
  final bool Function(String videoId) _beginInFlight;
  final void Function(String videoId) _endInFlight;
  final VoidCallback _onChanged;

  MetadataBackfillLoader({
    required CancellationToken token,
    required bool Function(String videoId) isInFlight,
    required bool Function(String videoId) beginInFlight,
    required void Function(String videoId) endInFlight,
    required VoidCallback onChanged,
  })  : _token = token,
        _isInFlight = isInFlight,
        _beginInFlight = beginInFlight,
        _endInFlight = endInFlight,
        _onChanged = onChanged;

  /// 逐条补全 [videos] 中缺少时长/分辨率的条目
  Future<void> backfill(List<VideoItem> videos) async {
    final pending =
        videos.where((v) => v.durationMs == null && !v.nameLocked).toList();
    if (pending.isEmpty) {
      return;
    }
    debugPrint(
        '[SnPlayer] MetadataBackfillLoader: 补全 ${pending.length} 个视频的元信息');

    await runSequentialQueue<VideoItem>(
      items: pending,
      token: _token,
      shouldSkip: (video) =>
          video.nameLocked ||
          video.durationMs != null ||
          _isInFlight(video.id),
      process: (video) async {
        if (!_beginInFlight(video.id)) {
          return false;
        }
        try {
          final metadata = await VideoMetadataService.extractFromEncrypted(
            video.encPath,
            video.id,
          );
          if (metadata == null) {
            return false;
          }
          await VideoMetadataStore.applyTo(video, metadata);
          return true;
        } finally {
          _endInFlight(video.id);
        }
      },
      onNotify: _onChanged,
      logTag: 'MetadataBackfillLoader.backfill',
    );
  }
}
