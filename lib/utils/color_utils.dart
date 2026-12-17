// lib/utils/color_utils.dart — 十六进制颜色解析工具

import 'package:flutter/material.dart';

/// 颜色工具函数
class ColorUtils {
  /// 解析十六进制颜色字符串
  ///
  /// 支持 6 位 (#RRGGBB) 和 8 位 (#AARRGGBB) 格式
  static Color? parseHexColor(String hex) {
    try {
      final colorStr = hex.replaceAll('#', '');
      if (colorStr.length == 6) {
        return Color(int.parse('FF$colorStr', radix: 16));
      } else if (colorStr.length == 8) {
        return Color(int.parse(colorStr, radix: 16));
      }
    } catch (_) {
      // 解析失败返回 null
    }
    return null;
  }

  /// 解析文件夹颜色，解析失败时回退到 [fallback]（统一缺省色口径）
  static Color parseFolderColor(String hex, Color fallback) {
    return parseHexColor(hex) ?? fallback;
  }
}
