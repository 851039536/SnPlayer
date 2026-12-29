// lib/utils/video_tool_naming.dart — 视频工具输出显示名（裁剪/压缩/合并，安全清理为单段 .mp4）

import '../config/video_tools.dart';
import 'enc_v3_format.dart';
import 'export_file_naming.dart';

/// 视频工具输出命名
class VideoToolNaming {
  VideoToolNaming._();

  /// 裁剪结果名：`<原名>_裁剪.mp4`
  static String cropName(String displayName) {
    return _build(displayName, '_裁剪');
  }

  /// 压缩结果名：`<原名>_压缩.mp4`
  static String compressName(String displayName) {
    return _build(displayName, '_压缩');
  }

  /// 合并结果名：`<首段名>_合并_yyyyMMdd_HHmmss.mp4`
  static String mergeName(String firstDisplayName, DateTime now) {
    final stamp = '${_pad(now.year, 4)}${_pad(now.month, 2)}${_pad(now.day, 2)}'
        '_${_pad(now.hour, 2)}${_pad(now.minute, 2)}${_pad(now.second, 2)}';
    return _build(firstDisplayName, '_合并_$stamp');
  }

  /// 按选中片段数给出将生成的输出显示名预览
  ///
  /// 单片段实际走裁剪命名（`_裁剪`），≥2 片段走合并命名（`_合并_时间戳`），
  /// 预览必须与执行路径一致，避免界面承诺的名称与落盘名称不符。
  static String? previewOutputName({
    required int selectedCount,
    required String? firstDisplayName,
    required DateTime now,
  }) {
    if (selectedCount <= 0 || firstDisplayName == null) {
      return null;
    }
    return selectedCount == 1
        ? cropName(firstDisplayName)
        : mergeName(firstDisplayName, now);
  }

  static String _build(String sourceName, String suffix) {
    final stem = _stripMediaExtension(sourceName);
    final raw = '${stem.isEmpty ? '视频' : stem}$suffix.${VideoToolsConfig.outputExtension}';
    final safe =
        ExportFileNaming.sanitize(raw, VideoToolsConfig.outputExtension);
    EncV3Format.validateDisplayName(safe);
    return safe;
  }

  static String _stripMediaExtension(String name) {
    final dot = name.lastIndexOf('.');
    if (dot <= 0 || dot == name.length - 1) {
      return name.trim();
    }
    final ext = name.substring(dot + 1).toLowerCase();
    if (VideoToolsConfig.supportedExtensions.contains(ext) ||
        const {'mkv', 'avi', 'wmv', 'flv', 'ts', 'mpg', 'mpeg', 'm2ts', 'mts'}
            .contains(ext)) {
      return name.substring(0, dot).trim();
    }
    return name.trim();
  }

  static String _pad(int value, int width) =>
      value.toString().padLeft(width, '0');
}
