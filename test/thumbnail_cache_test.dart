// test/thumbnail_cache_test.dart — 缩略图应用缓存读写/规格校验/旧缓存清理测试

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/services/thumbnail_service.dart';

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
    tempDir = Directory.systemTemp.createTempSync('snplayer_thumb_test');
  });

  tearDown(() {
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
}
