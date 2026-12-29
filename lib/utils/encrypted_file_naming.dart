// lib/utils/encrypted_file_naming.dart — v3 加密文件命名契约与历史缩略图后缀识别

/// 加密文件命名工具
///
/// v3 的显示名称与创建时间只存在于文件头名称槽；磁盘名使用随机文件 ID
/// `sn3_<32位hex>.enc`，仅用于定位文件。禁止再从文件名解析原始名称或日期。
/// 缩略图只存应用缓存目录，不再与加密视频成对落盘。
class EncryptedFileNaming {
  EncryptedFileNaming._();

  static const String encExtension = '.enc';

  /// 历史版本落在媒体目录的缩略图扩展名，仅用于扫描时清理旧文件
  static const String legacyThumbExtension = '.tenc';

  /// 由文件 ID 的 hex 生成 v3 磁盘文件名（含 `.enc`）
  static String v3FileName(String fileIdHex) {
    return 'sn3_$fileIdHex$encExtension';
  }

  /// 是否为历史遗留的 `.tenc` 缩略图文件路径
  static bool isLegacyThumbPath(String path) =>
      path.endsWith(legacyThumbExtension);
}
