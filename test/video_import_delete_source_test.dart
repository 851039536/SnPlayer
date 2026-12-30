// test/video_import_delete_source_test.dart — 导入可选删除源文件测试（默认保留、成功才删、受管目录保护）

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sn_player/services/folder_coordinator.dart';
import 'package:sn_player/services/output_path_coordinator.dart';
import 'package:sn_player/services/storage_service.dart';
import 'package:sn_player/services/video_import_service.dart';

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
  });

  Future<File> sourceFile(String name) async {
    final dir = Directory(p.join(paths.root.path, 'src'));
    await dir.create(recursive: true);
    final file = File(p.join(dir.path, name));
    await file.writeAsBytes(List<int>.filled(4096, 7));
    return file;
  }

  test('默认不删除源文件：导入成功仍保留源文件', () async {
    final src = await sourceFile('keep.mp4');
    final result = await VideoImportService.importVideos([src.path]);
    expect(result.success, 1);
    expect(result.failed, 0);
    expect(result.deleted, 0);
    expect(result.deleteFailed, 0);
    expect(await src.exists(), isTrue);
  });

  test('勾选删除且导入成功：源文件被删除并生成加密文件', () async {
    final src = await sourceFile('remove.mp4');
    final result = await VideoImportService.importVideos(
      [src.path],
      deleteSourceOnSuccess: true,
    );
    expect(result.success, 1);
    expect(result.failed, 0);
    expect(result.deleted, 1);
    expect(result.deleteFailed, 0);
    expect(await src.exists(), isFalse);
    final encFiles = Directory(paths.lockDir)
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.enc'))
        .toList();
    expect(encFiles.length, 1);
  });

  test('导入失败不删除源文件，也不计入删除数', () async {
    final missing = p.join(paths.root.path, 'src', 'missing.mp4');
    final result = await VideoImportService.importVideos(
      [missing],
      deleteSourceOnSuccess: true,
    );
    expect(result.success, 0);
    expect(result.failed, 1);
    expect(result.deleted, 0);
    expect(result.deleteFailed, 0);
    expect(File(missing).existsSync(), isFalse);
  });

  test('混合批量：成功项删除源文件、失败项保留源文件', () async {
    final ok = await sourceFile('ok.mp4');
    final missing = p.join(paths.root.path, 'src', 'bad.mp4');
    final result = await VideoImportService.importVideos(
      [ok.path, missing],
      deleteSourceOnSuccess: true,
    );
    expect(result.success, 1);
    expect(result.failed, 1);
    expect(result.deleted, 1);
    expect(await ok.exists(), isFalse);
  });

  test('源文件位于受管目录（加密库/缓存）时拒绝删除并计入删除失败', () async {
    final managed = File(p.join(paths.lockDir, 'inside.mp4'));
    await managed.writeAsBytes(List<int>.filled(1024, 3));
    final result = await VideoImportService.importVideos(
      [managed.path],
      deleteSourceOnSuccess: true,
    );
    expect(result.success, 1);
    expect(result.deleted, 0);
    expect(result.deleteFailed, 1);
    expect(await managed.exists(), isTrue, reason: '受管目录内的文件不得被导入删除');
  });

  test('源文件位于缓存目录时同样拒绝删除', () async {
    final cached = File(p.join(paths.playCacheDir, 'cached.mp4'));
    await cached.writeAsBytes(List<int>.filled(1024, 5));
    final result = await VideoImportService.importVideos(
      [cached.path],
      deleteSourceOnSuccess: true,
    );
    expect(result.success, 1);
    expect(result.deleted, 0);
    expect(result.deleteFailed, 1);
    expect(await cached.exists(), isTrue);
  });
}
