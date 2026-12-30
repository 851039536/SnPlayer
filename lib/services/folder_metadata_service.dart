// lib/services/folder_metadata_service.dart — 文件夹元数据服务（私有 folders.json 事务队列/严格一致的创建与删除，物理目录与元数据保持一致）

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/video_folder.dart';
import '../utils/crypto_utils.dart';
import '../utils/enc_v3_format.dart';
import '../utils/vault_path.dart';
import 'folder_coordinator.dart';
import 'folder_index_store.dart';
import 'path_provider_service.dart';

export 'folder_index_store.dart' show FolderMetadataReadException;

/// 文件夹元数据服务
///
/// 负责私有 folders.json 的读写、串行事务队列，以及"物理目录 + 元数据"一致性。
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

  /// 读取应用私有文件夹索引（必要时迁移旧共享索引）
  static Future<List<VideoFolder>> loadFolders() => FolderIndexStore.load();

  /// 原子保存应用私有文件夹索引
  static Future<bool> saveFolders(List<VideoFolder> folders) =>
      FolderIndexStore.save(folders);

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
        final folderName =
            'folder_${EncV3Format.fileIdHex(CryptoUtils.generateRandomBytes(16))}';
        final folderPath =
            await PathProviderService.getVaultFolderDir(folderName);
        folderDir = Directory(folderPath);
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
    if (!VaultPath.isValidFolderId(folderName)) {
      return DeleteFolderResult.saveFailed;
    }
    final folderDir =
        Directory(await PathProviderService.getVaultFolderDir(folderName));
    final type = await FileSystemEntity.type(
      folderDir.path,
      followLinks: false,
    );
    if (type != FileSystemEntityType.notFound &&
        type != FileSystemEntityType.directory) {
      return DeleteFolderResult.saveFailed;
    }
    final exists = type == FileSystemEntityType.directory;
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
}
