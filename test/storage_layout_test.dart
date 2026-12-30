// test/storage_layout_test.dart — 本地存储布局测试（路径段校验、Download 推导、文件夹索引迁移、非法 ID 拒绝、单层扫描）

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sn_player/config/storage.dart';
import 'package:sn_player/models/video_folder.dart';
import 'package:sn_player/services/folder_coordinator.dart';
import 'package:sn_player/services/folder_metadata_service.dart';
import 'package:sn_player/services/output_path_coordinator.dart';
import 'package:sn_player/services/path_provider_service.dart';
import 'package:sn_player/services/storage_service.dart';
import 'package:sn_player/services/temp_file_sweeper.dart';
import 'package:sn_player/utils/vault_path.dart';

import 'support/temp_app_paths.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late TempAppPaths paths;

  setUpAll(() async {
    paths = await TempAppPaths.install();
  });

  tearDownAll(() async {
    await paths.uninstall();
  });

  setUp(() async {
    await paths.reset();
    OutputPathCoordinator.resetForTesting();
    FolderCoordinator.resetForTesting();
    StorageService.resetStartupSweepForTesting();
    ActiveTempRegistry.clear();
  });

  group('路径校验', () {
    test('文件夹 ID 只允许单个安全路径段', () {
      expect(VaultPath.isValidFolderId('folder_abc'), isTrue);
      expect(VaultPath.isValidFolderId('学习资料'), isTrue);
      for (final bad in [
        '',
        '.',
        '..',
        '../outside',
        'a/b',
        r'a\b',
        '.hidden',
        'snplayer_tmp_x',
        'name.',
        'a:b',
      ]) {
        expect(VaultPath.isValidFolderId(bad), isFalse, reason: bad);
      }
    });

    test('拼接拒绝路径穿越与多段文件名', () {
      final root = p.join(Directory.systemTemp.path, 'vault_root');
      expect(VaultPath.folderDir(root, null), root);
      expect(
        VaultPath.filePath(root, 'folder_ok', 'sn3_a.enc'),
        p.join(root, 'folder_ok', 'sn3_a.enc'),
      );
      expect(
        () => VaultPath.folderDir(root, '../outside'),
        throwsA(isA<InvalidVaultPathException>()),
      );
      expect(
        () => VaultPath.filePath(root, null, '../outside.enc'),
        throwsA(isA<InvalidVaultPathException>()),
      );
    });

    test('Download 只接受 Android/data/<包名>/files 结构，不猜路径', () {
      final ext = p.join(
        Directory.systemTemp.path,
        'Android',
        'data',
        'com.example.app',
        'files',
      );
      expect(
        PathProviderService.downloadDirFromExternalStorage(ext),
        p.join(Directory.systemTemp.path, 'Download'),
      );
      expect(
        () => PathProviderService.downloadDirFromExternalStorage(
          p.join(Directory.systemTemp.path, 'files'),
        ),
        throwsStateError,
      );
    });
  });

  group('文件夹索引迁移与边界', () {
    test('旧共享索引一次性迁入私有目录，原索引与损坏备份移出共享库', () async {
      const folderId = 'folder_legacy_1';
      await Directory(p.join(paths.lockDir, folderId)).create();
      final legacy = File(p.join(paths.lockDir, legacyFoldersJsonFileName));
      await legacy.writeAsString(json.encode([
        {
          'Name': folderId,
          'DisplayName': '旧文件夹',
          'Color': '#123456',
        },
      ]));
      final legacyBackup = File('${legacy.path}.1700000000000000.corrupt.bak');
      await legacyBackup.writeAsString('{bad');

      final folders = await FolderMetadataService.loadFolders();
      expect(folders, hasLength(1));
      expect(folders.single.name, folderId);
      expect(folders.single.displayName, '旧文件夹');

      final privateIndex = File(p.join(paths.supportDir, foldersJsonFileName));
      expect(await privateIndex.exists(), isTrue);
      expect(await legacy.exists(), isFalse);
      expect(await legacyBackup.exists(), isFalse);
      final legacyDir =
          Directory(p.join(paths.supportDir, 'folder_index_legacy'));
      final moved = legacyDir
          .listSync()
          .whereType<File>()
          .map((f) => p.basename(f.path))
          .toSet();
      expect(moved.contains(legacyFoldersJsonFileName), isTrue);
      expect(moved.any((name) => name.contains('.corrupt.bak')), isTrue);
    });

    test('私有索引存在时不被重新出现的旧索引覆盖，旧文件仍被清理', () async {
      final privateIndex = File(p.join(paths.supportDir, foldersJsonFileName));
      await privateIndex.writeAsString(json.encode([
        {'Name': 'folder_private', 'DisplayName': '私有', 'Color': '#111111'},
      ]));
      final legacy = File(p.join(paths.lockDir, legacyFoldersJsonFileName));
      await legacy.writeAsString(json.encode([
        {'Name': 'folder_stale', 'DisplayName': '旧', 'Color': '#222222'},
      ]));

      final folders = await FolderMetadataService.loadFolders();
      expect(folders.map((f) => f.name), ['folder_private']);
      expect(await legacy.exists(), isFalse);
      expect(
        (await privateIndex.readAsString()).contains('folder_private'),
        isTrue,
      );
    });

    test('私有索引中的非法物理名被跳过并备份原文件', () async {
      final privateIndex = File(p.join(paths.supportDir, foldersJsonFileName));
      await privateIndex.writeAsString(json.encode([
        {'Name': '../escape', 'DisplayName': '非法', 'Color': '#111111'},
        {'Name': 'folder_ok', 'DisplayName': '正常', 'Color': '#222222'},
        {'Name': 'folder_ok', 'DisplayName': '重复', 'Color': '#333333'},
      ]));

      final folders = await FolderMetadataService.loadFolders();
      expect(folders.map((f) => f.name), ['folder_ok']);
      final backups = Directory(paths.supportDir)
          .listSync()
          .whereType<File>()
          .where((f) => p.basename(f.path).contains('.invalid.bak'))
          .toList();
      expect(backups, hasLength(1));
    });

    test('非法文件夹 ID 不能删除库外目录，也不能用于写入或输出路径', () async {
      final outside = Directory(p.join(paths.root.path, 'outside'));
      await outside.create();
      expect(
        await FolderMetadataService.deleteFolder('../outside'),
        DeleteFolderResult.saveFailed,
      );
      expect(await outside.exists(), isTrue);
      await expectLater(
        FolderCoordinator.acquireWriteLease('../outside'),
        throwsA(isA<FolderUnavailableException>()),
      );
      await expectLater(
        StorageService.buildEncPath('../outside', 'sn3_a.enc'),
        throwsA(isA<InvalidVaultPathException>()),
      );
    });
  });

  test('扫描/统计只认加密库根与直属文件夹，不进入嵌套目录', () async {
    await File(p.join(paths.lockDir, 'sn3_root.enc')).writeAsBytes([1]);
    final folder = Directory(p.join(paths.lockDir, 'folder_flat'));
    await folder.create();
    await File(p.join(folder.path, 'sn3_direct.enc')).writeAsBytes([2, 3]);
    final nested = Directory(p.join(folder.path, 'nested'));
    await nested.create();
    await File(p.join(nested.path, 'sn3_nested.enc')).writeAsBytes([4]);

    final stats = await StorageService.getStorageStats();
    expect(stats.encCount, 2);
    expect(stats.encSize, 3);
  });
}
