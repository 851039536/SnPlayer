// lib/services/cache_activity_registry.dart — 缓存/临时文件活动租约注册表（显式 pin/lease 取代 mtime 在途启发式，供 TTL/LRU/用户清空/工具临时件共用）

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

/// 缓存活动租约
///
/// [pin] 返回的租约代表一份「正在使用」声明：持有期间 TTL / LRU / 用户清空
/// 都不会删除对应文件；[release] 幂等，释放后文件恢复可清理状态（最近使用过
/// 但无租约的缓存可被用户清空）。
class CacheLease {
  CacheLease._(this.path, this._key, this.owner, this._onRelease);

  /// 申请租约时的原始路径
  final String path;
  final String _key;

  /// 申请方标识（日志/调试用，如 `playback`、`vtool`）
  final String owner;

  final void Function(String key) _onRelease;

  bool _released = false;

  /// 是否已释放
  bool get isReleased => _released;

  /// 释放租约（可重复调用，仅首次生效）
  void release() {
    if (_released) {
      return;
    }
    _released = true;
    _onRelease(_key);
  }

  @override
  String toString() =>
      'CacheLease(path=$path, owner=$owner, released=$_released)';
}

/// 缓存/临时文件活动注册表（进程内）
///
/// 两大职责：
/// 1. **在途保护**：显式 [pin] 租约（替代旧版按 mtime 2 分钟内视为在途的启发式）。
///    播放中的磁盘缓存、正在写入的缓存目标、视频工具解密/转码临时件都通过
///    同一 API 加租约；清理方跳过仍有租约的路径。
/// 2. **最近使用时间**：pin / [touch] / release 记录 lastUsed，供 [PlaybackCacheManager]
///    做 TTL 过期的 LRU 排序；进程重启后注册表为空，回退到文件 mtime。
class CacheActivityRegistry {
  CacheActivityRegistry._();

  static final Map<String, _CacheActivityEntry> _entries =
      <String, _CacheActivityEntry>{};

  /// 可注入时钟（测试用）；生产为 [DateTime.now]
  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  static String _key(String path) {
    final normalized = p.normalize(p.absolute(path));
    return Platform.isWindows ? normalized.toLowerCase() : normalized;
  }

  /// 为 [path] 加一份活动租约并刷新最近使用时间
  ///
  /// 同一路径可重入多次（计数），每次 [CacheLease.release] 只减一，计数归零后
  /// 才可被清理。调用方必须在 finally 中释放租约。
  static CacheLease pin(String path, {String owner = ''}) {
    final key = _key(path);
    final entry = _entries.putIfAbsent(
      key,
      () => _CacheActivityEntry(path),
    );
    entry.pinCount++;
    entry.lastUsed = clock();
    return CacheLease._(path, key, owner, _releaseByKey);
  }

  static void _releaseByKey(String key) {
    final entry = _entries[key];
    if (entry == null) {
      return;
    }
    if (entry.pinCount > 0) {
      entry.pinCount--;
    }
    entry.lastUsed = clock();
  }

  /// 记录一次「最近使用」（不增加租约计数）
  static void touch(String path) {
    final key = _key(path);
    final entry = _entries.putIfAbsent(
      key,
      () => _CacheActivityEntry(path),
    );
    entry.lastUsed = clock();
  }

  /// 该路径当前是否被至少一份租约保护
  static bool isPinned(String path) {
    final entry = _entries[_key(path)];
    return entry != null && entry.pinCount > 0;
  }

  /// 该路径当前持有的租约数量
  static int pinCount(String path) => _entries[_key(path)]?.pinCount ?? 0;

  /// 该路径最近一次活动时间（本进程内）；未记录返回 null
  static DateTime? lastUsedAt(String path) => _entries[_key(path)]?.lastUsed;

  /// 移除路径的活动记录（文件被删除或明确不再跟踪时调用）
  static void forget(String path) {
    _entries.remove(_key(path));
  }

  /// 清空全部活动记录与租约计数（仅测试/进程退出使用）
  @visibleForTesting
  static void resetForTest() {
    _entries.clear();
    clock = DateTime.now;
  }

  /// 设置测试时钟（传 null 恢复真实时间）
  @visibleForTesting
  static void debugSetClock(DateTime Function()? now) {
    clock = now ?? DateTime.now;
  }
}

class _CacheActivityEntry {
  _CacheActivityEntry(this.path);

  final String path;
  int pinCount = 0;
  DateTime lastUsed = DateTime.now();
}
