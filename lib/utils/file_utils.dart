// lib/utils/file_utils.dart — 文件工具（大小/时长格式化、文件名脱敏、临时路径生成）

import 'temp_file_names.dart';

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
    for (final c in _invalidChars) {
      if (name.contains(c)) {
        return false;
      }
    }
    return name.trim().isNotEmpty;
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

  /// 格式化播放时间（对齐 fnEncryptedPlayer）
  ///
  /// 输出格式：
  /// - 少于 1 小时：`m:ss`（如 `0:00`、`12:34`）
  /// - 1 小时以上：`h:mm:ss`
  static String formatPlaybackTime(Duration d) {
    final total = d.isNegative ? 0 : d.inSeconds;
    final hours = total ~/ 3600;
    final minutes = (total % 3600) ~/ 60;
    final seconds = (total % 60).toString().padLeft(2, '0');
    if (hours > 0) {
      return '$hours:${minutes.toString().padLeft(2, '0')}:$seconds';
    }
    return '$minutes:$seconds';
  }

  /// 格式化日期时间为 `yyyy-MM-dd HH:mm`（列表元信息用，不含秒）
  static String formatDateTimeMinute(DateTime dt) {
    final date = '${dt.year}-${_two(dt.month)}-${_two(dt.day)}';
    final time = '${_two(dt.hour)}:${_two(dt.minute)}';
    return '$date $time';
  }

  /// 短日期时间（卡片等窄空间展示）：当年 `MM-dd HH:mm`，跨年 `yyyy-MM-dd`
  static String formatDateTimeShort(DateTime dt, {DateTime? now}) {
    final reference = now ?? DateTime.now();
    if (dt.year == reference.year) {
      return '${_two(dt.month)}-${_two(dt.day)} '
          '${_two(dt.hour)}:${_two(dt.minute)}';
    }
    return '${dt.year}-${_two(dt.month)}-${_two(dt.day)}';
  }

  /// 格式化日期时间为 `yyyy-MM-dd HH:mm:ss`（本地时区，展示用）
  static String formatDateTime(DateTime dt) {
    final date = '${dt.year}-${_two(dt.month)}-${_two(dt.day)}';
    final time = '${_two(dt.hour)}:${_two(dt.minute)}:${_two(dt.second)}';
    return '$date $time';
  }

  /// 格式化紧凑时间戳 `yyyyMMddHHmmss`（目录/文件名命名用）
  static String formatCompactDateTime(DateTime dt) {
    return '${dt.year}${_two(dt.month)}${_two(dt.day)}'
        '${_two(dt.hour)}${_two(dt.minute)}${_two(dt.second)}';
  }

  static String _two(int value) => value.toString().padLeft(2, '0');

  /// 生成与目标文件同目录的临时文件名（保留旧 API，命名统一委托 [TempFileNames]）
  ///
  /// 供"先写临时文件、成功后原子 rename"的流程使用，避免半成品被误判。
  /// 新命名带应用前缀，启动清扫可严格识别；旧的无前缀临时件同样会被清扫。
  static String buildTempSiblingPath(String targetPath) {
    return TempFileNames.stagingSibling(targetPath);
  }
}
