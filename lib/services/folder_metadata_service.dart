// lib/services/folder_metadata_service.dart — 文件夹元数据服务（.folders.json 读写/事务队列/创建删除，物理目录与元数据保持一致）

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../config/storage.dart';
import '../models/video_folder.dart';
import '../utils/file_utils.dart';
import 'path_provider_service.dart';

/// 文件夹元数据服务

/// 文件夹元数据服务
///
/// 负责 .folders.json 的读写、串行事务队列，以及"物理目录 + 元数据"一致性。
class FolderMetadataService {
  FolderMetadataService._();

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
  /// 文件不存在返回空列表；解析失败（损坏）时先备份为 .folders.json.bak
  /// 再返回空列表，避免后续 load-改-存流程用空数据覆盖掉可恢复的原始内容。
  static Future<List<VideoFolder>> loadFolders() async {
    final lockDir = await PathProviderService.getLockVideoDir();
    final file = File(p.join(lockDir, foldersJsonFileName));

    if (!await file.exists()) {
      return [];
    }

    try {
      final content = await file.readAsString();
      final List<dynamic> jsonList = json.decode(content);
      return jsonList.map((j) => VideoFolder.fromJson(j)).toList();
    } catch (e) {
      debugPrint('[SnPlayer] FolderMetadataService.loadFolders: 元数据损坏，备份后重置: $e');
      // 备份损坏文件供人工恢复，避免被后续保存静默覆盖
      try {
        await file.rename('${file.path}.bak');
      } catch (e2) {
        debugPrint('[SnPlayer] FolderMetadataService.loadFolders: 备份失败: $e2');
      }
      return [];
    }
  }

  /// 保存 .folders.json
  ///
  /// 写临时文件后 rename 原子替换，防写入中途崩溃损坏元数据。
  static Future<bool> saveFolders(List<VideoFolder> folders) async {
    File? tmpFile;
    try {
      final lockDir = await PathProviderService.getLockVideoDir();
      final file = File(p.join(lockDir, foldersJsonFileName));
      tmpFile = File(FileUtils.buildTempSiblingPath(file.path));
      final jsonList = folders.map((f) => f.toJson()).toList();
      await tmpFile.writeAsString(json.encode(jsonList), flush: true);
      await tmpFile.rename(file.path);
      return true;
    } catch (e) {
      try {
        if (tmpFile != null && await tmpFile.exists()) {
          await tmpFile.delete();
        }
      } catch (_) {
        // 忽略：临时文件可能未创建，残留由后续写入覆盖/手动清理
      }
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
        if (!shouldSave) { return false; }
        return await saveFolders(folders);
      } catch (e) {
        debugPrint('[SnPlayer] FolderMetadataService.mutateFolders: $e');
        return false;
      }
    });
  }

  /// 创建文件夹（物理目录 + 元数据）
  static Future<VideoFolder?> createFolder(
    String displayName,
    String color,
  ) async {
    return _runExclusive(() async {
      try {
        final now = DateTime.now();
        final timestamp = _formatTimestamp(now);
        final uuid = _generateShortUuid();
        final folderName = 'folder_${timestamp}_$uuid';

        // 创建物理目录
        final lockDir = await PathProviderService.getLockVideoDir();
        final folderDir = Directory(p.join(lockDir, folderName));
        await folderDir.create();

        final folder = VideoFolder(
          name: folderName,
          displayName: displayName,
          color: color,
        );

        // 更新元数据；保存失败则回滚刚创建的物理目录，避免磁盘元数据与
        // 内存状态分叉（否则重启后该文件夹会"消失"但空目录残留）
        final folders = await loadFolders();
        folders.add(folder);
        final saved = await saveFolders(folders);
        if (!saved) {
          try {
            await folderDir.delete();
          } catch (_) {
            // 回滚删除失败：留下空目录，无元数据不显示为标签，不影响正确性
          }
          return null;
        }

        return folder;
      } catch (e) {
        debugPrint('[SnPlayer] FolderMetadataService.createFolder: $e');
        return null;
      }
    });
  }

  /// 删除文件夹（物理目录 + 元数据）
  ///
  /// 返回具体结果而非 bool，便于 UI 区分"非空拒删"与"保存失败"。
  static Future<DeleteFolderResult> deleteFolder(String folderName) async {
    return _runExclusive(() async {
      try {
        final lockDir = await PathProviderService.getLockVideoDir();
        final folderDir = Directory(p.join(lockDir, folderName));

        final exists = await folderDir.exists();
        if (exists) {
          // 检查文件夹是否为空（非空拒绝，防止误删其中的视频）
          final contents = await folderDir.list().toList();
          if (contents.isNotEmpty) {
            return DeleteFolderResult.notEmpty;
          }
        }

        // 先持久化元数据：保存失败则不删物理目录，保持内存与磁盘一致
        final folders = await loadFolders();
        final removed = folders.indexWhere((f) => f.name == folderName);

        // 元数据与磁盘均无此文件夹
        if (!exists && removed == -1) {
          return DeleteFolderResult.notFound;
        }

        // 保留原条目以便复检失败时原样回滚（不丢失显示名与颜色）
        final removedFolder = removed == -1 ? null : folders[removed];
        folders.removeWhere((f) => f.name == folderName);

        final saved = await saveFolders(folders);
        if (!saved) {
          return DeleteFolderResult.saveFailed;
        }

        // 元数据已落盘，再删空物理目录（失败仅残留空目录，无碍正确性）
        if (exists) {
          // 删除前复检：若期间有视频被移入，则回滚元数据并报非空，
          // 避免标签消失却留下无法访问的孤儿视频
          final recheck = await folderDir.list().toList();
          if (recheck.isNotEmpty) {
            if (removedFolder != null) {
              folders.add(removedFolder);
              await saveFolders(folders);
            }
            return DeleteFolderResult.notEmpty;
          }
          try {
            await folderDir.delete();
          } catch (e) {
            debugPrint(
                '[SnPlayer] FolderMetadataService.deleteFolder: 删除物理目录失败: $e');
          }
        }

        return DeleteFolderResult.success;
      } catch (e) {
        debugPrint('[SnPlayer] FolderMetadataService.deleteFolder: $e');
        return DeleteFolderResult.saveFailed;
      }
    });
  }

  static String _formatTimestamp(DateTime dt) {
    return '${dt.year}${dt.month.toString().padLeft(2, '0')}'
        '${dt.day.toString().padLeft(2, '0')}'
        '${dt.hour.toString().padLeft(2, '0')}'
        '${dt.minute.toString().padLeft(2, '0')}'
        '${dt.second.toString().padLeft(2, '0')}';
  }

  static String _generateShortUuid() {
    // 使用 uuid v4 生成真正随机的 UUID，截取前 8 位作为短 ID
    return const Uuid().v4().substring(0, 8);
  }
}
