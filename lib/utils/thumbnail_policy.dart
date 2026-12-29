// lib/utils/thumbnail_policy.dart — 缩略图取帧候选时间与旧规格判定（纯函数，便于单测）

import 'dart:typed_data';

import '../config/media.dart';
import 'jpeg_dimensions.dart';

/// 缩略图取帧候选时间（毫秒）：先 0 秒，失败再 1 秒（对齐 fnEncryptedPlayer）
List<int> thumbnailCandidateTimes() =>
    const [thumbnailPrimaryTimeMs, thumbnailFallbackTimeMs];

/// 是否为旧规格缩略图（宽度大于当前 [thumbnailWidth]，如历史 480px 缓存）
///
/// 仅当解析出明确宽度且超过当前规格时判定为旧图；无法解析时不误删。
bool isOutdatedThumbnail(Uint8List jpegBytes) {
  final width = jpegWidth(jpegBytes);
  return width != null && width > thumbnailWidth;
}
