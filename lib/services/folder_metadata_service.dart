// lib/services/folder_metadata_service.dart — 文件夹元数据服务（.folders.json 事务队列/严格一致的创建与删除，物理目录与元数据保持一致）

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../config/storage.dart';
import '../models/video_folder.dart';
import '../utils/file_utils.dart';
import 'atomic_file_writer.dart';
import 'folder_coordinator.dart';
import 'path_provider_service.dart';

/// 文件夹元数据瞬态读取失败（IO 错误或损坏后备份失败）
///
/// 与「文件不存在」（返回空表）和「内容损坏但已成功备份」（返回空表）区分：
/// 抛出该异常时调用方不得继续执行「读-改-写」，避免用空表覆盖磁盘上的原始数据。
class FolderMetadataReadException implements Exception {
  final String message;
  final Object? cause;

  const FolderMetadataReadException(this.message, [this.cause]);

  @override
  String toString() => cause == null ? message : '$message: $cause';
}

/// 文件夹元数据服务
///
/// 负责 .folders.json 的读写、串行事务队列，以及"物理目录 + 元数据"一致性。
/// 删除文件夹先向 [FolderCoordinator] 取得独占删除租约（存在活动写入租约时立即
/// 返回 notEmpty），并在租约内完成「元数据保存 → 物理目录复检 → 删除 → 失败回滚」。
class FolderMetadataService {
  FolderMetadataService._();

  /// 测试钩子：元数据已保存、物理复检前调用（模拟并发写入/删除失败）
  @visibleForTesting
  static Future<void> Function(Directory folderDir)? debugBeforePhysicalRecheck;

  /// 测试钩子：物理复检通过、真正删除目录前调用
  @visibleForTesting
  static Future<void> Function(Directory folderDir)? debugBeforeFolderDelete;

  /// 元数据变更串行队列（互斥锁）
  ///
  /// 文件夹元数据操作均为 load → 改 → save 的读改写序列，无锁并发时会互相
  /// 覆盖导致丢数据。所有涉及元数据写入的操作都经 [_runExclusive] 排队执行。
  static Future<void> _mutationQueue = Future<void>.value();

