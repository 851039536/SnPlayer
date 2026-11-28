// lib/utils/encrypted_file_naming.dart — .enc/.tenc 命名契约（原始名称_yyyyMMdd，兼容 MewTool 导入文件）

import 'package:path/path.dart' as p;

/// 加密文件命名契约
///
/// 规则（改动需评估与 MewTool 存量文件的兼容性）：
/// - 加密视频：`原始名称_yyyyMMdd.enc`（原始名称去掉扩展名）
/// - 加密缩略图：与视频同名的 `.tenc`
/// - 文件名尾部 8 位日期即加密日期
///
/// 生成、解析、重命名、缩略图后缀统一走此工具，避免正则散落多处口径漂移。
class EncryptedFileNaming {
  EncryptedFileNaming._();

  static const String encExtension = '.enc';
  static const String thumbExtension = '.tenc';

  static final RegExp _dateSuffix = RegExp(r'_(\d{8})$');
  static final RegExp _dateSuffixWithEnc = RegExp(r'_(\d{8})\.enc$');

  /// 生成加密文件名（不含 `.enc`）：`原始名称_yyyyMMdd`
  static String buildBaseName(String originalName, {DateTime? date}) {
    final now = date ?? DateTime.now();
    final dateStr = '${now.year}'
        '${now.month.toString().padLeft(2, '0')}'
        '${now.day.toString().padLeft(2, '0')}';
    return '${p.basenameWithoutExtension(originalName)}_$dateStr';
  }

  /// `.enc` 文件名 → 原始名称（去掉 `.enc` 与尾部 `_yyyyMMdd`）
  static String originalNameOf(String fileName) {
    return _stripSuffix(fileName, encExtension).replaceFirst(_dateSuffix, '');
  }

  /// `.enc` 文件名 → 加密时间；无日期后缀或数字非法时返回 null
  static DateTime? tryParseEncryptedAt(String fileName) {
    final match = _dateSuffix.firstMatch(_stripSuffix(fileName, encExtension));
    if (match == null) {
      return null;
    }
    final d = match.group(1)!;
    return DateTime(
      int.parse(d.substring(0, 4)),
      int.parse(d.substring(4, 6)),
      int.parse(d.substring(6, 8)),
    );
  }

  /// `.enc` 文件名 → 视频 id（去掉扩展名）
  static String idOf(String fileName) => _stripSuffix(fileName, encExtension);

  /// 加密视频路径 → 缩略图路径（仅替换结尾 `.enc`，其余路径原样返回）
  static String thumbPathFor(String encPath) {
    return _replaceSuffix(encPath, encExtension, thumbExtension);
  }

  /// 缩略图路径 → 加密视频路径（仅替换结尾 `.tenc`，其余路径原样返回）
  static String encPathForThumb(String thumbPath) {
    return _replaceSuffix(thumbPath, thumbExtension, encExtension);
  }

  /// 重命名后的文件名：保留原 `_yyyyMMdd` 日期后缀
  static String renamedFileName(String oldFileName, String newDisplayName) {
    final match = _dateSuffixWithEnc.firstMatch(oldFileName);
    final dateSuffix = match != null ? '_${match.group(1)}' : '';
    return '$newDisplayName$dateSuffix$encExtension';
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
