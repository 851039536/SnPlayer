// lib/utils/vault_path.dart — 加密库路径段校验与安全拼接（根目录/单层文件夹/文件名）

import 'package:path/path.dart' as p;

/// 非法加密库路径（路径穿越、保留名、多段路径等）
class InvalidVaultPathException implements Exception {
  final String value;
  final String message;

  const InvalidVaultPathException(this.value, this.message);

  @override
  String toString() => '$message：$value';
}

/// 加密库路径工具
///
/// 加密库只有一层用户文件夹：文件夹 ID 与文件名都必须是单个安全路径段。
/// 元数据或外部文件可能不可信，进入文件系统前统一在此校验并确认结果仍位于根内。
class VaultPath {
  VaultPath._();

  static final RegExp _illegalSegment =
      RegExp(r'[\u0000-\u001F\u007F<>:"/\\|?*]');
  static final RegExp _trailingDotOrSpace = RegExp(r'[. ]+$');

  /// 是否为合法的加密库文件夹 ID（空串/null 表示根目录，由调用方单独处理）
  static bool isValidFolderId(String folderId) {
    if (!_isSafeSegment(folderId)) {
      return false;
    }
    if (folderId.startsWith('.') || folderId.startsWith('snplayer_tmp_')) {
      return false;
    }
    return true;
  }

  /// 是否为合法的单段文件名
  static bool isValidFileName(String fileName) {
    return _isSafeSegment(fileName);
  }

  /// 加密库根目录下的文件夹路径；null/空串返回根目录
  static String folderDir(String vaultRoot, String? folderId) {
    final root = p.normalize(p.absolute(vaultRoot));
    final id = folderId ?? '';
    if (id.isEmpty) {
      return root;
    }
    if (!isValidFolderId(id)) {
      throw InvalidVaultPathException(id, '非法文件夹 ID');
    }
    return _contained(root, p.join(root, id));
  }

  /// 加密库内的视频文件路径
  static String filePath(
    String vaultRoot,
    String? folderId,
    String fileName,
  ) {
    if (!isValidFileName(fileName)) {
      throw InvalidVaultPathException(fileName, '非法视频文件名');
    }
    final directory = folderDir(vaultRoot, folderId);
    return _contained(directory, p.join(directory, fileName));
  }

  static bool _isSafeSegment(String value) {
    if (value.isEmpty || value == '.' || value == '..') {
      return false;
    }
    if (value.contains('/') || value.contains('\\')) {
      return false;
    }
    if (_illegalSegment.hasMatch(value) ||
        _trailingDotOrSpace.hasMatch(value)) {
      return false;
    }
    return true;
  }

  static String _contained(String root, String candidate) {
    final normalized = p.normalize(candidate);
    if (!p.isWithin(root, normalized)) {
      throw InvalidVaultPathException(candidate, '路径越出加密库根目录');
    }
    return normalized;
  }
}
