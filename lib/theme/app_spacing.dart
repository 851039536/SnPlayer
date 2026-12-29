/// 应用间距 Design Token
///
/// 对应 Codex UI 规范的数字后缀命名（spacing1~spacing8），覆盖所有 UI 间距场景。
/// 禁止在组件中直接书写像素值，所有内/外边距均应引用此处常量。
class AppSpacing {
  AppSpacing._();

  /// 4px — 图标紧贴、超紧凑间距
  static const double spacing1 = 4.0;

  /// 6px — 紧凑间距（图标与文字之间）
  static const double spacing2 = 6.0;

  /// 8px — 默认小块间距（卡片内元素、列表分隔）
  static const double spacing3 = 8.0;

  /// 12px — 网格/卡片内边距
  static const double spacing4 = 12.0;

  /// 16px — 标准段落间距
  static const double spacing5 = 16.0;

  /// 20px — 大块间距
  static const double spacing6 = 20.0;

  /// 24px — 区域间距
  static const double spacing7 = 24.0;

  /// 32px — 页面级间距
  static const double spacing8 = 32.0;

  // ── 组件级语义间距 ──

  /// 底部弹窗（BottomSheet）水平内边距
  ///
  /// 统一所有 Sheet 的左右留白，避免同类弹窗标题起始位置不一致（对齐 fn 16px）。
  static const double sheetHorizontal = spacing5;

  /// 底部弹窗顶部内边距（拖拽指示条之上）
  static const double sheetTop = spacing3;

  /// 徽章/标签的垂直内边距（比 spacing1 更紧凑，仅用于小徽章）
  static const double badgeVertical = 2.0;
}
