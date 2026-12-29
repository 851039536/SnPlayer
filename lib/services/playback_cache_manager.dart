// lib/services/playback_cache_manager.dart — 播放磁盘缓存清理策略（活动租约保护 / 过期 / LRU 超量 / 孤儿临时文件 / 用户清空）

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../config/playback.dart';
import '../utils/temp_file_names.dart';
import 'cache_activity_registry.dart';
import 'directory_walker.dart';
import 'path_provider_service.dart';
import 'safe_delete_helper.dart';
import 'temp_file_sweeper.dart';

/// 播放磁盘缓存清理策略
///
/// 读侧校验与命名见 [PlaybackCacheWriter]（缓存读/写单元）。
/// 本类负责：过期清理（3 天）、LRU 总量淘汰（上限 500MB）、
/// 孤儿临时文件回收（1 小时阈值）与用户主动清空。
///
/// 在途文件保护统一使用显式租约（[CacheActivityRegistry]）：播放中的磁盘缓存、
/// 正在写入的缓存目标与视频工具临时件持有租约，清理全部跳过；不再依据
/// mtime「最近 2 分钟视为在途」的启发式。最近使用但已无租约的缓存可被用户清空。
class PlaybackCacheManager {
  PlaybackCacheManager._();

  /// 孤儿临时文件回收阈值（1 小时）
  ///
  /// .decrypting.tmp / .chunk_N.tmp / thumbgen_ / thumb_partial_ 正常流程由
  /// 创建方 finally 自删；进程被杀时会遗留，超过此时长仍存在即视为孤儿。
  /// 仍持有租约/在途标记的临时件不回收。
  static const Duration _orphanTempMaxAge = Duration(hours: 1);

  /// 判断是否为正式播放缓存文件（play_*.mp4）
  ///
  /// 必须对 basename 做前缀 + 后缀双条件判断：缓存目录名就叫 play_cache，
  /// 对全路径 contains('play_') 恒为真；仅前缀则 play_x.mp4.decrypting.tmp 也会误判。
  static bool _isPlayCacheFile(String path) {
    final name = p.basename(path);
    return name.startsWith('play_') && name.endsWith('.mp4');
  }

  /// 判断是否为可回收的临时文件（超龄即孤儿）
  static bool _isTempFile(String path) {
    return TempFileNames.isTempName(p.basename(path));
  }

  /// 是否被显式租约或原子写在途标记保护（任何清理都不得删除）
  static bool _isProtected(String path) {
    return CacheActivityRegistry.isPinned(path) ||
        ActiveTempRegistry.isActive(path);
  }

  /// 文件最近使用时间：注册表记录与 mtime 取较新者
  ///
  /// 注册表记录本进程内的 pin/touch/release；进程重启后为空，回退到 mtime
  /// （[PlaybackCacheWriter] 命中/写入仍会刷新 mtime，作为跨进程兜底）。
  static DateTime _lastUsedOf(String path, DateTime modified) {
    final tracked = CacheActivityRegistry.lastUsedAt(path);
    if (tracked == null || !tracked.isAfter(modified)) {
      return modified;
    }
    return tracked;
  }

  /// 单次遍历缓存目录：收集正式缓存文件信息，可选同步回收孤儿临时文件
  static Future<List<_CacheFileInfo>> _listPlayCacheFiles(
    String cacheDir, {
    bool reapOrphans = false,
  }) async {
    final files = <_CacheFileInfo>[];
    final now = DateTime.now();
    await forEachTopLevelFile(
      cacheDir,
      (entity) async {
        if (_isPlayCacheFile(entity.path)) {
          final stat = await entity.stat();
          files.add(_CacheFileInfo(
            path: entity.path,
            size: stat.size,
            modified: stat.modified,
            lastUsed: _lastUsedOf(entity.path, stat.modified),
          ));
        } else if (reapOrphans && _isTempFile(entity.path)) {
          if (_isProtected(entity.path)) {
            return;
          }
          final stat = await entity.stat();
          if (now.difference(stat.modified) > _orphanTempMaxAge &&
              await SafeDeleteHelper.fastDelete(entity.path)) {
            CacheActivityRegistry.forget(entity.path);
          }
        }
      },
      logTag: 'PlaybackCacheManager._listPlayCacheFiles',
    );
    return files;
  }

  /// 删除列表中已过期的缓存文件，并从列表移除（供后续 LRU 阶段复用列表）
  ///
  /// 过期判断基于最近使用时间（[CacheActivityRegistry] 优先，mtime 兜底）；
  /// 仍有租约的文件跳过。
  static Future<int> _deleteExpired(
    List<_CacheFileInfo> files, {
    required DateTime now,
  }) async {
    int deleted = 0;
    const maxAge = Duration(days: playCacheExpireDays);

    final remaining = <_CacheFileInfo>[];
    for (final file in files) {
      if (_isProtected(file.path)) {
        remaining.add(file);
        continue;
      }
      if (now.difference(file.lastUsed) > maxAge &&
          await SafeDeleteHelper.fastDelete(file.path)) {
        CacheActivityRegistry.forget(file.path);
        deleted++;
      } else {
        remaining.add(file);
      }
    }
    files
      ..clear()
      ..addAll(remaining);

    if (deleted > 0) {
      debugPrint('[SnPlayer] PlaybackCacheManager: 清理过期缓存 $deleted 个文件');
    }
    return deleted;
  }

