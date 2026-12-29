// lib/services/temp_file_sweeper.dart — 启动期临时件严格清扫（新/旧命名）与在途临时件标记保护

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../utils/temp_file_names.dart';
import 'path_provider_service.dart';

/// 在途临时件标记注册表（进程内）
///
/// 写入方在开始写临时件前 [markActive]，结束（成功/失败清理后）[unmarkActive]；
/// 启动清扫遇到仍被标记的路径会跳过，绝不删除正在使用的临时件。
class ActiveTempRegistry {
  ActiveTempRegistry._();

  static final Map<String, int> _active = {};

  static String _key(String path) {
    final normalized = p.normalize(p.absolute(path));
    return Platform.isWindows ? normalized.toLowerCase() : normalized;
  }

  /// 标记临时件正在使用（支持同一路径重入计数）
  static void markActive(String path) {
    final key = _key(path);
    _active[key] = (_active[key] ?? 0) + 1;
  }

  /// 取消在用标记（计数归零后移除）
  static void unmarkActive(String path) {
    final key = _key(path);
    final count = _active[key];
    if (count == null) {
      return;
    }
    if (count <= 1) {
      _active.remove(key);
    } else {
      _active[key] = count - 1;
    }
  }

  /// 该临时件当前是否被标记为在用
  static bool isActive(String path) => _active.containsKey(_key(path));

  /// 当前在用标记数量（调试/测试用）
  static int get activeCount => _active.length;

  /// 清空全部在用标记（测试/进程退出时使用）
  static void clear() => _active.clear();
}

/// 一次启动清扫的结果
class TempSweepReport {
  /// 已成功删除的临时文件路径
  final List<String> deletedPaths;

  /// 命中临时命名但因在途标记/受保护路径而跳过的文件路径
  final List<String> skippedActivePaths;

  /// 删除失败的文件路径（不阻断启动）
  final List<String> failedPaths;

  const TempSweepReport({
    required this.deletedPaths,
    required this.skippedActivePaths,
    required this.failedPaths,
  });

  int get deletedCount => deletedPaths.length;

  int get skippedCount => skippedActivePaths.length;

  bool get hasFailures => failedPaths.isNotEmpty;
}

/// 应用临时文件启动清扫器
///
/// 与 `PlaybackCacheManager` 的 1 小时孤儿回收不同：启动清扫在应用初始化时
/// 执行，进程内尚无正常写入中的临时件（除已显式在途标记的），因此对
/// `TempFileNames.isTempName` 严格命中的新/旧临时件立即回收，避免旧版本或
/// 上次进程被杀遗留的临时件长期占用媒体目录与缓存空间。
class TempFileSweeper {
  TempFileSweeper._();

  /// 清扫给定目录（递归）中的临时件
  ///
  /// - 只删除 [TempFileNames.isTempName] 严格命中的文件；普通文件、正式缓存、
  ///   缩略图、`.folders.json`/`.bak`、`.enc` 等绝不删除
  /// - [ActiveTempRegistry] 中在途标记的文件与 [protectedPaths] 指定的文件跳过
  /// - 目录不存在、目录列举失败或单文件删除失败均不抛出，记录到报告
  /// - 不跟随符号链接目录，避免越出应用管理目录
  static Future<TempSweepReport> sweepDirectories(
    Iterable<String> directories, {
    Set<String> protectedPaths = const {},
  }) async {
    final deleted = <String>[];
    final skipped = <String>[];
    final failed = <String>[];
    final protectedKeys = protectedPaths.map(_pathKey).toSet();
    final visitedDirs = <String>{};

    for (final dirPath in directories) {
      final dirKey = _pathKey(dirPath);
      if (!visitedDirs.add(dirKey)) {
        continue;
      }
      final dir = Directory(dirPath);
      if (!await dir.exists()) {
        continue;
      }
      try {
        await for (final entity in dir.list(
          recursive: true,
          followLinks: false,
        )) {
          if (entity is! File) {
            continue;
          }
          final name = p.basename(entity.path);
          if (!TempFileNames.isTempName(name)) {
            continue;
          }
          if (protectedKeys.contains(_pathKey(entity.path)) ||
              ActiveTempRegistry.isActive(entity.path)) {
            skipped.add(entity.path);
            continue;
          }
          try {
            await entity.delete();
            deleted.add(entity.path);
          } catch (e) {
            failed.add(entity.path);
            debugPrint('[SnPlayer] TempFileSweeper: 删除临时件失败 '
                '${entity.path}: $e');
          }
        }
      } catch (e) {
        debugPrint('[SnPlayer] TempFileSweeper: 遍历目录失败 $dirPath: $e');
      }
    }

    return TempSweepReport(
      deletedPaths: deleted,
      skippedActivePaths: skipped,
      failedPaths: failed,
    );
  }

  /// 清扫应用管理的四个目录（LockVideo / UnLockVideo / play_cache / thumb_cache）
  ///
  /// [directories] 可显式传入（启动初始化已解析好目录时避免重复查询平台路径）；
  /// 未提供时通过 [PathProviderService] 解析。
  static Future<TempSweepReport> sweepAppManagedDirs({
    Iterable<String>? directories,
    Set<String> protectedPaths = const {},
  }) async {
    final dirs = directories ??
        <String>[
          await PathProviderService.getLockVideoDir(),
          await PathProviderService.getUnlockVideoDir(),
          await PathProviderService.getCacheDir(),
          await PathProviderService.getThumbCacheDir(),
        ];
    final report = await sweepDirectories(dirs, protectedPaths: protectedPaths);
    if (report.deletedCount > 0 || report.hasFailures) {
      debugPrint('[SnPlayer] TempFileSweeper: 启动清理临时件 '
          '${report.deletedCount} 个，跳过 ${report.skippedCount} 个，'
          '失败 ${report.failedPaths.length} 个');
    }
    return report;
  }

  static String _pathKey(String path) {
    final normalized = p.normalize(p.absolute(path));
    return Platform.isWindows ? normalized.toLowerCase() : normalized;
  }
}
