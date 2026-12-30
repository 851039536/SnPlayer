// lib/services/folder_index_store.dart — 文件夹索引文件读写（应用私有目录、旧共享索引一次性迁移、损坏/非法条目备份）

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../config/storage.dart';
import '../models/video_folder.dart';
import '../utils/vault_path.dart';
import 'atomic_file_writer.dart';
import 'path_provider_service.dart';

/// 文件夹元数据瞬态读取失败（IO 错误、备份失败或迁移写入失败）
///
/// 调用方不得把失败当成空表继续保存，避免覆盖磁盘上的原始数据。
class FolderMetadataReadException implements Exception {
  final String message;
  final Object? cause;

  const FolderMetadataReadException(this.message, [this.cause]);

  @override
  String toString() => cause == null ? message : '$message: $cause';
}

/// 文件夹索引文件存储
///
/// 索引只存在应用私有支持目录；旧版共享加密库根下的 `.folders.json`
/// 仅在私有索引缺失时读取一次，写入成功后隔离到私有备份区并删除共享副本。
class FolderIndexStore {
  FolderIndexStore._();

  static const String _legacyBackupDirName = 'folder_index_legacy';

  /// 读取索引；必要时完成旧索引迁移并清理共享目录残留
  static Future<List<VideoFolder>> load() async {
    final indexFile = File(await PathProviderService.getFoldersIndexFile());
    await _migrateLegacyIfNeeded(indexFile);
    await _quarantineLegacyArtifacts();
    return _readIndex(indexFile);
  }

  /// 原子保存索引；文件夹 ID 非法或重复时拒绝写入
  static Future<bool> save(List<VideoFolder> folders) async {
    if (!_areValidFolders(folders)) {
      debugPrint('[SnPlayer] FolderIndexStore.save: 文件夹 ID 非法或重复，拒绝写入');
      return false;
    }
    try {
      final file = await PathProviderService.getFoldersIndexFile();
      await Directory(p.dirname(file)).create(recursive: true);
      final jsonList = folders.map((f) => f.toJson()).toList();
      await AtomicFileWriter.write(
        targetPath: file,
        writeTemp: (tmpPath) =>
            File(tmpPath).writeAsString(json.encode(jsonList), flush: true),
      );
      return true;
    } catch (e) {
      debugPrint('[SnPlayer] FolderIndexStore.save: $e');
      return false;
    }
  }

  static bool _areValidFolders(List<VideoFolder> folders) {
    final seen = <String>{};
    for (final folder in folders) {
      if (!VaultPath.isValidFolderId(folder.name) || !seen.add(folder.name)) {
        return false;
      }
    }
    return true;
  }

  static Future<List<VideoFolder>> _readIndex(File file) async {
    final type = await _typeOf(file.path);
    if (type == FileSystemEntityType.notFound) {
      return [];
    }
    if (type != FileSystemEntityType.file) {
      throw const FolderMetadataReadException('文件夹索引路径不是普通文件');
    }

    final List<int> bytes;
    try {
      bytes = await file.readAsBytes();
    } on FileSystemException catch (e) {
      if (await _typeOf(file.path) == FileSystemEntityType.notFound) {
        return [];
      }
      throw FolderMetadataReadException('读取文件夹索引失败', e);
    } catch (e) {
      throw FolderMetadataReadException('读取文件夹索引失败', e);
    }

    final dynamic decoded;
    try {
      decoded = json.decode(utf8.decode(bytes));
    } catch (e) {
      return _recoverCorrupt(file, '不是有效 UTF-8/JSON: $e');
    }
    if (decoded is! List) {
      return _recoverCorrupt(file, '顶层不是 JSON 数组');
    }

    final parsed = _parseFolders(decoded);
    if (parsed.hadInvalid) {
      final backup = await _copyBackup(file, 'invalid');
      debugPrint('[SnPlayer] FolderIndexStore.load: 忽略非法/重复条目，原索引备份为 $backup');
    }
    return parsed.folders;
  }

  static ({List<VideoFolder> folders, bool hadInvalid}) _parseFolders(
    List<dynamic> raw,
  ) {
    final folders = <VideoFolder>[];
    final seen = <String>{};
    var hadInvalid = false;
    for (final item in raw) {
      try {
        if (item is! Map<String, dynamic>) {
          throw const FormatException('条目不是对象');
        }
        final folder = VideoFolder.fromJson(item);
        if (!VaultPath.isValidFolderId(folder.name) || !seen.add(folder.name)) {
          throw const FormatException('文件夹 ID 非法或重复');
        }
        folders.add(folder);
      } catch (_) {
        hadInvalid = true;
      }
    }
    return (folders: folders, hadInvalid: hadInvalid);
  }

