// lib/services/v3_access_cache.dart — v3 自定义密码解锁结果的内存缓存（仅本次运行，不落盘名称或密钥）

import 'dart:typed_data';

import '../utils/enc_v3_format.dart';

/// 一条已通过名称槽 GCM 校验的解锁记录
class V3AccessEntry {
  /// 写入时文件头 Salt（同 fileId 不同 Salt 视为另一份加密内容）
  final Uint8List salt;

  final V3Keys keys;

  V3Metadata _metadata;

  V3AccessEntry({
    required this.salt,
    required this.keys,
    required V3Metadata metadata,
  }) : _metadata = metadata;

  V3Metadata get metadata => _metadata;
}

/// 进程内解锁缓存
///
/// 只保存用户为播放/导出正确输入密码后通过 GCM 校验的派生密钥与解密名称；
/// 不写 SharedPreferences / 文件 / 元信息存储。应用重启即恢复锁定态。
class V3AccessCache {
  V3AccessCache._();

  static final Map<String, V3AccessEntry> _entries = {};

  static V3AccessEntry? lookup(V3Header header) {
    final entry = _entries[header.fileIdHex];
    if (entry == null || !_sameBytes(entry.salt, header.salt)) {
      return null;
    }
    return entry;
  }

  static void remember(
    V3Header header,
    V3Keys keys,
    V3Metadata metadata,
  ) {
    final fileId = header.fileIdHex;
    final old = _entries[fileId];
    if (old != null && !identical(old.keys, keys)) {
      old.keys.clear();
    }
    _entries[fileId] = V3AccessEntry(
      salt: Uint8List.fromList(header.salt),
      keys: keys,
      metadata: metadata,
    );
  }

  static void updateMetadata(String fileIdHex, V3Metadata metadata) {
    final entry = _entries[fileIdHex];
    if (entry != null) {
      entry._metadata = metadata;
    }
  }

  static void forget(String fileIdHex) {
    final entry = _entries.remove(fileIdHex);
    entry?.keys.clear();
  }

  /// 清空并清零密钥（测试/退出时使用）
  static void clear() {
    for (final entry in _entries.values) {
      entry.keys.clear();
    }
    _entries.clear();
  }

  static bool _sameBytes(Uint8List a, Uint8List b) {
    if (a.length != b.length) {
      return false;
    }
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) {
        return false;
      }
    }
    return true;
  }
}
