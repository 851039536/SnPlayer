// lib/theme/app_theme.dart — Material 3 双主题（ColorScheme + TextTheme + 组件主题统一注入）

import 'package:flutter/material.dart';

import 'app_colors.dart';
import 'app_font_size.dart';
import 'app_radius.dart';
import 'app_spacing.dart';

/// 统一 ThemeData 配置
///
/// 现代简约风：Indigo 蓝紫主色 + Slate 灰白底 + Light/Dark 双主题。
/// 采用「一次注入」策略：排版（TextTheme）与公共组件主题（对话框/
/// 底部弹窗/输入框/SnackBar/进度条）全部在此定义，页面与组件只描述语义，
/// 不再各自拼装样式，从根上保证字号、圆角、间距一致。
class AppTheme {
  AppTheme._();

  /// 中文字体回退链（系统字体优先，避免内置字体增大包体）
  ///
  /// Android 默认 Noto Sans CJK；其余为国产 ROM / iOS 常见中文字体，
  /// 保证不同设备上中文渲染观感接近。
  static const List<String> _cjkFallback = <String>[
    'Noto Sans CJK SC',
    'Noto Sans SC',
    'Source Han Sans SC',
    'PingFang SC',
    'Microsoft YaHei',
  ];

  /// 浅色主题
  static ThemeData get light => _build(Brightness.light);

  /// 深色主题
  static ThemeData get dark => _build(Brightness.dark);

  static ThemeData _build(Brightness brightness) {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: AppColors.brand,
      brightness: brightness,
    );
    final textTheme = _buildTextTheme(brightness, colorScheme);

    return ThemeData(
      colorScheme: colorScheme,
      useMaterial3: true,
      textTheme: textTheme,
      scaffoldBackgroundColor: brightness == Brightness.light
          ? AppColors.background
          : colorScheme.surface,

      appBarTheme: AppBarTheme(
        centerTitle: false,
        elevation: 0,
        backgroundColor: colorScheme.surface,
        foregroundColor: colorScheme.onSurface,
        titleTextStyle: textTheme.titleLarge?.copyWith(
          color: colorScheme.onSurface,
        ),
      ),

      cardTheme: CardThemeData(
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.xl),
          side: BorderSide(
            color: colorScheme.outlineVariant.withValues(
              alpha: brightness == Brightness.light ? 0.5 : 0.3,
            ),
          ),
        ),
        margin: EdgeInsets.zero,
      ),

      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: colorScheme.primary,
        foregroundColor: colorScheme.onPrimary,
      ),

      // 描边按钮：统一圆角（弹窗底部「取消/关闭」等大按钮）
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.lg),
          ),
        ),
      ),

      // 对话框：统一大圆角 + 无阴影表面色，标题层级与正文色一次定死
      dialogTheme: DialogThemeData(
        elevation: 0,
        backgroundColor: colorScheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.xxl),
        ),
        titleTextStyle: textTheme.headlineSmall?.copyWith(
          color: colorScheme.onSurface,
        ),
        contentTextStyle: textTheme.bodyMedium?.copyWith(
          color: colorScheme.onSurfaceVariant,
        ),
      ),

      // 底部弹窗：与对话框同圆角、同表面色，页面无需再传 shape/backgroundColor
      bottomSheetTheme: BottomSheetThemeData(
        elevation: 0,
        backgroundColor: colorScheme.surfaceContainerHigh,
        modalBackgroundColor: colorScheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadius.xxl),
          ),
        ),
      ),

      // 输入框：统一描边样式，页面只写 hintText / errorText
      inputDecorationTheme: InputDecorationThemeData(
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          borderSide: BorderSide(color: colorScheme.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          borderSide: BorderSide(color: colorScheme.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          borderSide: BorderSide(color: colorScheme.primary, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          borderSide: BorderSide(color: colorScheme.error),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          borderSide: BorderSide(color: colorScheme.error, width: 1.5),
        ),
        hintStyle: textTheme.bodyMedium?.copyWith(
          color: colorScheme.onSurfaceVariant,
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.spacing4,
          vertical: AppSpacing.spacing4,
        ),
      ),

      // SnackBar：浮动样式，避免遮挡底部统计条
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
        ),
      ),

      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: colorScheme.primary,
        linearTrackColor: colorScheme.surfaceContainerHighest,
      ),
    );
  }

  /// 排版体系
  ///
  /// 在 Material 3 默认字号上收敛行高（中文 1.5~1.6 更易读），并把标题
  /// 字重统一为 w600，避免页面各处 copyWith 各写一套。
  static TextTheme _buildTextTheme(
    Brightness brightness,
    ColorScheme colorScheme,
  ) {
    final base = Typography.material2021(platform: TargetPlatform.android);
    final raw = brightness == Brightness.dark ? base.white : base.black;

    final scaled = raw.copyWith(
      headlineSmall: raw.headlineSmall?.copyWith(
        fontSize: 24,
        fontWeight: FontWeight.w600,
        height: 1.3,
      ),
      titleLarge: raw.titleLarge?.copyWith(
        fontSize: AppFontSize.xl,
        fontWeight: FontWeight.w600,
        height: 1.3,
        letterSpacing: -0.5,
      ),
      titleMedium: raw.titleMedium?.copyWith(
        fontSize: AppFontSize.base,
        fontWeight: FontWeight.w600,
        height: 1.4,
      ),
      titleSmall: raw.titleSmall?.copyWith(
        fontSize: AppFontSize.sm,
        fontWeight: FontWeight.w500,
        height: 1.4,
      ),
      bodyLarge: raw.bodyLarge?.copyWith(
        fontSize: AppFontSize.base,
        height: 1.6,
      ),
      bodyMedium: raw.bodyMedium?.copyWith(
        fontSize: AppFontSize.sm,
        height: 1.6,
      ),
      bodySmall: raw.bodySmall?.copyWith(
        fontSize: AppFontSize.xs,
        height: 1.5,
      ),
      labelLarge: raw.labelLarge?.copyWith(
        fontSize: AppFontSize.sm,
        fontWeight: FontWeight.w600,
        height: 1.4,
      ),
      labelMedium: raw.labelMedium?.copyWith(
        fontSize: AppFontSize.xs,
        fontWeight: FontWeight.w500,
        height: 1.4,
      ),
      labelSmall: raw.labelSmall?.copyWith(
        fontSize: 11,
        fontWeight: FontWeight.w500,
        height: 1.4,
      ),
    );

    return scaled.apply(
      fontFamilyFallback: _cjkFallback,
      displayColor: colorScheme.onSurface,
      bodyColor: colorScheme.onSurface,
    );
  }
}
