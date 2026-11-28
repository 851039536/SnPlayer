// lib/utils/file_utils.dart — 文件工具（大小/时长格式化、文件名脱敏、临时路径生成）

/// 文件工具函数
class FileUtils {
  static const _invalidChars = ['/', '\\', ':', '*', '?', '"', '<', '>', '|'];

  /// 格式化文件大小为可读字符串
  static String formatFileSize(int bytes) {
    if (bytes < 1024) {
      return '$bytes B';
    } else if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    } else if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    } else {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
    }
  }

  /// 验证文件名是否安全（不包含非法字符）
  static bool isValidFileName(String name) {
    const invalidChars = ['/', '\\', ':', '*', '?', '"', '<', '>', '|'];
    for (final c in invalidChars) {
      if (name.contains(c)) {
        return false;
      }
    }
    return name.trim().isNotEmpty;
  }

  /// 过滤文件名中的非法字符
  static String sanitizeFileName(String name) {
    String result = name;
    for (final c in _invalidChars) {
      result = result.replaceAll(c, '_');
    }
    return result.trim();
  }

  /// 格式化播放时间
  ///
  /// 输出格式：
  /// - 少于 1 小时：`mm:ss`
  /// - 1 小时以上：`h:mm:ss`
  static String formatDuration(Duration d) {
    final hours = d.inHours;
    final minutes = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (hours > 0) {
      return '$hours:$minutes:$seconds';
    }
    return '$minutes:$seconds';
  }

  /// 生成与目标文件同目录的临时文件名（微秒时间戳后缀）
  ///
  /// 供"先写临时文件、成功后原子 rename"的流程使用，避免半成品被误判。
  static String buildTempSiblingPath(String targetPath) {
    final micros = DateTime.now().microsecondsSinceEpoch;
    return '$targetPath.$micros.tmp';
  }
}
