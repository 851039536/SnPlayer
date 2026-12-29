// lib/services/v3_header_reader.dart — v3 文件头读取与内容密钥解析（不依赖列表建模）

import 'dart:io';
import 'dart:typed_data';

import '../config/crypto.dart';
import '../utils/enc_v3_format.dart';
import 'v3_access_cache.dart';

/// 自定义密码文件尚未解锁（播放/导出前需要用户输入密码）
class V3PasswordRequiredException implements Exception {
  final String message;

  const V3PasswordRequiredException([
    this.message = '该文件使用自定义密码，请先输入密码解锁',
  ]);

  @override
  String toString() => message;
}

/// 密码不正确或名称槽认证失败（由 GCM 校验发现）
class V3PasswordException implements Exception {
  final String message;

  const V3PasswordException([this.message = '密码不正确，或名称信息已损坏']);

  @override
  String toString() => message;
}

/// v3 文件头读取与内容密钥解析
///
/// 仅依赖格式层与解锁缓存，不依赖列表建模/改名等上层事务，
/// 供加密核心、流式代理、导入导出与建模服务共用。
class V3HeaderReader {
  V3HeaderReader._();

  /// 读取并校验 v3 固定文件头（长度不一致、旧 v2/其他格式均抛错）
  static Future<V3Header> readHeaderFromFile(String encPath) async {
    final raf = await File(encPath).open(mode: FileMode.read);
    try {
      final fileSize = await raf.length();
      if (fileSize < headerSize) {
        throw const V3FormatException('FILE_TOO_SHORT', '文件太短，不包含完整的加密头');
      }
      final header = Uint8List(headerSize);
      int offset = 0;
      while (offset < headerSize) {
        final read = await raf.readInto(header, offset, headerSize - offset);
        if (read <= 0) {
          break;
        }
        offset += read;
      }
      return EncV3Format.parse(header, fileSize);
    } finally {
      await raf.close();
    }
  }

  /// 解析内容密钥：默认密钥文件直接派生；自定义密码文件使用本次运行缓存或给定密码
  ///
  /// 给定密码时会先用名称槽 GCM 校验，错误密码抛 [V3PasswordException]。
  /// 命中缓存时返回缓存持有的 [V3Keys] 对象，调用方不得对其 clear()；
  /// 默认密钥/给定密码分支返回新建对象。
  static V3Keys resolveKeys(V3Header header, {String? password}) {
    if (header.isDefaultKey) {
      return EncV3Format.deriveKeys(defaultPassword, header.salt);
    }
    if (password != null) {
      final keys = EncV3Format.deriveKeys(password, header.salt);
      final metadata =
          EncV3Format.readMetadataFromHeader(header.bytes, keys.metadataKey);
      if (metadata == null) {
        keys.clear();
        throw const V3PasswordException();
      }
      return keys;
    }
    final entry = V3AccessCache.lookup(header);
    if (entry == null) {
      throw const V3PasswordRequiredException();
    }
    return entry.keys;
  }
}
