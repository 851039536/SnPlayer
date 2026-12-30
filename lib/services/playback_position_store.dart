// lib/services/playback_position_store.dart — 播放位置持久化（断点续播，JSON 存于应用支持目录）

import 'dart:async';

import '../config/storage.dart';
import 'json_map_store.dart';

/// 播放位置存储
///
/// 以 videoId 为键记录上次播放位置与总时长，JSON 持久化在应用支持目录。
/// 续播阈值对齐 fnEncryptedPlayer：时长 ≥ 20 秒、位置 ≥ 10 秒且距结尾 ≥ 10 秒，
/// 否则视为无需续播并移除条目；条目按 60 天过期 + 最多 [maxEntries] 条修剪。
class PlaybackPositionStore {
  /// 可续播的最短总时长
  static const Duration resumeMinDuration = Duration(seconds: 20);

  /// 距开头/结尾的最小安全间隔
  static const Duration resumeEdgeGap = Duration(seconds: 10);

  /// 条目上限与过期时间（防止文件无限增长）
  static const int maxEntries = 200;
  static const Duration _maxAge = Duration(days: 60);

  static final JsonMapStore<_PositionEntry> _store =
      JsonMapStore<_PositionEntry>(
    fileName: playbackPositionsJsonFileName,
    logTag: 'PlaybackPositionStore',
    tryParse: _PositionEntry.tryParse,
    serialize: (e) => e.toJson(),
    prune: _prune,
  );

  /// 位置是否值得续播（纯函数，便于单元测试）
  static bool isResumable(Duration position, Duration duration) {
    if (duration < resumeMinDuration) {
      return false;
    }
    return position >= resumeEdgeGap && position <= duration - resumeEdgeGap;
  }

  /// 读取续播位置；无需续播时返回 null
  static Future<Duration?> load(String videoId) async {
    final entries = await _store.entries();
    final entry = entries[videoId];
    if (entry == null) {
      return null;
    }
    final position = Duration(milliseconds: entry.positionMs);
    final duration = Duration(milliseconds: entry.durationMs);
    if (!isResumable(position, duration)) {
      entries.remove(videoId);
      return null;
    }
    return position;
  }

  /// 记录播放位置（按 [isResumable] 规则存入或移除）
  static Future<void> save(
    String videoId,
    Duration position,
    Duration duration,
  ) async {
    final entries = await _store.entries();
    if (isResumable(position, duration)) {
      entries[videoId] = _PositionEntry(
        positionMs: position.inMilliseconds,
        durationMs: duration.inMilliseconds,
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
    } else {
      entries.remove(videoId);
    }
    await _store.scheduleWrite();
  }

  /// 移除记录（用户选择从头播放，或视频已被删除）
  static Future<void> remove(String videoId) async {
    final entries = await _store.entries();
    if (entries.remove(videoId) == null) {
      return;
    }
    await _store.scheduleWrite();
  }

  /// 批量移除记录（远端对象删除/移动后清理续播）
  static Future<void> removeAll(Iterable<String> videoIds) async {
    final entries = await _store.entries();
    var changed = false;
    for (final videoId in videoIds) {
      if (entries.remove(videoId) != null) {
        changed = true;
      }
    }
    if (!changed) {
      return;
    }
    await _store.scheduleWrite();
  }

  static void _prune(Map<String, _PositionEntry> entries) {
    final cutoff =
        DateTime.now().subtract(_maxAge).millisecondsSinceEpoch;
    entries.removeWhere((_, e) => e.updatedAtMs < cutoff);
    if (entries.length <= maxEntries) {
      return;
    }
    final sorted = entries.entries.toList()
      ..sort((a, b) => a.value.updatedAtMs.compareTo(b.value.updatedAtMs));
    for (final e in sorted.take(entries.length - maxEntries)) {
      entries.remove(e.key);
    }
  }
}

/// 单条续播记录
class _PositionEntry {
  final int positionMs;
  final int durationMs;
  final int updatedAtMs;

  const _PositionEntry({
    required this.positionMs,
    required this.durationMs,
    required this.updatedAtMs,
  });

  Map<String, dynamic> toJson() => {
        'p': positionMs,
        'd': durationMs,
        't': updatedAtMs,
      };

  static _PositionEntry? tryParse(dynamic raw) {
    if (raw is! Map) {
      return null;
    }
    final posMs = raw['p'];
    final durMs = raw['d'];
    final updated = raw['t'];
    if (posMs is! int || durMs is! int || updated is! int) {
      return null;
    }
    return _PositionEntry(
      positionMs: posMs,
      durationMs: durMs,
      updatedAtMs: updated,
    );
  }
}
