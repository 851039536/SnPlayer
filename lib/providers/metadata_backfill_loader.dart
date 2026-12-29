// lib/providers/metadata_backfill_loader.dart — 视频元信息后台补全（缺失/0×0 无效尺寸均视为缺失，按代际与对象身份校验后提交）

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/video_item.dart';
import '../models/video_metadata.dart';
import '../services/video_metadata_service.dart';
import '../services/video_metadata_store.dart';

/// 元信息提取回调（测试可注入 fake）
typedef MetadataExtractTask = Future<VideoMetadata?> Function(
  String encPath,
  String videoId,
);

/// 元信息补全协作对象
///
/// 由 [ThumbnailLoader] 在缩略图队列之后串行调用：只要视频缺少时长/分辨率
/// （包括历史写入的 0×0 无效值），无论本轮有没有缺失缩略图都会执行。
/// 每次提交前同时校验：
/// - 代际仍是当前代（`isCurrent`）
/// - 目标对象仍是当前列表中的同一实例（`isLive`，已删除/被新扫描替换的对象不写回）
class MetadataBackfillLoader {
  final MetadataExtractTask _extract;
  final bool Function(String videoId) _isInFlight;
  final bool Function(String videoId) _beginInFlight;
  final void Function(String videoId) _endInFlight;
  final Future<void> Function() _waitForInFlight;
  final VoidCallback _onChanged;

  MetadataBackfillLoader({
    MetadataExtractTask? extractMetadata,
    required bool Function(String videoId) isInFlight,
    required bool Function(String videoId) beginInFlight,
    required void Function(String videoId) endInFlight,
    required Future<void> Function() waitForInFlight,
    required VoidCallback onChanged,
  })  : _extract = extractMetadata ?? VideoMetadataService.extractFromEncrypted,
        _isInFlight = isInFlight,
        _beginInFlight = beginInFlight,
        _endInFlight = endInFlight,
        _waitForInFlight = waitForInFlight,
        _onChanged = onChanged;

  /// 串行补全 [videos] 中缺少有效元信息的条目，返回本轮尝试处理的条目数
  ///
  /// - [isCurrent] 返回 false（取消/新扫描开始）时立即停止，不提交旧结果
  /// - [isLive] 校验对象身份，避免把旧对象结果写到已被删除/替换的条目
  /// - 与缩略图任务共享在途集合：遇到已在途的 id 会等待其结束再重试，保证
  ///   新待办始终会推进；抽取失败/返回无效元信息的条目本轮只尝试一次，下次
  ///   全量恢复时再重试
  Future<int> backfill(
    List<VideoItem> videos, {
    required bool Function() isCurrent,
    required bool Function(VideoItem video) isLive,
  }) async {
    final pending = videos
        .where((v) => v.needsMetadata && !v.nameLocked)
        .toList(growable: false);
    if (pending.isEmpty) {
      return 0;
    }
    debugPrint(
        '[SnPlayer] MetadataBackfillLoader: 补全 ${pending.length} 个视频的元信息');

    final attempted = <String>{};
    int processed = 0;
    while (isCurrent()) {
      VideoItem? next;
      var blockedByInFlight = false;
      for (final video in pending) {
        if (attempted.contains(video.id)) {
          continue;
        }
        if (video.nameLocked || !video.needsMetadata) {
          continue;
        }
        if (_isInFlight(video.id)) {
          blockedByInFlight = true;
          continue;
        }
        next = video;
        break;
      }
      if (next == null) {
        if (blockedByInFlight) {
          await _waitForInFlight();
          continue;
        }
        break;
      }

      final video = next;
      final id = video.id;
      if (!_beginInFlight(id)) {
        continue;
      }
      bool changed = false;
      try {
        final metadata = await _extract(video.encPath, id);
        attempted.add(id);
        if (metadata != null &&
            metadata.isValid &&
            isCurrent() &&
            isLive(video)) {
          video.applyMetadata(metadata);
          changed = true;
          try {
            await VideoMetadataStore.applyTo(video, metadata);
          } catch (e) {
            // JSON 瞬态读取失败等不得产生未处理异步异常；内存已更新，下次扫描重试
            debugPrint('[SnPlayer] MetadataBackfillLoader: 元信息持久化失败 $id: $e');
          }
        }
      } catch (e) {
        attempted.add(id);
        debugPrint('[SnPlayer] MetadataBackfillLoader.backfill: $e');
      } finally {
        _endInFlight(id);
      }
      if (changed) {
        _onChanged();
      }
      processed++;
      // 让出主线程，避免连续部分解密抢占 UI/IO
      await Future<void>.delayed(Duration.zero);
    }
    return processed;
  }
}
