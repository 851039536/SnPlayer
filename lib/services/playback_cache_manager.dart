// lib/services/playback_cache_manager.dart — 播放磁盘缓存清理策略（过期 / LRU 超量 / 孤儿临时文件 / 用户清空）

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../config/playback.dart';
import '../utils/temp_file_names.dart';
import 'directory_walker.dart';
import 'path_provider_service.dart';
import 'safe_delete_helper.dart';

/// 播放磁盘缓存清理策略
///
/// 读侧校验与命名见 [PlaybackCacheWriter]（缓存读/写单元）。
/// 本类负责：过期清理（3 天）、LRU 总量淘汰（上限 500MB）、
/// 孤儿临时文件回收（1 小时阈值）与用户主动清空。
class PlaybackCacheManager {
  PlaybackCacheManager._();

  /// 孤儿临时文件回收阈值（1 小时）
  ///
  /// .decrypting.tmp / .chunk_N.tmp / thumbgen_ / thumb_partial_ 正常流程由
  /// 创建方 finally 自删；进程被杀时会遗留，超过此时长仍存在即视为孤儿。
  static const Duration _orphanTempMaxAge = Duration(hours: 1);

  /// 用户主动清理时的在途护栏（2 分钟）
  ///
  /// 与 [_orphanTempMaxAge] 语义不同：护栏保护"正在写"的文件不被用户清理误删，
  /// 孤儿阈值判断"写入方已死"的残留；二者不可合并为同一数值。
  static const Duration userClearInFlightGuard = Duration(minutes: 2);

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
          ));
        } else if (reapOrphans && _isTempFile(entity.path)) {
          final stat = await entity.stat();
          if (now.difference(stat.modified) > _orphanTempMaxAge) {
            await SafeDeleteHelper.fastDelete(entity.path);
          }
        }
      },
      logTag: 'PlaybackCacheManager._listPlayCacheFiles',
    );
    return files;
  }

  /// 删除列表中已过期的缓存文件，并从列表移除（供后续 LRU 阶段复用列表）
  static Future<int> _deleteExpired(List<_CacheFileInfo> files) async {
    int deleted = 0;
    final now = DateTime.now();
    const maxAge = Duration(days: playCacheExpireDays);

    final remaining = <_CacheFileInfo>[];
    for (final file in files) {
      if (now.difference(file.modified) > maxAge &&
          await SafeDeleteHelper.fastDelete(file.path)) {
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
  /// 当缓存目录总大小超过 [playCacheMaxSize] 时，
  /// 按最久未使用优先策略删除文件直到总量低于上限。
  /// [exemptPath] 淘汰时跳过的文件（写后清理时豁免刚产出的缓存，防自删）。
  /// 返回删除的文件数量。
  static Future<int> cleanupOversizedCache(
    String cacheDir, {
    String? exemptPath,
  }) async {
    final files = await _listPlayCacheFiles(cacheDir);
    return _evictOversized(files, exemptPath: exemptPath);
  }

  /// LRU 淘汰实现：对已收集的文件列表按总量上限淘汰
  static Future<int> _evictOversized(
    List<_CacheFileInfo> files, {
    String? exemptPath,
  }) async {
    int totalSize = files.fold(0, (sum, f) => sum + f.size);
    if (totalSize <= playCacheMaxSize) {
      return 0;
    }

    // 按修改时间升序排序（最旧在前）；getCachedFile 命中会 touch mtime，
    // 故"最旧"即"最久未使用"（真 LRU）
    files.sort((a, b) => a.modified.compareTo(b.modified));

    int deleted = 0;
    for (final file in files) {
      if (totalSize <= playCacheMaxSize) {
        break;
      }
      if (exemptPath != null && p.equals(file.path, exemptPath)) {
        continue;
      }
      if (await SafeDeleteHelper.fastDelete(file.path)) {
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
  static Future<void> cleanupPlayCache() async {
    final cacheDir = await PathProviderService.getCacheDir();
    final files = await _listPlayCacheFiles(cacheDir, reapOrphans: true);
    await _deleteExpired(files);
    await _evictOversized(files);
  }

  /// 用户主动清理全部缓存（播放缓存目录 + 缩略图磁盘缓存目录）
  ///
  /// 统一使用 [userClearInFlightGuard] 保护在途文件；删除走快速删除。
  static Future<({int playDeleted, int thumbDeleted})>
      clearAllUserCache() async {
    final cacheDir = await PathProviderService.getCacheDir();
    final playDeleted = await _deleteAllWithInFlightGuard(cacheDir);

    final thumbCacheDir = await PathProviderService.getThumbCacheDir();
    final thumbDeleted = await _deleteAllWithInFlightGuard(thumbCacheDir);

    return (playDeleted: playDeleted, thumbDeleted: thumbDeleted);
  }

  /// 删除目录下所有顶层文件（跳过在途护栏内的文件）
  static Future<int> _deleteAllWithInFlightGuard(String dirPath) async {
    final now = DateTime.now();
    int count = 0;
    await forEachTopLevelFile(
      dirPath,
      (file) async {
        final stat = await file.stat();
        if (now.difference(stat.modified) < userClearInFlightGuard) {
          return;
        }
        if (await SafeDeleteHelper.fastDelete(file.path)) {
          count++;
        }
      },
      logTag: 'PlaybackCacheManager._deleteAllWithInFlightGuard',
    );
    return count;
  }
}

/// 缓存文件信息（内部使用）
class _CacheFileInfo {
  final String path;
  final int size;
  final DateTime modified;

  const _CacheFileInfo({
    required this.path,
    required this.size,
    required this.modified,
  });
}
