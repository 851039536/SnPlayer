// lib/utils/enc_v3_types.dart — v3 格式数据模型（头/密钥/名称记录/异常）

import 'dart:typed_data';

/// v3 文件头密钥模式
enum V3KeyMode { defaultKey, password }

/// v3 格式错误（解析/校验失败）
class V3FormatException implements Exception {
  final String code;
  final String message;

  const V3FormatException(this.code, this.message);

  @override
  String toString() => message;
}

/// 16 字节 fileId → 小写 hex
String v3FileIdHex(Uint8List fileId) {
  final buffer = StringBuffer();
  for (final b in fileId) {
    buffer.write(b.toRadixString(16).padLeft(2, '0'));
  }
  return buffer.toString();
}

/// 解析后的 v3 固定文件头
class V3Header {
  final V3KeyMode keyMode;
  final int plaintextSize;
  final Uint8List fileId;
  final Uint8List salt;
  final Uint8List iv;
  final String mediaExtension;

  /// 完整 4096 字节头（名称槽认证的 AAD 覆盖前 512 字节）
  final Uint8List bytes;

  const V3Header({
    required this.keyMode,
    required this.plaintextSize,
    required this.fileId,
    required this.salt,
    required this.iv,
    required this.mediaExtension,
    required this.bytes,
  });

  bool get isDefaultKey => keyMode == V3KeyMode.defaultKey;

  String get fileIdHex => v3FileIdHex(fileId);
}

/// PBKDF2 一次派生的 64 字节材料
class V3Keys {
  final Uint8List contentKey;
  final Uint8List metadataKey;

  V3Keys({required this.contentKey, required this.metadataKey});

  void clear() {
    contentKey.fillRange(0, contentKey.length, 0);
    metadataKey.fillRange(0, metadataKey.length, 0);
  }
}

/// 已认证的名称记录
class V3Metadata {
  final String displayName;
  final int createdAtMs;
  final int generation;
  final int slotIndex;

  const V3Metadata({
    required this.displayName,
    required this.createdAtMs,
    required this.generation,
    required this.slotIndex,
  });
}

/// 下一次名称槽写入（只写另一个槽，旧槽保持完整）
class V3MetadataUpdate {
  final String displayName;
  final int createdAtMs;
  final int generation;
  final int slotIndex;
  final int offset;
  final Uint8List bytes;

  const V3MetadataUpdate({
    required this.displayName,
    required this.createdAtMs,
    required this.generation,
    required this.slotIndex,
    required this.offset,
    required this.bytes,
  });

  V3Metadata get metadata => V3Metadata(
        displayName: displayName,
        createdAtMs: createdAtMs,
        generation: generation,
        slotIndex: slotIndex,
      );
}

/// 初始名称槽写入结果（槽 0，generation 1）
class V3InitialMetadata {
  final Uint8List slots;
  final V3Metadata metadata;

  const V3InitialMetadata({required this.slots, required this.metadata});
}
