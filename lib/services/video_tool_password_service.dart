// lib/services/video_tool_password_service.dart — 视频工具密码模式检测与校验（不落盘/不写解锁缓存）

import '../utils/enc_v3_format.dart';
import 'v3_header_reader.dart';

/// 视频工具密码服务
///
/// 仅校验密码是否正确并返回错误文本；明文密码由调用方局部持有并用于
/// 解密源与重新加密结果，校验过程不写入 V3AccessCache。
class VideoToolPasswordService {
  VideoToolPasswordService._();

  /// 该文件是否使用自定义密码（需要重新输入密码）
  static Future<bool> requiresPassword(String encPath) async {
    final header = await V3HeaderReader.readHeaderFromFile(encPath);
    return !header.isDefaultKey;
  }

  /// 校验自定义密码；成功返回 null，失败返回用户可读错误文本
  static Future<String?> verify(String encPath, String password) async {
    if (password.isEmpty) {
      return '请输入密码';
    }
    try {
      final header = await V3HeaderReader.readHeaderFromFile(encPath);
      if (header.isDefaultKey) {
        return null;
      }
      final keys = EncV3Format.deriveKeys(password, header.salt);
      try {
        final metadata =
            EncV3Format.readMetadataFromHeader(header.bytes, keys.metadataKey);
        if (metadata == null) {
          return '密码不正确，或名称信息已损坏';
        }
        return null;
      } finally {
        keys.clear();
      }
    } on V3FormatException catch (e) {
      return e.message;
    } catch (_) {
      return '校验失败，请检查文件是否可用';
    }
  }
}
