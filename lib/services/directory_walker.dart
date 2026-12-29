// lib/services/directory_walker.dart — 目录文件遍历骨架（目录存在检查 + 逐文件回调 + 单文件异常隔离）

import 'dart:io';

import 'package:flutter/foundation.dart';

/// 遍历目录内文件并对每个文件执行 [onFile]
///
/// - 目录不存在直接返回
/// - [recursive] 为 true 时递归遍历
/// - 单文件回调抛出的异常会被捕获并记录日志（不中断整体遍历）
Future<void> forEachTopLevelFile(
  String dirPath,
  Future<void> Function(File file) onFile, {
  bool recursive = false,
  String logTag = 'DirectoryWalker',
}) async {
  final dir = Directory(dirPath);
  if (!await dir.exists()) {
    return;
  }
  await for (final entity in dir.list(recursive: recursive)) {
    if (entity is! File) {
      continue;
    }
    try {
      await onFile(entity);
    } catch (e) {
      // 单文件异常（如被并发删除）不中断整个遍历
      debugPrint('[SnPlayer] $logTag: $e');
    }
  }
}
