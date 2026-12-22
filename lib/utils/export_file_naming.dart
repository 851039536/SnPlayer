// lib/utils/export_file_naming.dart — 解密导出文件名清理（名称槽标签 → 安全单段文件名，不覆盖由服务层选名）

import 'dart:convert';

/// 导出文件名安全清理
///
/// 名称槽里的显示名称只是不可信标签：先清理为单个安全路径段，
/// 再按 v3 文件头媒体扩展名补齐/校正扩展名，并限制 UTF-8 字节长度。
class ExportFileNaming {
  ExportFileNaming._();

  static const int maxFileNameBytes = 180;

  static final RegExp _illegal = RegExp('[\\u0000-\\u001F\\u007F<>:"/\\\\|?*]');
  static final RegExp _windowsReserved = RegExp(
      r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\.|$)',
      caseSensitive: false);

  /// 清理成安全单段文件名（含 [mediaExtension] 扩展名）
  static String sanitize(String displayName, String mediaExtension) {
    final extension =
        mediaExtension.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    final ext = extension.isEmpty ? 'mp4' : extension;

    var name = displayName.replaceAll(_illegal, '_').trim();
    name = name.replaceAll(RegExp(r'[. ]+$'), '');
    if (name.isEmpty || name == '.' || name == '..') {
      name = '视频';
    }
    if (_windowsReserved.hasMatch(name)) {
      name = '_$name';
    }

    final suffix = '.$ext';
    if (!name.toLowerCase().endsWith(suffix)) {
      name = '$name$suffix';
    }

    final dot = name.lastIndexOf('.');
    var stem = dot > 0 ? name.substring(0, dot) : name;
    final finalSuffix = dot > 0 ? name.substring(dot) : '';
    while (stem.isNotEmpty &&
        utf8.encode(stem + finalSuffix).length > maxFileNameBytes) {
      final runes = stem.runes.toList();
      runes.removeLast();
      stem = String.fromCharCodes(runes);
    }
    if (stem.isEmpty) {
      stem = '视频';
    }
    if (_windowsReserved.hasMatch(stem)) {
      stem = '_$stem';
    }
    return '$stem$finalSuffix';
  }

  /// 同名时的序号文件名：`name (n).ext`
  static String numbered(String fileName, int attempt) {
    if (attempt <= 0) {
      return fileName;
    }
    final dot = fileName.lastIndexOf('.');
    if (dot <= 0) {
      return '$fileName ($attempt)';
    }
    return '${fileName.substring(0, dot)} ($attempt)${fileName.substring(dot)}';
  }
}
