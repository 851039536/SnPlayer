// test/folder_coordinator_test.dart — 文件夹协调/一致性测试（写入租约阻断删除、删除独占移交、移动/导入/工具提交持有租约、失败回滚、孤儿清理、启动清扫一次）

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sn_player/config/crypto.dart';
import 'package:sn_player/config/storage.dart';
import 'package:sn_player/models/video_folder.dart';
import 'package:sn_player/models/video_item.dart';
import 'package:sn_player/services/folder_coordinator.dart';
import 'package:sn_player/services/folder_metadata_service.dart';
import 'package:sn_player/services/output_path_coordinator.dart';
import 'package:sn_player/services/storage_service.dart';
import 'package:sn_player/services/temp_file_sweeper.dart';
import 'package:sn_player/services/v3_access_cache.dart';
import 'package:sn_player/services/v3_output_writer.dart';
import 'package:sn_player/services/video_tool_output.dart';
import 'package:sn_player/utils/temp_file_names.dart';

import 'support/temp_app_paths.dart';

VideoItem _video(
  String id, {
  required String encPath,
  String? folderName,
}) {
  return VideoItem(
    id: id,
    encPath: encPath,
    displayName: '$id.mp4',
    folderName: folderName,
    fileSize: 10,
    encryptedAt: DateTime(2026, 1, 1),
    mediaExtension: 'mp4',
  );
}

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
    V3AccessCache.clear();
    ActiveTempRegistry.clear();
    FolderMetadataService.debugBeforePhysicalRecheck = null;
    FolderMetadataService.debugBeforeFolderDelete = null;
  });

  tearDown(() {
    FolderMetadataService.debugBeforePhysicalRecheck = null;
    FolderMetadataService.debugBeforeFolderDelete = null;
    OutputPathCoordinator.resetForTesting();
    FolderCoordinator.resetForTesting();
    V3AccessCache.clear();
    ActiveTempRegistry.clear();
  });

  Future<VideoFolder> createFolder(String displayName) async {
    final folder = await FolderMetadataService.createFolder(
      displayName,
      '#6750A4',
    );
    expect(folder, isNotNull);
    return folder!;
  }

  group('FolderCoordinator', () {
    test('活动写入租约使删除立即返回 null（不等待长操作），释放后可删除', () async {
      await Directory(p.join(paths.lockDir, 'f1')).create(recursive: true);

      final write1 = await FolderCoordinator.acquireWriteLease('f1');
      final write2 = await FolderCoordinator.acquireWriteLease('f1');
      expect(FolderCoordinator.activeWriteCount('f1'), 2);
      expect(write1.folderName, 'f1');

      final deleteWhileWriting = await FolderCoordinator.tryAcquireDeleteLease('f1')
          .timeout(const Duration(milliseconds: 300));
      expect(deleteWhileWriting, isNull, reason: '有活动写入必须立即拒绝删除');

      write1.release();
      write1.release(); // 幂等
      expect(FolderCoordinator.activeWriteCount('f1'), 1);

      write2.release();
      expect(FolderCoordinator.activeWriteCount('f1'), 0);

      final deleteLease = await FolderCoordinator.tryAcquireDeleteLease('f1');
      expect(deleteLease, isNotNull);
      expect(FolderCoordinator.isDeleting('f1'), isTrue);
      deleteLease!.release();
      expect(FolderCoordinator.isDeleting('f1'), isFalse);
    });

    test('删除独占期间新的写入等待；删除完成后目录消失则写入抛 FolderUnavailableException', () async {
      final dir = Directory(p.join(paths.lockDir, 'f2'));
      await dir.create(recursive: true);

      final delete1 = await FolderCoordinator.tryAcquireDeleteLease('f2');
      expect(delete1, isNotNull);
      final delete2Future = FolderCoordinator.tryAcquireDeleteLease('f2');
      final writeFuture = FolderCoordinator.acquireWriteLease('f2');
      final writeExpectation = expectLater(
        writeFuture,
        throwsA(isA<FolderUnavailableException>()),
      );

      await Future<void>.delayed(Duration.zero);
      expect(FolderCoordinator.activeWriteCount('f2'), 0);

      // 删除 1 释放 → 独占权移交给删除 2（写入仍需等待）
      delete1!.release();
      final delete2 = await delete2Future;
      expect(delete2, isNotNull);

      // 删除 2 完成：目录被移除后释放，写入重新校验发现目录不存在
      await dir.delete();
      delete2!.release();

      await writeExpectation;
      expect(FolderCoordinator.activeWriteCount('f2'), 0);
      expect(await dir.exists(), isFalse);
    });

    test('删除完成但目录仍存在时，等待中的写入继续成功', () async {
      await Directory(p.join(paths.lockDir, 'f3')).create(recursive: true);
      final deleteLease = await FolderCoordinator.tryAcquireDeleteLease('f3');
      final writeFuture = FolderCoordinator.acquireWriteLease('f3');

      await Future<void>.delayed(Duration.zero);
      deleteLease!.release();
      final writeLease = await writeFuture;
      expect(writeLease.isActive, isTrue);
      expect(FolderCoordinator.activeWriteCount('f3'), 1);
      writeLease.release();
    });

    test('目标目录不存在时获取写入租约立即失败，不创建目录', () async {
      await expectLater(
        FolderCoordinator.acquireWriteLease('missing'),
        throwsA(isA<FolderUnavailableException>()),
      );
      expect(FolderCoordinator.activeWriteCount('missing'), 0);
      expect(Directory(p.join(paths.lockDir, 'missing')).existsSync(), isFalse);
    });
  });

  group('StorageService.moveVideo', () {
    test('移动成功：不覆盖、使用路径预留、更新模型、租约/预留全部释放', () async {
      final folderDir = Directory(p.join(paths.lockDir, 'folder_a'));
      await folderDir.create(recursive: true);
      final source = File(p.join(paths.lockDir, 'sn3_move.enc'));
      await source.writeAsBytes([1, 2, 3, 4]);
      final video = _video('move', encPath: source.path);

      final success = await StorageService.moveVideo(video, 'folder_a');

      expect(success, isTrue);
      expect(video.folderName, 'folder_a');
      expect(
        p.equals(video.encPath, p.join(folderDir.path, 'sn3_move.enc')),
        isTrue,
      );
      expect(await source.exists(), isFalse);
      expect(
        await File(video.encPath).readAsBytes(),
        [1, 2, 3, 4],
      );
      expect(OutputPathCoordinator.reservedCount, 0);
      expect(FolderCoordinator.activeWriteCount('folder_a'), 0);
      expect(
        await Directory(paths.lockDir)
            .list()
            .where((e) => e is File && TempFileNames.isTempName(p.basename(e.path)))
            .isEmpty,
        isTrue,
      );

      // 同文件夹再移动：视为成功且不改变文件
      expect(await StorageService.moveVideo(video, 'folder_a'), isTrue);
      expect(await File(video.encPath).exists(), isTrue);
    });

    test('目标文件夹不存在：移动失败、不隐式创建目录、源文件保持不变', () async {
      final source = File(p.join(paths.lockDir, 'sn3_missing.enc'));
      await source.writeAsBytes([7, 8]);
      final video = _video('missing', encPath: source.path);

      final success = await StorageService.moveVideo(video, 'no_such_folder');

      expect(success, isFalse);
      expect(await source.exists(), isTrue);
      expect(Directory(p.join(paths.lockDir, 'no_such_folder')).existsSync(), isFalse);
      expect(video.encPath, source.path);
      expect(video.folderName, isNull);
      expect(OutputPathCoordinator.reservedCount, 0);
    });

    test('目标已存在同名文件：拒绝覆盖、源与目标均保持不变', () async {
      final folderDir = Directory(p.join(paths.lockDir, 'folder_b'));
      await folderDir.create(recursive: true);
      final source = File(p.join(paths.lockDir, 'sn3_conflict.enc'));
      final target = File(p.join(folderDir.path, 'sn3_conflict.enc'));
      await source.writeAsBytes([1, 1, 1]);
      await target.writeAsBytes([9, 9, 9]);
      final video = _video('conflict', encPath: source.path);

      final success = await StorageService.moveVideo(video, 'folder_b');

      expect(success, isFalse);
      expect(await source.readAsBytes(), [1, 1, 1]);
      expect(await target.readAsBytes(), [9, 9, 9]);
      expect(video.encPath, source.path);
      expect(OutputPathCoordinator.reservedCount, 0);
      expect(FolderCoordinator.activeWriteCount('folder_b'), 0);
    });
  });

  group('FolderMetadataService 删除一致性', () {
    test('空文件夹正常删除（元数据与物理目录），非空文件夹拒绝且不动元数据', () async {
      final empty = await createFolder('空文件夹');
      expect(
        await FolderMetadataService.deleteFolder(empty.name),
        DeleteFolderResult.success,
      );
      expect(Directory(p.join(paths.lockDir, empty.name)).existsSync(), isFalse);
      expect(
        (await FolderMetadataService.loadFolders()).any((f) => f.name == empty.name),
        isFalse,
      );

      final nonEmpty = await createFolder('非空文件夹');
      final file = File(p.join(paths.lockDir, nonEmpty.name, 'video.enc'));
      await file.writeAsBytes([1, 2, 3]);

      expect(
        await FolderMetadataService.deleteFolder(nonEmpty.name),
        DeleteFolderResult.notEmpty,
      );
      expect(await file.exists(), isTrue);
      expect(
        (await FolderMetadataService.loadFolders())
            .any((f) => f.name == nonEmpty.name),
        isTrue,
        reason: '非空拒删不得移除元数据',
      );

      // 清空内容后可正常删除
      await file.delete();
      expect(
        await FolderMetadataService.deleteFolder(nonEmpty.name),
        DeleteFolderResult.success,
      );
      expect(Directory(p.join(paths.lockDir, nonEmpty.name)).existsSync(), isFalse);
    });

    test('活动写入租约存在时删除立即返回 notEmpty，不阻塞；释放后可删除', () async {
      final folder = await createFolder('写入中');
      final lease = await FolderCoordinator.acquireWriteLease(folder.name);

      final result = await FolderMetadataService.deleteFolder(folder.name)
          .timeout(const Duration(milliseconds: 300));

      expect(result, DeleteFolderResult.notEmpty);
      expect(Directory(p.join(paths.lockDir, folder.name)).existsSync(), isTrue);
      expect(
        (await FolderMetadataService.loadFolders())
            .any((f) => f.name == folder.name),
        isTrue,
      );

      lease.release();
      expect(
        await FolderMetadataService.deleteFolder(folder.name),
        DeleteFolderResult.success,
      );
    });

    test('物理复检阶段出现新文件：回滚元数据并返回 notEmpty（不报告成功）', () async {
      final folder = await createFolder('并发写入');
      FolderMetadataService.debugBeforePhysicalRecheck = (dir) async {
        await File(p.join(dir.path, 'race.bin')).writeAsString('late');
      };

      final result = await FolderMetadataService.deleteFolder(folder.name);

      expect(result, DeleteFolderResult.notEmpty);
      expect(
        await File(p.join(paths.lockDir, folder.name, 'race.bin')).exists(),
        isTrue,
      );
      expect(
        (await FolderMetadataService.loadFolders())
            .any((f) => f.name == folder.name),
        isTrue,
        reason: '删除失败必须回滚元数据',
      );
    });

    test('物理目录删除失败：回滚元数据并返回失败（不报告成功）', () async {
      final folder = await createFolder('删除失败');
      FolderMetadataService.debugBeforeFolderDelete = (dir) async {
        await File(p.join(dir.path, 'blocker.bin')).writeAsString('x');
      };

      final result = await FolderMetadataService.deleteFolder(folder.name);

      expect(result, DeleteFolderResult.saveFailed);
      expect(result, isNot(DeleteFolderResult.success));
      expect(await Directory(p.join(paths.lockDir, folder.name)).exists(), isTrue);
      expect(
        (await FolderMetadataService.loadFolders())
            .any((f) => f.name == folder.name),
        isTrue,
        reason: '物理删除失败必须回滚元数据',
      );
    });

    test('物理删除失败且元数据回滚也失败：仍返回失败（绝不报告成功）', () async {
      final folder = await createFolder('回滚失败');
      final foldersJson = File(p.join(paths.lockDir, foldersJsonFileName));
      FolderMetadataService.debugBeforePhysicalRecheck = (dir) async {
        // 模拟并发写入使复检失败，同时破坏元数据文件使回滚落盘失败
        await File(p.join(dir.path, 'race.bin')).writeAsString('late');
        if (await foldersJson.exists()) {
          await foldersJson.delete();
        }
        await Directory(foldersJson.path).create();
      };

      final result = await FolderMetadataService.deleteFolder(folder.name);

      expect(result, DeleteFolderResult.saveFailed);
      expect(result, isNot(DeleteFolderResult.success));
      expect(await Directory(p.join(paths.lockDir, folder.name)).exists(), isTrue);
    });

    test('删除/创建元数据瞬态读取失败：不覆盖磁盘、不遗留在建的孤儿目录', () async {
      // 用同名目录制造 readAsBytes 瞬态 IO 失败（存在但不可读为文件）
      final foldersJsonPath = p.join(paths.lockDir, foldersJsonFileName);
      await Directory(foldersJsonPath).create();

      await expectLater(
        FolderMetadataService.loadFolders(),
        throwsA(isA<FolderMetadataReadException>()),
      );

      final created = await FolderMetadataService.createFolder('瞬态失败', '#111111');
      expect(created, isNull);
      // 创建后读取元数据失败，必须回滚刚创建的空文件夹
      final dirs = Directory(paths.lockDir)
          .listSync()
          .whereType<Directory>()
          .map((d) => p.basename(d.path))
          .where((name) => name != foldersJsonFileName)
          .toList();
      expect(dirs, isEmpty, reason: 'createFolder 失败不得残留孤儿目录');

      // 物理空目录存在但元数据不可读：删除必须失败且不删除物理目录
      final existing = Directory(p.join(paths.lockDir, 'existing_empty'));
      await existing.create();
      expect(
        await FolderMetadataService.deleteFolder('existing_empty'),
        DeleteFolderResult.saveFailed,
      );
      expect(await existing.exists(), isTrue);
      expect(FolderCoordinator.activeWriteCount('existing_empty'), 0);
    });

    test('损坏的 .folders.json 备份为唯一 corrupt.bak 后以空表继续', () async {
      final foldersJson = File(p.join(paths.lockDir, foldersJsonFileName));
      await foldersJson.writeAsString('{not valid json');

      expect(await FolderMetadataService.loadFolders(), isEmpty);
      expect(await foldersJson.exists(), isFalse, reason: '损坏文件应被移走备份');
      final backups = Directory(paths.lockDir)
          .listSync()
          .whereType<File>()
          .where((f) => p.basename(f.path).contains('.corrupt.bak'))
          .toList();
      expect(backups.length, 1);
      expect(await backups.single.readAsString(), '{not valid json');
    });
  });

  group('V3OutputWriter / 视频工具文件夹写入租约', () {
    test('allocateInFolder 持有文件夹租约直到 release/commit，期间删除返回 notEmpty', () async {
      final folder = await createFolder('导入目标');

      final lease = await V3OutputWriter.allocateInFolder(folder.name);
      expect(lease.folderLease, isNotNull);
      expect(lease.folderLease!.isActive, isTrue);
      expect(FolderCoordinator.activeWriteCount(folder.name), 1);

      final deleteWhileAllocating = await FolderMetadataService.deleteFolder(
        folder.name,
      ).timeout(const Duration(milliseconds: 300));
      expect(deleteWhileAllocating, DeleteFolderResult.notEmpty);
      expect(
        Directory(p.join(paths.lockDir, folder.name)).existsSync(),
        isTrue,
      );

      lease.release();
      expect(lease.folderLease!.isActive, isFalse);
      expect(lease.isActive, isFalse);
      expect(FolderCoordinator.activeWriteCount(folder.name), 0);
      expect(OutputPathCoordinator.reservedCount, 0);

      expect(
        await FolderMetadataService.deleteFolder(folder.name),
        DeleteFolderResult.success,
      );
    });

    test('createInFolder 成功提交后释放文件夹租约与预留，输出保留', () async {
      final folder = await createFolder('导入成功');
      final plain = File(p.join(paths.unlockDir, 'plain.mp4'));
      await plain.writeAsBytes([1, 2, 3, 4, 5]);

      final identity = await V3OutputWriter.createInFolder(
        folderName: folder.name,
        plainPath: plain.path,
        displayName: 'plain.mp4',
        password: defaultPassword,
        mediaExtension: 'mp4',
      );

      expect(
        p.equals(
          identity.encPath,
          p.join(paths.lockDir, folder.name, p.basename(identity.encPath)),
        ),
        isTrue,
      );
      expect(await File(identity.encPath).exists(), isTrue);
      expect(FolderCoordinator.activeWriteCount(folder.name), 0);
      expect(OutputPathCoordinator.reservedCount, 0);
      // 输出文件存在 → 非空目录不能删除
      expect(
        await FolderMetadataService.deleteFolder(folder.name),
        DeleteFolderResult.notEmpty,
      );
    });

    test('createInFolder 加密失败：释放文件夹租约/预留并清理临时件', () async {
      final folder = await createFolder('导入失败');
      final missingPlain = p.join(paths.unlockDir, 'missing-input.mp4');

      await expectLater(
        V3OutputWriter.createInFolder(
          folderName: folder.name,
          plainPath: missingPlain,
          displayName: 'missing.mp4',
          password: defaultPassword,
        ),
        throwsA(isA<FileSystemException>()),
      );

      expect(FolderCoordinator.activeWriteCount(folder.name), 0);
      expect(OutputPathCoordinator.reservedCount, 0);
      final leftovers = Directory(p.join(paths.lockDir, folder.name))
          .listSync()
          .where((e) => e is File && TempFileNames.isTempName(p.basename(e.path)))
          .toList();
      expect(leftovers, isEmpty);
      expect(
        await FolderMetadataService.deleteFolder(folder.name),
        DeleteFolderResult.success,
      );
    });

    test('目标文件夹已被删除：导入分配抛 FolderUnavailableException 且不重建目录', () async {
      final folder = await createFolder('已被删除');
      expect(
        await FolderMetadataService.deleteFolder(folder.name),
        DeleteFolderResult.success,
      );
      final plain = File(p.join(paths.unlockDir, 'plain.mp4'));
      await plain.writeAsBytes([1, 2, 3]);

      await expectLater(
        V3OutputWriter.createInFolder(
          folderName: folder.name,
          plainPath: plain.path,
          displayName: 'plain.mp4',
          password: defaultPassword,
        ),
        throwsA(isA<FolderUnavailableException>()),
      );

      expect(Directory(p.join(paths.lockDir, folder.name)).existsSync(), isFalse);
      expect(FolderCoordinator.activeWriteCount(folder.name), 0);
      expect(OutputPathCoordinator.reservedCount, 0);
    });

    test('视频工具 pickOutput 持有租约；releaseOutput 同时释放路径预留与文件夹租约', () async {
      final folder = await createFolder('工具目标');
      final source = _video(
        'tool_src',
        encPath: p.join(paths.lockDir, 'sn3_tool_src.enc'),
        folderName: folder.name,
      );

      final output = await VideoToolOutputService.pickOutput(source);
      expect(output.hasActiveReservation, isTrue);
      expect(output.folderLease?.isActive, isTrue);
      expect(FolderCoordinator.activeWriteCount(folder.name), 1);

      final during = await FolderMetadataService.deleteFolder(folder.name)
          .timeout(const Duration(milliseconds: 300));
      expect(during, DeleteFolderResult.notEmpty);

      VideoToolOutputService.releaseOutput(output);
      expect(output.hasActiveReservation, isFalse);
      expect(output.folderLease?.isActive, isFalse);
      expect(FolderCoordinator.activeWriteCount(folder.name), 0);
      expect(OutputPathCoordinator.reservedCount, 0);

      expect(
        await FolderMetadataService.deleteFolder(folder.name),
        DeleteFolderResult.success,
      );
    });

    test('视频工具 saveEncrypted 成功/失败均在 finally 释放路径预留与文件夹租约', () async {
      final folder = await createFolder('工具保存');
      final source = _video(
        'tool_src2',
        encPath: p.join(paths.lockDir, 'sn3_tool_src2.enc'),
        folderName: folder.name,
      );
      final plain = File(p.join(paths.unlockDir, 'tool_out.mp4'));
      await plain.writeAsBytes([9, 8, 7, 6]);

      // 失败路径：明文不存在
      final failing = await VideoToolOutputService.pickOutput(source);
      await expectLater(
        VideoToolOutputService.saveEncrypted(
          plainPath: p.join(paths.unlockDir, 'missing.mp4'),
          output: failing,
          displayName: 'tool_裁剪.mp4',
          password: defaultPassword,
        ),
        throwsA(isA<FileSystemException>()),
      );
      expect(failing.hasActiveReservation, isFalse);
      expect(failing.folderLease?.isActive, isFalse);
      expect(FolderCoordinator.activeWriteCount(folder.name), 0);
      expect(OutputPathCoordinator.reservedCount, 0);

      // 成功路径：提交输出后释放两类租约
      final output = await VideoToolOutputService.pickOutput(source);
      await VideoToolOutputService.saveEncrypted(
        plainPath: plain.path,
        output: output,
        displayName: 'tool_裁剪.mp4',
        password: defaultPassword,
      );
      expect(output.hasActiveReservation, isFalse);
      expect(output.folderLease?.isActive, isFalse);
      expect(FolderCoordinator.activeWriteCount(folder.name), 0);
      expect(OutputPathCoordinator.reservedCount, 0);
      expect(await File(output.encPath).exists(), isTrue);
      // 调用方 finally 再调 releaseOutput 也安全
      VideoToolOutputService.releaseOutput(output);
      expect(
        await FolderMetadataService.deleteFolder(folder.name),
        DeleteFolderResult.notEmpty,
      );
    });
  });

  group('孤儿清理与启动清扫', () {
    test('按存活 id 清理孤儿缩略图与元信息；shouldContinue=false 时全部保留', () async {
      final metadataFile = File(
        p.join(paths.supportDir, videoMetadataJsonFileName),
      );
      await metadataFile.writeAsString(jsonEncode({
        'live': {'d': 1000, 'w': 320, 'h': 180},
        'orphan1': {'d': 2000, 'w': 320, 'h': 180},
        'orphan2': {'d': 3000, 'w': 320, 'h': 180},
      }));
      Future<File> thumb(String id) async {
        final file = File(p.join(paths.thumbCacheDir, '$id.jpg'));
        await file.writeAsBytes([0xFF, 0xD8, 0xFF, 0xD9]);
        return file;
      }

      final live = await thumb('live');
      final orphan1 = await thumb('orphan1');
      final orphan2 = await thumb('orphan2');
      final staging = File(
        TempFileNames.thumbnailStaging(paths.thumbCacheDir, 'orphan1'),
      );
      await staging.writeAsBytes([1, 2, 3]);

      final skipped = await StorageService.cleanupOrphanCaches(
        {'live'},
        shouldContinue: () => false,
      );
      expect(skipped.thumbs, 0);
      expect(skipped.metadata, 0);
      expect(await orphan1.exists(), isTrue);
      expect(await orphan2.exists(), isTrue);

      final cleaned = await StorageService.cleanupOrphanCaches({'live'});
      expect(cleaned.thumbs, 2);
      expect(cleaned.metadata, 2);
      expect(await live.exists(), isTrue);
      expect(await orphan1.exists(), isFalse);
      expect(await orphan2.exists(), isFalse);
      expect(await staging.exists(), isTrue, reason: '临时件不按孤儿缩略图清理');
      final remaining =
          jsonDecode(await metadataFile.readAsString()) as Map<String, dynamic>;
      expect(remaining.keys, ['live']);
    });

    test('LockVideo 根目录不存在时不做孤儿清理', () async {
      await Directory(paths.lockDir).delete(recursive: true);
      final orphan = File(p.join(paths.thumbCacheDir, 'orphan.jpg'));
      await orphan.writeAsBytes([0xFF, 0xD8, 0xFF, 0xD9]);

      final result = await StorageService.cleanupOrphanCaches(<String>{});

      expect(result.thumbs, 0);
      expect(result.metadata, 0);
      expect(await orphan.exists(), isTrue);
    });

    test('启动临时件清扫进程内只执行一次：后续 initDirectories 不重复清扫', () async {
      final temp1Path = TempFileNames.thumbnailStaging(
        paths.thumbCacheDir,
        'one',
      );
      await File(temp1Path).writeAsBytes([1]);

      await StorageService.initDirectories();
      expect(await File(temp1Path).exists(), isFalse, reason: '首次启动应清扫临时件');

      final temp2Path = TempFileNames.thumbnailStaging(
        paths.thumbCacheDir,
        'two',
      );
      await File(temp2Path).writeAsBytes([2]);
      await StorageService.initDirectories();
      expect(
        await File(temp2Path).exists(),
        isTrue,
        reason: '进程内后续刷新不得再次清扫，避免误删在途临时件',
      );

      StorageService.resetStartupSweepForTesting();
      await StorageService.initDirectories();
      expect(await File(temp2Path).exists(), isFalse);
    });
  });
}