  /// 清理超量缓存文件（LRU 策略）
  ///
  /// 当缓存目录总大小超过 [maxBytes]（默认 [playCacheMaxSize]）时，
  /// 按最近使用时间从旧到新删除未加租约的文件直到总量不超限。
  /// [exemptPath] 淘汰时跳过的文件（写后清理时豁免刚产出的缓存，防自删）。
  /// 返回删除的文件数量。
  static Future<int> cleanupOversizedCache(
    String cacheDir, {
    String? exemptPath,
    int maxBytes = playCacheMaxSize,
  }) async {
    final files = await _listPlayCacheFiles(cacheDir);
    return _evictOversized(files, exemptPath: exemptPath, maxBytes: maxBytes);
  }

  /// LRU 淘汰实现：对已收集的文件列表按总量上限淘汰
  static Future<int> _evictOversized(
    List<_CacheFileInfo> files, {
    String? exemptPath,
    required int maxBytes,
  }) async {
    int totalSize = files.fold(0, (sum, f) => sum + f.size);
    if (totalSize <= maxBytes) {
      return 0;
    }

    // 按最近使用时间升序排序（最旧在前）；注册表记录优先于 mtime
    files.sort((a, b) => a.lastUsed.compareTo(b.lastUsed));

    int deleted = 0;
    for (final file in files) {
      if (totalSize <= maxBytes) {
        break;
      }
      if (exemptPath != null && p.equals(file.path, exemptPath)) {
        continue;
      }
      if (_isProtected(file.path)) {
        continue;
      }
      if (await SafeDeleteHelper.fastDelete(file.path)) {
        CacheActivityRegistry.forget(file.path);
        totalSize -= file.size;
        deleted++;
      }
    }

    if (deleted > 0) {
      debugPrint('[SnPlayer] PlaybackCacheManager: 清理超量缓存 $deleted 个文件，'
          '剩余 ${totalSize ~/ 1024 ~/ 1024}MB');
    }
    return deleted;
  }

  /// 执行完整的播放缓存清理（孤儿临时文件回收 + 过期 + 超量），单次目录遍历
  ///
  /// 启动清理编排在调用方（延迟执行以避免与首屏 IO 竞争），
  /// 与缩略图过期清理一并由 `VideoListProvider._runStartupCacheCleanup` 触发。
  /// [cacheDir] 显式传入时不再查询平台路径（测试/复用目录）；[maxBytes]/[now]
  /// 可注入便于确定性验证 TTL 与 LRU。
  static Future<void> cleanupPlayCache({
    String? cacheDir,
    int maxBytes = playCacheMaxSize,
    DateTime? now,
  }) async {
    final dir = cacheDir ?? await PathProviderService.getCacheDir();
    final files = await _listPlayCacheFiles(dir, reapOrphans: true);
    await _deleteExpired(files, now: now ?? DateTime.now());
    await _evictOversized(files, maxBytes: maxBytes);
  }

  /// 用户主动清理全部缓存（播放缓存目录 + 缩略图磁盘缓存目录）
  ///
  /// 显式租约（[CacheActivityRegistry]）/在途标记保护之外的顶层文件全部删除，
  /// 包括最近使用过但当前无租约的缓存与最近产生的临时件；不再按 mtime 跳过。
  /// 删除走快速删除。返回删除数量；参数保持兼容（无参调用查询平台路径）。
  static Future<({int playDeleted, int thumbDeleted})> clearAllUserCache({
    String? playCacheDir,
    String? thumbCacheDir,
  }) async {
    final cacheDir = playCacheDir ?? await PathProviderService.getCacheDir();
    final playDeleted = await _deleteAllUnpinned(cacheDir);

    final thumbDir = thumbCacheDir ?? await PathProviderService.getThumbCacheDir();
    final thumbDeleted = await _deleteAllUnpinned(thumbDir);

    return (playDeleted: playDeleted, thumbDeleted: thumbDeleted);
  }

  /// 删除目录下所有顶层文件（仅跳过有活动租约/在途标记的文件）
  static Future<int> _deleteAllUnpinned(String dirPath) async {
    int count = 0;
    await forEachTopLevelFile(
      dirPath,
      (file) async {
        if (_isProtected(file.path)) {
          return;
        }
        if (await SafeDeleteHelper.fastDelete(file.path)) {
          CacheActivityRegistry.forget(file.path);
          count++;
        }
      },
      logTag: 'PlaybackCacheManager._deleteAllUnpinned',
    );
    return count;
  }
}

/// 缓存文件信息（内部使用）
class _CacheFileInfo {
  final String path;
  final int size;
  final DateTime modified;
  final DateTime lastUsed;

  const _CacheFileInfo({
    required this.path,
    required this.size,
    required this.modified,
    required this.lastUsed,
  });
}
