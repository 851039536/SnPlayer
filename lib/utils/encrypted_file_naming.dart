// lib/utils/encrypted_file_naming.dart — .enc/.tenc 后缀契约与 v3 随机磁盘名（不再从文件名推导显示名/日期）

/// 加密文件命名工具
///
/// v3 的显示名称与创建时间只存在于文件头名称槽；磁盘名使用随机文件 ID
/// `sn3_<32位hex>.enc`，仅用于定位文件。禁止再从文件名解析原始名称或日期。
class EncryptedFileNaming {
  EncryptedFileNaming._();

  static const String encExtension = '.enc';
  static const String thumbExtension = '.tenc';

  /// 由文件 ID 的 hex 生成 v3 磁盘文件名（含 `.enc`）
  static String v3FileName(String fileIdHex) {
    return 'sn3_$fileIdHex$encExtension';
  }

  /// `.enc` 文件名 → 视频 id（去掉扩展名；仅作兼容命名辅助，不用于显示名称）
  static String idOf(String fileName) => _stripSuffix(fileName, encExtension);

  /// 加密视频路径 → 缩略图路径（仅替换结尾 `.enc`，其余路径原样返回）
  static String thumbPathFor(String encPath) {
    return _replaceSuffix(encPath, encExtension, thumbExtension);
  }

  /// 缩略图路径 → 加密视频路径（仅替换结尾 `.tenc`，其余路径原样返回）
  static String encPathForThumb(String thumbPath) {
    return _replaceSuffix(thumbPath, thumbExtension, encExtension);
  }

  /// 仅替换结尾后缀
  ///
  /// replaceAll 会误替换文件名中间的同名子串
  /// （如 `my.encode_x.enc` 会被替换成两处），必须限定结尾匹配。
  static String _stripSuffix(String name, String suffix) {
    if (!name.endsWith(suffix)) {
      return name;
    }
    return name.substring(0, name.length - suffix.length);
  }

  static String _replaceSuffix(String path, String from, String to) {
    if (!path.endsWith(from)) {
      return path;
    }
    return '${path.substring(0, path.length - from.length)}$to';
  }
}
