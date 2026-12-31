// test/video_import_delete_source_test.dart — 导入可选删除源文件测试（默认保留、成功才删、受管目录保护）

import 'dart:io';

import 'package:flutter/services.dart';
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

  test('Android 缓存副本 + 原始 URI：删除真实源文件并清理缓存副本', () async {
    const channel = MethodChannel('com.snplayer.sn_player/file');
    final real = await sourceFile('android_source.mp4');
    final cacheCopyDir =
        Directory(p.join(paths.cacheRoot, 'file_picker', '1'));
    await cacheCopyDir.create(recursive: true);
    final cacheCopy = File(p.join(cacheCopyDir.path, 'android_source.mp4'));
    await cacheCopy.writeAsBytes(List<int>.filled(1024, 6));

    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'resolvePickedDocumentPath') {
        return real.path;
      }
      if (call.method == 'deletePickedSource') {
        real.deleteSync();
        return true;
      }
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    final result = await VideoImportService.importVideos(
      [cacheCopy.path],
      deleteSourceOnSuccess: true,
      sourceIdentifiers: {
        cacheCopy.path: 'content://com.android.externalstorage.documents/'
            'document/primary%3Asrc%2Fandroid_source.mp4',
      },
    );
    expect(result.success, 1);
    expect(result.deleted, 1);
    expect(result.deleteFailed, 0);
    expect(await real.exists(), isFalse, reason: '应删除设备上的真实源文件');
    expect(await cacheCopy.exists(), isFalse, reason: '应清理 picker 缓存副本');
    expect(calls, contains('resolvePickedDocumentPath'));
    expect(calls, contains('deletePickedSource'));
  });

  test('原始 URI 无法解析为本地路径时保留文件并计入删除失败', () async {
    const channel = MethodChannel('com.snplayer.sn_player/file');
    final cacheCopyDir =
        Directory(p.join(paths.cacheRoot, 'file_picker', '2'));
    await cacheCopyDir.create(recursive: true);
    final cacheCopy = File(p.join(cacheCopyDir.path, 'cloud.mp4'));
    await cacheCopy.writeAsBytes(List<int>.filled(1024, 4));

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => null);
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    final result = await VideoImportService.importVideos(
      [cacheCopy.path],
      deleteSourceOnSuccess: true,
      sourceIdentifiers: {
        cacheCopy.path: 'content://com.google.android.apps.docs.storage/'
            'document/abc',
      },
    );
    expect(result.success, 1);
    expect(result.deleted, 0);
    expect(result.deleteFailed, 1);
  });

  test('原生删除返回失败时保留缓存副本并计入删除失败', () async {
    const channel = MethodChannel('com.snplayer.sn_player/file');
    final real = await sourceFile('locked.mp4');
    final cacheCopyDir =
        Directory(p.join(paths.cacheRoot, 'file_picker', '3'));
    await cacheCopyDir.create(recursive: true);
    final cacheCopy = File(p.join(cacheCopyDir.path, 'locked.mp4'));
    await cacheCopy.writeAsBytes(List<int>.filled(1024, 2));

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'resolvePickedDocumentPath') {
        return real.path;
      }
      if (call.method == 'deletePickedSource') {
        return false;
      }
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    final result = await VideoImportService.importVideos(
      [cacheCopy.path],
      deleteSourceOnSuccess: true,
      sourceIdentifiers: {
        cacheCopy.path:
            'content://com.android.fileexplorer.documents/document/primary%3A'
                '%2Fstorage%2Femulated%2F0%2Fsrc%2Flocked.mp4',
      },
    );
    expect(result.success, 1);
    expect(result.deleted, 0);
    expect(result.deleteFailed, 1);
    expect(await real.exists(), isTrue);
  });
}
