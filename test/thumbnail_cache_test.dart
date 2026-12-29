// test/thumbnail_cache_test.dart — 缩略图应用缓存读写/规格校验/旧缓存清理测试

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sn_player/services/thumbnail_service.dart';
import 'package:sn_player/services/temp_file_sweeper.dart';
import 'package:sn_player/utils/temp_file_names.dart';

Uint8List _jpegWithWidth(int width) {
  const height = 180;
  return Uint8List.fromList([
    0xFF, 0xD8,
    0xFF, 0xC0, 0x00, 0x11,
    0x08,
    (height >> 8) & 0xFF, height & 0xFF,
    (width >> 8) & 0xFF, width & 0xFF,
    0x03, 0x01, 0x22, 0x00, 0x02, 0x11, 0x01, 0x03, 0x11, 0x01,
    0xFF, 0xD9,
  ]);
}

void main() {
  late Directory tempDir;

  setUp(() {
    ActiveTempRegistry.clear();
    tempDir = Directory.systemTemp.createTempSync('snplayer_thumb_test');
  });

  tearDown(() {
    ActiveTempRegistry.clear();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('保存后位于应用缓存目录 {videoId}.jpg 并可校验命中', () async {
    final path = await ThumbnailService.saveThumbnailToCache(
      _jpegWithWidth(320),
      tempDir.path,
      'abc123',
    );
    expect(path, '${tempDir.path}/abc123.jpg');
    expect(File(path!).existsSync(), isTrue);

    final hit = await ThumbnailService.loadCachedThumbnail(
      tempDir.path,
      'abc123',
    );
    expect(hit, path);
  });

  test('缓存不存在返回 null', () async {
    expect(
      await ThumbnailService.loadCachedThumbnail(tempDir.path, 'missing'),
      isNull,
    );
  });

  test('非 JPEG 缓存被删除并返回 null', () async {
    final file = File('${tempDir.path}/bad.jpg');
    file.writeAsBytesSync([1, 2, 3, 4]);
    expect(
      await ThumbnailService.loadCachedThumbnail(tempDir.path, 'bad'),
      isNull,
    );
    expect(file.existsSync(), isFalse);
  });

  test('历史 480px 宽缓存被删除并返回 null', () async {
    final file = File('${tempDir.path}/old.jpg');
    file.writeAsBytesSync(_jpegWithWidth(480));
    expect(
      await ThumbnailService.loadCachedThumbnail(tempDir.path, 'old'),
      isNull,
    );
    expect(file.existsSync(), isFalse);
  });

  group('原子写入', () {
    test('保存后正式文件完整、无临时件残留，且缓存命中', () async {
      final saved = await ThumbnailService.saveThumbnailToCache(
        _jpegWithWidth(320),
        tempDir.path,
        'atomic1',
      );
      expect(saved, '${tempDir.path}/atomic1.jpg');
      expect(await File(saved!).readAsBytes(), _jpegWithWidth(320));
      final leftovers = tempDir
          .listSync()
          .whereType<File>()
          .where((f) => TempFileNames.isTempName(p.basename(f.path)))
          .toList();
      expect(leftovers, isEmpty, reason: '临时件应已 rename 或清理');
      expect(ActiveTempRegistry.activeCount, 0);
      expect(
        await ThumbnailService.loadCachedThumbnail(tempDir.path, 'atomic1'),
        saved,
      );
    });

    test('rename 失败：返回 null、清理临时件、不覆盖目标目录', () async {
      // 让目标路径被同名目录占据，强制最终 rename 失败
      final blockedPath = p.join(tempDir.path, 'blocked.jpg');
      await Directory(blockedPath).create();

      final result = await ThumbnailService.saveThumbnailToCache(
        _jpegWithWidth(320),
        tempDir.path,
        'blocked',
      );

      expect(result, isNull);
      expect(await Directory(blockedPath).exists(), isTrue);
      final leftovers = tempDir
          .listSync()
          .whereType<File>()
          .where((f) => TempFileNames.isTempName(p.basename(f.path)))
          .toList();
      expect(leftovers, isEmpty);
      expect(ActiveTempRegistry.activeCount, 0);
    });

    test('缓存目录不存在时自动创建后原子保存', () async {
      final subDir = Directory(p.join(tempDir.path, 'nested', 'thumbs'));
      final saved = await ThumbnailService.saveThumbnailToCache(
        _jpegWithWidth(320),
        subDir.path,
        'nested1',
      );
      expect(saved, '${subDir.path}/nested1.jpg');
      expect(await File(saved!).exists(), isTrue);
    });

    test('空字节不写入缓存', () async {
      expect(
        await ThumbnailService.saveThumbnailToCache(
          Uint8List(0),
          tempDir.path,
          'empty',
        ),
        isNull,
      );
      expect(await File(p.join(tempDir.path, 'empty.jpg')).exists(), isFalse);
    });
  });

  group('孤儿清理与临时件清扫', () {
    test('按存活 id 只删除孤儿 .jpg，不触碰正式存活缓存/临时件/非 jpg', () async {
      Future<File> write(String name, List<int> bytes) async {
        final file = File(p.join(tempDir.path, name));
        await file.writeAsBytes(bytes, flush: true);
        return file;
      }

      final live = await write('live1.jpg', _jpegWithWidth(320));
      final orphan = await write('orphan1.jpg', _jpegWithWidth(320));
      final staging = await write(
        p.basename(TempFileNames.thumbnailStaging(tempDir.path, 'orphan1')),
        [1, 2, 3],
      );
      final notes = await write('notes.txt', [1, 2, 3]);
      await Directory(p.join(tempDir.path, 'sub')).create();

      final deleted = await ThumbnailService.cleanupOrphanedCache(
        tempDir.path,
        {'live1'},
      );

      expect(deleted, 1);
      expect(await live.exists(), isTrue);
      expect(await orphan.exists(), isFalse);
      expect(await staging.exists(), isTrue, reason: '临时件不按 .jpg 孤儿规则删除');
      expect(await notes.exists(), isTrue);
    });

    test('shouldContinue 为 false 时立即停止孤儿清理', () async {
      final orphanA = File(p.join(tempDir.path, 'orphanA.jpg'));
      final orphanB = File(p.join(tempDir.path, 'orphanB.jpg'));
      await orphanA.writeAsBytes(_jpegWithWidth(320));
      await orphanB.writeAsBytes(_jpegWithWidth(320));

      final deleted = await ThumbnailService.cleanupOrphanedCache(
        tempDir.path,
        <String>{},
        shouldContinue: () => false,
      );

      expect(deleted, 0);
      expect(await orphanA.exists(), isTrue);
      expect(await orphanB.exists(), isTrue);
    });

    test('sweepTempFiles 严格清扫临时件并跳过在途标记与正式缩略图', () async {
      final activeTmp = File(
        p.basename(TempFileNames.thumbnailStaging(tempDir.path, 'active')),
      );
      final idleTmp = File(
        p.basename(TempFileNames.thumbnailStaging(tempDir.path, 'idle')),
      );
      final normal = File(p.join(tempDir.path, 'normal.jpg'));
      for (final file in [activeTmp, idleTmp, normal]) {
        await File(p.join(tempDir.path, file.path)).writeAsBytes([1, 2, 3]);
      }
      ActiveTempRegistry.markActive(
        p.join(tempDir.path, activeTmp.path),
      );

      final report =
          await ThumbnailService.sweepTempFiles(tempDir.path);

      expect(report.deletedCount, 1);
      expect(
        await File(p.join(tempDir.path, activeTmp.path)).exists(),
        isTrue,
      );
      expect(await File(p.join(tempDir.path, idleTmp.path)).exists(), isFalse);
      expect(await normal.exists(), isTrue);
    });
  });
}