  /// 串行执行一个元数据变更操作
  static Future<T> _runExclusive<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _mutationQueue = _mutationQueue.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, s) {
        completer.completeError(e, s);
      }
    });
    return completer.future;
  }

  /// 读取 .folders.json
  ///
  /// - 文件不存在：返回空列表（可安全写入新文件）
  /// - 内容损坏（非 UTF-8 / JSON 解析失败 / 顶层非数组 / 记录解析抛错）：
  ///   先把原文件原子改名为唯一 `.corrupt.bak` 备份，再以空表继续
  /// - 瞬态 IO 失败或损坏备份失败：抛 [FolderMetadataReadException]，不返回可写空表，
  ///   下一次读取可重试；调用方（事务队列）不会用空表覆盖磁盘数据
  static Future<List<VideoFolder>> loadFolders() async {
    final lockDir = await PathProviderService.getLockVideoDir();
    final file = File(p.join(lockDir, foldersJsonFileName));

    // 元数据路径必须是普通文件：不存在 → 空表；被同名目录/其它实体占据 → 视为
    // 读取失败（绝不能当成"缺失"返回可写空表并覆盖/绕过原数据）
    final FileSystemEntityType type;
    try {
      type = await FileSystemEntity.type(file.path);
    } catch (e) {
      throw FolderMetadataReadException('无法检查文件夹元数据路径', e);
    }
    if (type == FileSystemEntityType.notFound) {
      return [];
    }
    if (type != FileSystemEntityType.file) {
      throw const FolderMetadataReadException('文件夹元数据路径不是普通文件');
    }

    final List<int> bytes;
    try {
      bytes = await file.readAsBytes();
    } on FileSystemException catch (e) {
      FileSystemEntityType after;
      try {
        after = await FileSystemEntity.type(file.path);
      } catch (e2) {
        throw FolderMetadataReadException('读取文件夹元数据失败', e2);
      }
      if (after == FileSystemEntityType.notFound) {
        return [];
      }
      throw FolderMetadataReadException('读取文件夹元数据失败', e);
    } catch (e) {
      throw FolderMetadataReadException('读取文件夹元数据失败', e);
    }

    final String content;
    try {
      content = utf8.decode(bytes);
    } on FormatException catch (e) {
      return _recoverCorrupt(file, '不是有效 UTF-8: $e');
    }

    final dynamic decoded;
    try {
      decoded = json.decode(content);
    } catch (e) {
      return _recoverCorrupt(file, 'JSON 解析失败: $e');
    }
    if (decoded is! List) {
      return _recoverCorrupt(file, '顶层不是 JSON 数组');
    }
    try {
      return decoded
          .map<VideoFolder>(
            (j) => VideoFolder.fromJson(j as Map<String, dynamic>),
          )
          .toList();
    } catch (e) {
      return _recoverCorrupt(file, '记录解析失败: $e');
    }
  }

  /// 损坏文件先改名为唯一备份再返回空表；备份失败则拒绝继续（不覆盖原文件）
  static Future<List<VideoFolder>> _recoverCorrupt(
    File file,
    String reason,
  ) async {
    final backupPath = await _backupCorruptFile(file, reason);
    debugPrint('[SnPlayer] FolderMetadataService.loadFolders: '
        '元数据损坏（$reason），已备份为 $backupPath');
    return [];
  }

  static Future<String> _backupCorruptFile(File file, String reason) async {
    final micros = DateTime.now().microsecondsSinceEpoch;
    final backupPath = '${file.path}.$micros.corrupt.bak';
    try {
      await file.rename(backupPath);
    } on FileSystemException catch (e) {
      bool exists;
      try {
        exists = await file.exists();
      } catch (_) {
        exists = true;
      }
      if (!exists) {
        // 读取后、备份前文件被外部删除：无需备份，空表可写
        return backupPath;
      }
      throw FolderMetadataReadException(
        '文件夹元数据损坏（$reason）且备份失败，拒绝覆盖原文件',
        e,
      );
    }
    return backupPath;
  }

  /// 保存 .folders.json
  ///
  /// 写临时文件后 rename 原子替换，防写入中途崩溃损坏元数据。
  static Future<bool> saveFolders(List<VideoFolder> folders) async {
    try {
      final lockDir = await PathProviderService.getLockVideoDir();
      final file = File(p.join(lockDir, foldersJsonFileName));
      final jsonList = folders.map((f) => f.toJson()).toList();
      await AtomicFileWriter.write(
        targetPath: file.path,
        writeTemp: (tmpPath) =>
            File(tmpPath).writeAsString(json.encode(jsonList), flush: true),
      );
      return true;
    } catch (e) {
      debugPrint('[SnPlayer] FolderMetadataService.saveFolders: $e');
      return false;
    }
  }

  /// 在互斥队列中执行一次"读取最新元数据 → 修改 → 保存"操作
  ///
  /// [mutator] 直接修改传入的列表并返回 true 表示需要保存；返回 false 则跳过保存。
  /// 供 FolderProvider 等上层复用，保证与 createFolder/deleteFolder 之间的串行性。
  static Future<bool> mutateFolders(
    Future<bool> Function(List<VideoFolder> folders) mutator,
  ) {
    return _runExclusive(() async {
      try {
        final folders = await loadFolders();
        final shouldSave = await mutator(folders);
        if (!shouldSave) {
          return false;
        }
        return await saveFolders(folders);
      } catch (e) {
        debugPrint('[SnPlayer] FolderMetadataService.mutateFolders: $e');
        return false;
      }
    });
  }

  /// 创建文件夹（物理目录 + 元数据）
  ///
  /// 物理目录创建后任一步失败（含元数据读取瞬态失败、保存失败）都会回滚删除刚创建
  /// 的空目录，避免重启后出现"元数据里没有、磁盘上残留"的孤儿文件夹。
  static Future<VideoFolder?> createFolder(
    String displayName,
    String color,
  ) {
    return _runExclusive(() async {
      Directory? folderDir;
      try {
        final now = DateTime.now();
        final timestamp = FileUtils.formatCompactDateTime(now);
        final uuid = _generateShortUuid();
        final folderName = 'folder_${timestamp}_$uuid';

        final lockDir = await PathProviderService.getLockVideoDir();
        folderDir = Directory(p.join(lockDir, folderName));
        await folderDir.create();

        final folder = VideoFolder(
          name: folderName,
          displayName: displayName,
          color: color,
        );
        final folders = await loadFolders();
        folders.add(folder);
        final saved = await saveFolders(folders);
        if (!saved) {
          await _deleteEmptyDirectoryQuietly(folderDir);
          return null;
        }
        return folder;
      } catch (e) {
        debugPrint('[SnPlayer] FolderMetadataService.createFolder: $e');
        if (folderDir != null) {
          await _deleteEmptyDirectoryQuietly(folderDir);
        }
        return null;
      }
    });
  }

  /// 删除文件夹（物理目录 + 元数据）
  ///
  /// 返回具体结果而非 bool，便于 UI 区分"非空拒删"与"失败"。
  /// - 有活动写入租约（导入/工具/移动进行中）：立即返回 [DeleteFolderResult.notEmpty]，
  ///   不等待分钟级加密/转码
  /// - 删除租约内完成元数据保存与物理目录确认；物理删除或复检失败时回滚元数据并
  ///   返回失败（[DeleteFolderResult.saveFailed] / [DeleteFolderResult.notEmpty]），
  ///   绝不把失败报告为成功
  static Future<DeleteFolderResult> deleteFolder(String folderName) async {
    final FolderDeleteLease? lease;
    try {
      lease = await FolderCoordinator.tryAcquireDeleteLease(folderName);
    } catch (e) {
      debugPrint('[SnPlayer] FolderMetadataService.deleteFolder: $e');
      return DeleteFolderResult.saveFailed;
    }
    if (lease == null) {
      return DeleteFolderResult.notEmpty;
    }
    try {
      return await _runExclusive(() => _deleteFolderLocked(folderName));
    } catch (e) {
      debugPrint('[SnPlayer] FolderMetadataService.deleteFolder: $e');
      return DeleteFolderResult.saveFailed;
    } finally {
      lease.release();
    }
  }

  /// 在删除租约 + 元数据事务队列内执行的删除流程
  static Future<DeleteFolderResult> _deleteFolderLocked(
    String folderName,
  ) async {
    final lockDir = await PathProviderService.getLockVideoDir();
    final folderDir = Directory(p.join(lockDir, folderName));

    final exists = await folderDir.exists();
    if (exists) {
      final initialContents = await folderDir.list().toList();
      if (initialContents.isNotEmpty) {
        return DeleteFolderResult.notEmpty;
      }
    }

    final folders = await loadFolders();
    final removedIndex = folders.indexWhere((f) => f.name == folderName);
    // 元数据与磁盘均无此文件夹
    if (!exists && removedIndex == -1) {
      return DeleteFolderResult.notFound;
    }
    // 保留原始元数据顺序，物理删除/复检失败时原样回滚（不丢显示名与颜色）
    final originalFolders = List<VideoFolder>.of(folders);
    final hadMetadata = removedIndex != -1;
    if (hadMetadata) {
      folders.removeAt(removedIndex);
      // 先持久化元数据：保存失败则不动物理目录
      final saved = await saveFolders(folders);
      if (!saved) {
        return DeleteFolderResult.saveFailed;
      }
    }

    // 仅元数据条目（物理目录已不存在）：元数据保存成功即完成
    if (!exists) {
      return DeleteFolderResult.success;
    }

    try {
      final beforeRecheck = debugBeforePhysicalRecheck;
      if (beforeRecheck != null) {
        await beforeRecheck(folderDir);
      }
      // 删除前复检：若期间有文件被移入/写入，回滚元数据并报非空
      final recheck = await folderDir.list().toList();
      if (recheck.isNotEmpty) {
        if (hadMetadata) {
          final restored = await _restoreFolders(originalFolders);
          if (!restored) {
            debugPrint('[SnPlayer] FolderMetadataService.deleteFolder: '
                '文件夹非空且元数据回滚失败 $folderName');
            return DeleteFolderResult.saveFailed;
          }
        }
        return DeleteFolderResult.notEmpty;
      }
      final beforeDelete = debugBeforeFolderDelete;
      if (beforeDelete != null) {
        await beforeDelete(folderDir);
      }
      await folderDir.delete();
      if (await folderDir.exists()) {
        throw FileSystemException('物理目录删除后仍存在', folderDir.path);
      }
      return DeleteFolderResult.success;
    } catch (e) {
      debugPrint('[SnPlayer] FolderMetadataService.deleteFolder: '
          '删除物理目录失败 $folderName: $e');
      if (hadMetadata) {
        final restored = await _restoreFolders(originalFolders);
        if (!restored) {
          debugPrint('[SnPlayer] FolderMetadataService.deleteFolder: '
              '物理删除失败且元数据回滚失败 $folderName');
        }
      }
      return DeleteFolderResult.saveFailed;
    }
  }

  /// 回滚文件夹元数据到删除前快照；返回是否成功落盘
  static Future<bool> _restoreFolders(List<VideoFolder> originalFolders) async {
    try {
      return await saveFolders(originalFolders);
    } catch (e) {
      debugPrint('[SnPlayer] FolderMetadataService: 回滚元数据异常: $e');
      return false;
    }
  }

  static Future<void> _deleteEmptyDirectoryQuietly(Directory dir) async {
    try {
      await dir.delete();
    } catch (_) {
      // 回滚删除失败：留下空目录，无元数据不显示为标签，不影响正确性
    }
  }

  static String _generateShortUuid() {
    // 使用 uuid v4 生成真正随机的 UUID，截取前 8 位作为短 ID
    return const Uuid().v4().substring(0, 8);
  }
}
