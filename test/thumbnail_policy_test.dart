// test/thumbnail_policy_test.dart — 缩略图取帧候选时间与旧规格判定纯函数测试

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/config/media.dart';
import 'package:sn_player/utils/jpeg_dimensions.dart';
import 'package:sn_player/utils/thumbnail_policy.dart';

/// 构造最小 JPEG 头：SOI + SOF0（指定宽度）+ SOS/EOI 占位
Uint8List _jpegWithWidth(int width) {
  const height = 180;
  return Uint8List.fromList([
    0xFF, 0xD8, // SOI
    0xFF, 0xC0, 0x00, 0x11, // SOF0 + 段长度 17
    0x08, // 精度
    (height >> 8) & 0xFF, height & 0xFF, // 高度
    (width >> 8) & 0xFF, width & 0xFF, // 宽度
    0x03, 0x01, 0x22, 0x00, 0x02, 0x11, 0x01, 0x03, 0x11, 0x01, // 采样/量化
    0xFF, 0xD9, // EOI
  ]);
}

void main() {
  group('thumbnailCandidateTimes', () {
    test('先取 0 秒，失败再回退 1 秒', () {
      expect(thumbnailCandidateTimes(), [
        thumbnailPrimaryTimeMs,
        thumbnailFallbackTimeMs,
      ]);
      expect(thumbnailPrimaryTimeMs, 0);
      expect(thumbnailFallbackTimeMs, 1000);
    });
  });

  group('jpegWidth', () {
    test('解析 SOF0 中的宽度', () {
      expect(jpegWidth(_jpegWithWidth(320)), 320);
      expect(jpegWidth(_jpegWithWidth(480)), 480);
    });

    test('非 JPEG/过短/缺少 SOF 返回 null', () {
      expect(jpegWidth(Uint8List.fromList([0, 1, 2, 3])), isNull);
      expect(jpegWidth(Uint8List.fromList([0xFF, 0xD8, 0xFF])), isNull);
      expect(
        jpegWidth(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xDA, 0x00, 0x02])),
        isNull,
      );
    });
  });

  group('isOutdatedThumbnail', () {
    test('宽度超过当前规格（旧 480px）判定为旧图', () {
      expect(isOutdatedThumbnail(_jpegWithWidth(480)), isTrue);
    });

    test('当前 320px 规格与更小缩略图不判定为旧图', () {
      expect(isOutdatedThumbnail(_jpegWithWidth(thumbnailWidth)), isFalse);
      expect(isOutdatedThumbnail(_jpegWithWidth(240)), isFalse);
    });

    test('无法解析宽度的字节不误判', () {
      expect(isOutdatedThumbnail(Uint8List.fromList([0xFF, 0xD8])), isFalse);
    });
  });
}
