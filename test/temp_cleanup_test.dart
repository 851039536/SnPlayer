// test/temp_cleanup_test.dart — 启动临时件严格清扫（新/旧命名、普通文件与在途标记保护、原子写失败清理）

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sn_player/services/atomic_file_writer.dart';
import 'package:sn_player/services/temp_file_sweeper.dart';
import 'package:sn_player/utils/temp_file_names.dart';

void main() {
  late Directory root;
  late String lockDir;
  late String unlockDir;
  late String playCacheDir;
  late String thumbCacheDir;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('sn_temp_cleanup_');
    lockDir = p.join(root.path, 'LockVideo');
    unlockDir = p.join(root.path, 'UnLockVideo');
    playCacheDir = p.join(root.path, 'play_cache');
    thumbCacheDir = p.join(root.path, 'thumb_cache');
    ActiveTempRegistry.clear();
  });

  tearDown(() async {
    ActiveTempRegistry.clear();
    try {
      await root.delete(recursive: true);
    } catch (_) {
      // 忽略清理失败
    }
  });

  Future<String> writeFile(String fullPath, {String content = 'x'}) async {
    final file = File(fullPath);
    await file.parent.create(recursive: true);
    await file.writeAsString(content, flush: true);
    return fullPath;
  }

  test('严格清扫新/旧临时件（含嵌套文件夹），绝不误删普通文件', () async {
    final tempPaths = <String>[];
    final ordinaryPaths = <String>[];

    Future<void> addTemp(String path) async {
      await writeFile(path);
      tempPaths.add(path);
    }

    Future<void> addOrdinary(String path, {String content = 'keep'}) async {
      await writeFile(path, content: content);
      ordinaryPaths.add(path);
    }

    // --- 旧命名临时件 ---
    await addTemp(p.join(lockDir, 'sn3_0123456789abcdef0123456789abcdef.enc.1700000000000000.tmp'));
    await addTemp(p.join(lockDir, '.folders.json.1700000000000000.tmp'));
    await addTemp(p.join(lockDir, 'folder_1', 'sn3_abcdef0123456789abcdef0123456789.enc.1700000000000000.tmp'));
    await addTemp(p.join(unlockDir, '导出的视频.mp4.1700000000000000.tmp'));
    await addTemp(p.join(playCacheDir, 'play_x.mp4.1700000000000000.decrypting.tmp'));
    await addTemp(p.join(playCacheDir, 'vtool_out_1700000000000000.mp4'));
    await addTemp(p.join(playCacheDir, 'vtool_src_v1_1700000000000000.mov'));
    await addTemp(p.join(playCacheDir, 'thumbgen_v1.mp4'));
    await addTemp(p.join(playCacheDir, 'thumb_partial_v1.1700000000000000.mp4'));
    await addTemp(p.join(playCacheDir, 'out.mp4.chunk_0.tmp'));

    // --- 新命名临时件（TempFileNames 构造） ---
    await addTemp(TempFileNames.stagingSibling(p.join(lockDir, 'sn3_new.enc')));
    await addTemp(TempFileNames.stagingSibling(p.join(unlockDir, '导出.mp4')));
    await addTemp(TempFileNames.decrypting(p.join(playCacheDir, 'play_y.mp4')));
    await addTemp(TempFileNames.chunk(p.join(playCacheDir, 'out.mp4'), 0));
    await addTemp(TempFileNames.videoToolOutput(playCacheDir));
    await addTemp(TempFileNames.videoToolSource(playCacheDir, 'v9', 'mp4'));
    await addTemp(TempFileNames.thumbGen(playCacheDir, 'v9'));
    await addTemp(TempFileNames.thumbPartial(playCacheDir, 'v9'));
    await addTemp(TempFileNames.thumbnailStaging(thumbCacheDir, 'v9'));

    // --- 普通文件/正式产物：绝不能被清扫 ---
    await addOrdinary(p.join(lockDir, 'sn3_0123456789abcdef0123456789abcdef.enc'), content: 'enc');
    await addOrdinary(p.join(lockDir, '.folders.json'), content: '[]');
    await addOrdinary(p.join(lockDir, '.folders.json.bak'), content: '{}');
    await addOrdinary(p.join(lockDir, 'folder_1', 'sn3_fedcba9876543210fedcba9876543210.enc'), content: 'enc2');
    await addOrdinary(p.join(lockDir, 'readme.txt'));
    await addOrdinary(p.join(unlockDir, '普通视频.mp4'), content: 'video');
    await addOrdinary(p.join(unlockDir, 'video.mp4.tmp'));
    await addOrdinary(p.join(unlockDir, 'notes.tmp'));
    await addOrdinary(p.join(unlockDir, 'video.mp4.123.tmp'));
    await addOrdinary(p.join(unlockDir, 'backup.tmp.bak'));
    await addOrdinary(p.join(playCacheDir, 'play_x.mp4'), content: 'cache');
    await addOrdinary(p.join(playCacheDir, 'play_y.mp4'), content: 'cache2');
    await addOrdinary(p.join(playCacheDir, 'thumbgen_v1.txt'));
    await addOrdinary(p.join(playCacheDir, 'vtool_notes.txt'));
    await addOrdinary(p.join(playCacheDir, 'out.mp4.chunk_a.tmp'));
    await addOrdinary(p.join(thumbCacheDir, 'v1.jpg'), content: 'jpg');
    await addOrdinary(p.join(thumbCacheDir, 'notes.jpg'));
    await addOrdinary(p.join(thumbCacheDir, 'snplayer_tmp_notes.jpg'));

    final report = await TempFileSweeper.sweepDirectories(
      [lockDir, unlockDir, playCacheDir, thumbCacheDir],
    );

    expect(report.deletedCount, tempPaths.length);
    expect(report.skippedCount, 0);
    expect(report.failedPaths, isEmpty);
    expect(
      report.deletedPaths.map(p.normalize).toSet(),
      tempPaths.map(p.normalize).toSet(),
    );
    for (final path in tempPaths) {
      expect(await File(path).exists(), isFalse, reason: '临时件应被清理: $path');
    }
    for (final path in ordinaryPaths) {
      expect(await File(path).exists(), isTrue, reason: '普通文件不应被清理: $path');
    }
  });

  test('在途标记与受保护路径跳过，解除后可被清扫', () async {
    final activeNew = TempFileNames.decrypting(p.join(playCacheDir, 'play_a.mp4'));
    final activeLegacy = p.join(unlockDir, 'movie.mp4.1700000000000000.tmp');
    final protected = TempFileNames.stagingSibling(p.join(lockDir, 'sn3_p.enc'));
    final normal = p.join(playCacheDir, 'vtool_out_123.mp4');
    for (final path in [activeNew, activeLegacy, protected, normal]) {
      await writeFile(path);
    }

    ActiveTempRegistry.markActive(activeNew);
    ActiveTempRegistry.markActive(activeLegacy);
    // 重入计数：两次标记需两次解除
    ActiveTempRegistry.markActive(activeNew);
    expect(ActiveTempRegistry.isActive(activeNew), isTrue);
    expect(ActiveTempRegistry.activeCount, 2);

    final first = await TempFileSweeper.sweepDirectories(
      [lockDir, unlockDir, playCacheDir],
      protectedPaths: {protected},
    );
    expect(first.deletedPaths.map(p.normalize).toSet(), {p.normalize(normal)});
    expect(
      first.skippedActivePaths.map(p.normalize).toSet(),
      {p.normalize(activeNew), p.normalize(activeLegacy), p.normalize(protected)},
    );
    expect(await File(activeNew).exists(), isTrue);
    expect(await File(activeLegacy).exists(), isTrue);
    expect(await File(protected).exists(), isTrue);
    expect(await File(normal).exists(), isFalse);

    // 解除一次仍有一个计数 → 仍受保护
    ActiveTempRegistry.unmarkActive(activeNew);
    expect(ActiveTempRegistry.isActive(activeNew), isTrue);
    final second = await TempFileSweeper.sweepDirectories([playCacheDir]);
    expect(second.deletedCount, 0);
    expect(await File(activeNew).exists(), isTrue);

    // 全部解除后（无保护）可被清扫
    ActiveTempRegistry.unmarkActive(activeNew);
    ActiveTempRegistry.unmarkActive(activeLegacy);
    expect(ActiveTempRegistry.activeCount, 0);
    final third = await TempFileSweeper.sweepDirectories(
      [lockDir, unlockDir, playCacheDir],
    );
    expect(third.deletedCount, 3);
    expect(await File(activeNew).exists(), isFalse);
    expect(await File(activeLegacy).exists(), isFalse);
    expect(await File(protected).exists(), isFalse);
  });

  test('AtomicFileWriter 写入期间登记在途标记，成功/失败后均清理与解除', () async {
    final lockDir = p.join(root.path, 'LockVideo');
    await Directory(lockDir).create(recursive: true);
    final target = p.join(lockDir, 'sn3_target.enc');
    String? observedTemp;
    bool activeDuringWrite = false;
    final result = await AtomicFileWriter.write(
      targetPath: target,
      writeTemp: (tmpPath) async {
        observedTemp = tmpPath;
        activeDuringWrite = ActiveTempRegistry.isActive(tmpPath);
        await File(tmpPath).writeAsString('payload', flush: true);
      },
    );
    expect(result, target);
    expect(activeDuringWrite, isTrue);
    expect(observedTemp, isNotNull);
    expect(p.basename(observedTemp!), startsWith(TempFileNames.appTempPrefix));
    expect(p.dirname(observedTemp!), p.dirname(target));
    expect(TempFileNames.isTempName(p.basename(observedTemp!)), isTrue);
    expect(ActiveTempRegistry.isActive(observedTemp!), isFalse);
    expect(ActiveTempRegistry.activeCount, 0);
    expect(await File(target).readAsString(), 'payload');
    expect(await File(observedTemp!).exists(), isFalse);

    // 写入失败：临时件清理 + 标记解除 + 目标不落盘
    final badTarget = p.join(lockDir, 'sn3_bad.enc');
    String? failedTemp;
    await expectLater(
      AtomicFileWriter.write(
        targetPath: badTarget,
        writeTemp: (tmpPath) async {
          failedTemp = tmpPath;
          await File(tmpPath).writeAsString('partial', flush: true);
          throw StateError('write failed');
        },
      ),
      throwsA(isA<StateError>()),
    );
    expect(failedTemp, isNotNull);
    expect(await File(failedTemp!).exists(), isFalse);
    expect(ActiveTempRegistry.isActive(failedTemp!), isFalse);
    expect(ActiveTempRegistry.activeCount, 0);
    expect(await File(badTarget).exists(), isFalse);
  });

  test('启动清扫不会删除正在 AtomicFileWriter 写入中的临时件', () async {
    final lockDir = p.join(root.path, 'LockVideo');
    await Directory(lockDir).create(recursive: true);
    final target = p.join(lockDir, 'sn3_live.enc');
    final sweepDone = Completer<TempSweepReport>();
    final finishWrite = Completer<void>();

    final writeFuture = AtomicFileWriter.write(
      targetPath: target,
      writeTemp: (tmpPath) async {
        await File(tmpPath).writeAsString('in-flight', flush: true);
        final report = await TempFileSweeper.sweepDirectories([lockDir]);
        sweepDone.complete(report);
        await finishWrite.future;
      },
    );

    final report = await sweepDone.future;
    expect(report.deletedCount, 0);
    expect(report.skippedCount, 1);
    finishWrite.complete();
    expect(await writeFuture, target);
    expect(await File(target).readAsString(), 'in-flight');
    expect(ActiveTempRegistry.activeCount, 0);
  });

  test('目录不存在/重复路径不抛错，清扫重复目录不重复计数', () async {
    final missing = p.join(root.path, 'missing_dir');
    final empty = await TempFileSweeper.sweepDirectories([missing]);
    expect(empty.deletedCount, 0);
    expect(empty.skippedCount, 0);
    expect(empty.failedPaths, isEmpty);

    final tmp = p.join(lockDir, 'a.mp4.1700000000000000.tmp');
    await writeFile(tmp);
    final report = await TempFileSweeper.sweepDirectories(
      [lockDir, lockDir, p.join(lockDir, '.')],
    );
    expect(report.deletedCount, 1);
    expect(await File(tmp).exists(), isFalse);
  });
}
