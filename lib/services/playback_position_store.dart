// lib/services/playback_position_store.dart — 播放位置持久化（断点续播，JSON 存于应用支持目录）

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 播放位置存储
///
/// 以 videoId 为键记录上次播放位置与总时长，JSON 持久化在应用支持目录。
/// 位置过于靠近开头（< [resumeMinPosition]）或结尾（剩余 < [resumeEdgeGap]）
/// 视为无需续播，直接移除条目；条目按 60 天过期 + 最多 [maxEntries] 条修剪。
class PlaybackPositionStore {
  static const String _fileName = 'playback_positions.json';

  /// 少于该位置视为尚未真正开始观看，不记录
  static const Duration resumeMinPosition = Duration(seconds: 5);

  /// 距结尾小于该值视为已看完，不记录
  static const Duration resumeEdgeGap = Duration(seconds: 10);

  /// 条目上限与过期时间（防止文件无限增长）
  static const int maxEntries = 200;
  static const Duration _maxAge = Duration(days: 60);

  /// 内存缓存；null 表示尚未从磁盘加载
  static Map<String, _PositionEntry>? _entries;

  /// 串行化写盘，避免并发写损坏文件
  static Future<void> _writeQueue = Future<void>.value();

  /// 位置是否值得续播（纯函数，便于单元测试）
  static bool isResumable(Duration position, Duration duration) {
    if (position < resumeMinPosition) {
      return false;
    }
    if (duration > Duration.zero && duration - position < resumeEdgeGap) {
      return false;
    }
    return true;
  }

  /// 读取续播位置；无需续播时返回 null
  static Future<Duration?> load(String videoId) async {
    final entries = await _load();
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
    final entries = await _load();
    if (isResumable(position, duration)) {
      entries[videoId] = _PositionEntry(
        positionMs: position.inMilliseconds,
        durationMs: duration.inMilliseconds,
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
    } else {
      entries.remove(videoId);
    }
    await _scheduleWrite();
  }

  /// 移除记录（用户选择从头播放，或视频已被删除）
  static Future<void> remove(String videoId) async {
    final entries = await _load();
    if (entries.remove(videoId) == null) {
      return;
    }
    await _scheduleWrite();
  }

  static Future<Map<String, _PositionEntry>> _load() async {
    final cached = _entries;
    if (cached != null) {
      return cached;
    }

    final entries = <String, _PositionEntry>{};
    try {
      final file = await _file();
      if (await file.exists()) {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is Map<String, dynamic>) {
          for (final e in decoded.entries) {
            final entry = _PositionEntry.tryParse(e.value);
            if (entry != null) {
              entries[e.key] = entry;
            }
          }
        }
      }
    } catch (e) {
      debugPrint('[SnPlayer] PlaybackPositionStore: 读取失败: $e');
    }
    _entries = entries;
    return entries;
  }

  static Future<void> _scheduleWrite() {
    _writeQueue = _writeQueue.then((_) => _write()).catchError((Object e) {
      debugPrint('[SnPlayer] PlaybackPositionStore: 写入失败: $e');
    });
    return _writeQueue;
  }

  static Future<void> _write() async {
    final entries = _entries;
    if (entries == null) {
      return;
    }
    _prune(entries);
    final payload = <String, dynamic>{
      for (final e in entries.entries) e.key: e.value.toJson(),
    };
    final file = await _file();
    await file.parent.create(recursive: true);
    await file.writeAsString(jsonEncode(payload), flush: true);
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

  static Future<File> _file() async {
    final dir = await getApplicationSupportDirectory();
    return File(p.join(dir.path, _fileName));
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
