// lib/utils/path_key.dart — 路径身份归一（绝对化/规范化，Windows 大小写不敏感）

import 'dart:io';

import 'package:path/path.dart' as p;

/// 进程内路径比较键
class PathKey {
  PathKey._();

  /// 归一化为可比较的绝对路径键
  static String of(String path) {
    final normalized = p.normalize(p.absolute(path));
    return Platform.isWindows ? normalized.toLowerCase() : normalized;
  }
}