  static Future<List<VideoFolder>> _recoverCorrupt(
    File file,
    String reason,
  ) async {
    final backup = await _renameBackup(file);
    debugPrint('[SnPlayer] FolderIndexStore.load: 索引损坏（$reason），已备份为 $backup');
    return [];
  }

  static Future<String> _renameBackup(File file) async {
    final backupPath =
        '${file.path}.${DateTime.now().microsecondsSinceEpoch}.corrupt.bak';
    try {
      await file.rename(backupPath);
    } on FileSystemException catch (e) {
      if (await _typeOf(file.path) == FileSystemEntityType.notFound) {
        return backupPath;
      }
      throw FolderMetadataReadException('文件夹索引损坏且备份失败，拒绝覆盖原文件', e);
    }
    return backupPath;
  }

  static Future<String> _copyBackup(File file, String tag) async {
    final backupPath =
        '${file.path}.${DateTime.now().microsecondsSinceEpoch}.$tag.bak';
    try {
      await file.copy(backupPath);
      return backupPath;
    } catch (e) {
      throw FolderMetadataReadException('文件夹索引条目非法且备份失败', e);
    }
  }

  static Future<void> _migrateLegacyIfNeeded(File indexFile) async {
    if (await _typeOf(indexFile.path) != FileSystemEntityType.notFound) {
      return;
    }
    final legacy = File(await PathProviderService.getLegacyFoldersIndexFile());
    if (await _typeOf(legacy.path) != FileSystemEntityType.file) {
      return;
    }

    final List<VideoFolder> folders;
    try {
      final bytes = await legacy.readAsBytes();
      final dynamic decoded = json.decode(utf8.decode(bytes));
      folders = decoded is List
          ? _parseFolders(decoded).folders
          : const <VideoFolder>[];
    } on FileSystemException catch (e) {
      throw FolderMetadataReadException('读取旧文件夹索引失败', e);
    } catch (e) {
      // 旧索引内容损坏：仍迁移为空私有索引，原始文件随后进入私有备份区。
      debugPrint('[SnPlayer] FolderIndexStore: 旧索引损坏，迁移为空索引: $e');
      final saved = await save(const []);
      if (!saved) {
        throw FolderMetadataReadException('写入迁移后的文件夹索引失败', e);
      }
      await _verifyMigratedIndex(indexFile, const []);
      return;
    }
    if (!await save(folders)) {
      throw const FolderMetadataReadException('写入迁移后的文件夹索引失败');
    }
    await _verifyMigratedIndex(indexFile, folders);
  }

  static Future<void> _verifyMigratedIndex(
    File indexFile,
    List<VideoFolder> expected,
  ) async {
    final verified = await _readIndex(indexFile);
    final expectedNames = expected.map((f) => f.name).join('|');
    final actualNames = verified.map((f) => f.name).join('|');
    if (expectedNames != actualNames) {
      throw const FolderMetadataReadException('迁移后的文件夹索引校验失败');
    }
  }

  /// 把共享库根下旧索引及其损坏备份移到私有备份区后删除共享副本
  static Future<void> _quarantineLegacyArtifacts() async {
    try {
      if (await _typeOf(await PathProviderService.getFoldersIndexFile()) !=
          FileSystemEntityType.file) {
        return;
      }
      final vault = Directory(await PathProviderService.getVaultDir());
      if (!await vault.exists()) {
        return;
      }
      final support = await PathProviderService.getAppSupportDir();
      final backupDir = Directory(p.join(support, _legacyBackupDirName));
      await for (final entity in vault.list(followLinks: false)) {
        if (entity is! File) {
          continue;
        }
        final name = p.basename(entity.path);
        if (name != legacyFoldersJsonFileName &&
            !name.startsWith('$legacyFoldersJsonFileName.')) {
          continue;
        }
        await backupDir.create(recursive: true);
        var target = p.join(backupDir.path, name);
        if (await _typeOf(target) != FileSystemEntityType.notFound) {
          target = '$target.${DateTime.now().microsecondsSinceEpoch}';
        }
        try {
          await entity.copy(target);
          if (await File(target).length() != await entity.length()) {
            throw FileSystemException('备份长度不一致', target);
          }
          await entity.delete();
        } catch (e) {
          debugPrint(
              '[SnPlayer] FolderIndexStore: 迁移旧索引残留失败 ${entity.path}: $e');
        }
      }
    } catch (e) {
      debugPrint('[SnPlayer] FolderIndexStore: 清理旧索引残留失败: $e');
    }
  }

  static Future<FileSystemEntityType> _typeOf(String path) async {
    try {
      return await FileSystemEntity.type(path, followLinks: false);
    } catch (e) {
      throw FolderMetadataReadException('无法检查文件夹索引路径', e);
    }
  }
}
