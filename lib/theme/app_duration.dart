// lib/theme/app_duration.dart — 动画时长 Design Token（标准交互 120ms）

/// 动画时长 Design Token
///
/// 对应 Codex UI 规范中"所有交互过渡统一使用 0.12s"的要求。
class AppDuration {
  AppDuration._();

  /// 标准交互过渡时长 — 120ms（Codex 0.12s）
  static const Duration standard = Duration(milliseconds: 120);
}
