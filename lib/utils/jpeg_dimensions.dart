// lib/utils/jpeg_dimensions.dart — JPEG 像素宽度解析纯函数（解析 SOF 段，无外部依赖）

import 'dart:typed_data';

/// 解析 JPEG 字节流中的像素宽度；非 JPEG 或无法解析返回 null
///
/// 仅扫描到 SOF 标记（SOF0-SOF15，排除 DHT/JPG/DAC），不依赖图片解码器。
int? jpegWidth(Uint8List bytes) {
  if (bytes.length < 4 || bytes[0] != 0xFF || bytes[1] != 0xD8) {
    return null;
  }
  int i = 2;
  while (i + 3 < bytes.length) {
    if (bytes[i] != 0xFF) {
      i++;
      continue;
    }
    while (i < bytes.length && bytes[i] == 0xFF) {
      i++;
    }
    if (i >= bytes.length) {
      return null;
    }
    final marker = bytes[i++];
    // 独立标记（无长度字段）
    if (marker == 0xD8 ||
        marker == 0x01 ||
        (marker >= 0xD0 && marker <= 0xD7)) {
      continue;
    }
    // EOI 或 SOS 之后不再有 SOF 段
    if (marker == 0xD9 || marker == 0xDA) {
      return null;
    }
    if (i + 1 >= bytes.length) {
      return null;
    }
    final segmentLength = (bytes[i] << 8) | bytes[i + 1];
    if (segmentLength < 2 || i + segmentLength > bytes.length) {
      return null;
    }
    final isSof = marker >= 0xC0 &&
        marker <= 0xCF &&
        marker != 0xC4 &&
        marker != 0xC8 &&
        marker != 0xCC;
    if (isSof) {
      if (segmentLength < 7) {
        return null;
      }
      // 段负载：[精度 1B][高度 2B][宽度 2B]...
      final width = (bytes[i + 5] << 8) | bytes[i + 6];
      return width > 0 ? width : null;
    }
    i += segmentLength;
  }
  return null;
}
