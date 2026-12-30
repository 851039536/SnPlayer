// lib/utils/percent.dart — 进度百分比与进度弹窗标题工具（整数百分比提取 / 展示文本 / 节流判定）

/// 进度弹窗标题：批量多项时追加「（当前/总数）」，否则仅返回标题
String formatProgressTitle(String label, int current, int total) {
  if (total <= 1) {
    return label;
  }
  return '$label（$current/$total）';
}

/// 进度百分比工具（输入为 0.0~1.0 的进度值）
class PercentFormat {
  PercentFormat._();

  /// 整数百分比（向下取整，0~100）
  static int floorPercent(double value) => (value * 100).floor();

  /// 展示文本：向下取整百分比（如 `45%`）
  static String label(double value) => '${floorPercent(value)}%';

  /// 展示文本：四舍五入百分比（如 `45%`）
  static String labelRounded(double value) =>
      '${(value * 100).toStringAsFixed(0)}%';

  /// 百分比整数位是否变化（用于高频进度回调的节流通知）
  ///
  /// [previous] 为 null 时视为首次，总是返回 true。
  static bool changedAtIntegerPercent(double? previous, double next) {
    if (previous == null) {
      return true;
    }
    return floorPercent(previous) != floorPercent(next);
  }
}
