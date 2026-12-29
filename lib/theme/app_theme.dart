// lib/theme/app_theme.dart — 固定浅色 GitHub Primer 主题（对齐 fnEncryptedPlayer 视觉规范）

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_colors.dart';
import 'app_font_size.dart';
import 'app_radius.dart';
import 'app_sizes.dart';
import 'app_spacing.dart';

/// 统一 ThemeData 配置
///
/// 列表与弹窗固定浅色 GitHub Primer 风格（对齐 fnEncryptedPlayer）；
/// 播放页使用固定深色 token，不跟随系统暗色。
/// 采用「一次注入」策略：排版（TextTheme）与公共组件主题（对话框/
/// 底部弹窗/输入框/SnackBar/按钮/进度条）全部在此定义，页面与组件只描述语义。
class AppTheme {
  AppTheme._();

  /// 中文字体回退链（系统字体优先，避免内置字体增大包体）
  static const List<String> _cjkFallback = <String>[
    'Noto Sans CJK SC',
    'Noto Sans SC',
    'Source Han Sans SC',
    'PingFang SC',
    'Microsoft YaHei',
  ];

  /// 固定浅色主题（GitHub Primer Light）
  static ThemeData get light {
    const colorScheme = ColorScheme.light(
      primary: AppColors.brand,
      onPrimary: Colors.white,
      secondary: AppColors.primaryButton,
      onSecondary: Colors.white,
      error: AppColors.error,
      onError: Colors.white,
      surface: AppColors.surface,
      onSurface: AppColors.textPrimary,
      onSurfaceVariant: AppColors.textMuted,
      outline: AppColors.border,
      outlineVariant: AppColors.borderMuted,
      primaryContainer: AppColors.infoSubtle,
      onPrimaryContainer: AppColors.brandStrong,
      secondaryContainer: AppColors.infoSubtle,
      onSecondaryContainer: AppColors.brandStrong,
      errorContainer: AppColors.errorSubtle,
      onErrorContainer: AppColors.error,
      surfaceContainerLowest: AppColors.background,
      surfaceContainerLow: AppColors.background,
      surfaceContainer: AppColors.surface,
      surfaceContainerHigh: AppColors.surface,
      surfaceContainerHighest: AppColors.background,
    );
    final textTheme = _buildTextTheme(colorScheme);

    return ThemeData(
      colorScheme: colorScheme,
      useMaterial3: true,
      textTheme: textTheme,
      scaffoldBackgroundColor: AppColors.background,

      appBarTheme: AppBarTheme(
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 0,
        backgroundColor: AppColors.surface,
        surfaceTintColor: Colors.transparent,
        foregroundColor: AppColors.textPrimary,
        systemOverlayStyle: SystemUiOverlayStyle.dark,
        shape: const Border(
          bottom: BorderSide(color: AppColors.border, width: 1),
        ),
        titleTextStyle: textTheme.titleLarge?.copyWith(
          color: AppColors.textPrimary,
        ),
      ),

      cardTheme: CardThemeData(
        elevation: 0,
        color: AppColors.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.card),
          side: const BorderSide(color: AppColors.borderMuted),
        ),
        margin: EdgeInsets.zero,
      ),

      dividerTheme: const DividerThemeData(
        color: AppColors.borderMuted,
        thickness: 1,
        space: 1,
      ),

      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.primaryButton,
          foregroundColor: Colors.white,
          minimumSize: const Size(0, AppSizes.buttonHeight),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.spacing4,
            vertical: AppSpacing.spacing2,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.button),
          ),
          textStyle: textTheme.labelLarge,
        ),
      ),

      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.textPrimary,
          backgroundColor: AppColors.surface,
          minimumSize: const Size(0, AppSizes.buttonHeight),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.spacing4,
            vertical: AppSpacing.spacing2,
          ),
          side: const BorderSide(color: AppColors.border),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.button),
          ),
          textStyle: textTheme.labelLarge,
        ),
      ),

      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: AppColors.brand,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.button),
          ),
          textStyle: textTheme.labelLarge,
        ),
      ),

      floatingActionButtonTheme: const FloatingActionButtonThemeData(
        backgroundColor: AppColors.primaryButton,
        foregroundColor: Colors.white,
      ),

      dialogTheme: DialogThemeData(
        elevation: 0,
        backgroundColor: AppColors.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.modal),
          side: const BorderSide(color: AppColors.borderMuted),
        ),
        titleTextStyle: textTheme.titleMedium?.copyWith(
          color: AppColors.textPrimary,
          fontWeight: FontWeight.w600,
        ),
        contentTextStyle: textTheme.bodyMedium?.copyWith(
          color: AppColors.textPrimary,
        ),
      ),

      bottomSheetTheme: const BottomSheetThemeData(
        elevation: 0,
        backgroundColor: AppColors.surface,
        modalBackgroundColor: AppColors.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadius.modal),
          ),
        ),
      ),

      popupMenuTheme: PopupMenuThemeData(
        color: AppColors.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 4,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.menu),
          side: const BorderSide(color: AppColors.borderMuted),
        ),
        textStyle: textTheme.bodyMedium?.copyWith(color: AppColors.textPrimary),
      ),

      inputDecorationTheme: InputDecorationThemeData(
        isDense: true,
        filled: true,
        fillColor: AppColors.surface,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.button),
          borderSide: const BorderSide(color: AppColors.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.button),
          borderSide: const BorderSide(color: AppColors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.button),
          borderSide: const BorderSide(color: AppColors.brand, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.button),
          borderSide: const BorderSide(color: AppColors.error),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.button),
          borderSide: const BorderSide(color: AppColors.error, width: 1.5),
        ),
        hintStyle: textTheme.bodyMedium?.copyWith(color: AppColors.textMuted),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.spacing4,
          vertical: AppSpacing.spacing3,
        ),
      ),

      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: AppColors.playerSurface,
        contentTextStyle: textTheme.bodyMedium?.copyWith(
          color: AppColors.playerOnSurface,
          fontSize: AppFontSize.compact,
        ),
        actionTextColor: AppColors.playerAccent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.menu),
        ),
      ),

      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: AppColors.brand,
        linearTrackColor: AppColors.borderMuted,
      ),
    );
  }

  /// 排版体系
  ///
  /// 在 Material 3 默认字号上收敛行高，标题字重统一 w600，避免各处各写一套。
  static TextTheme _buildTextTheme(ColorScheme colorScheme) {
    final base = Typography.material2021(platform: TargetPlatform.android);
    final raw = base.black;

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
        letterSpacing: -0.2,
      ),
      titleMedium: raw.titleMedium?.copyWith(
        fontSize: AppFontSize.base,
        fontWeight: FontWeight.w600,
        height: 1.4,
      ),
      titleSmall: raw.titleSmall?.copyWith(
        fontSize: AppFontSize.sm,
        fontWeight: FontWeight.w600,
        height: 1.4,
      ),
      bodyLarge: raw.bodyLarge?.copyWith(
        fontSize: AppFontSize.base,
        height: 1.5,
      ),
      bodyMedium: raw.bodyMedium?.copyWith(
        fontSize: AppFontSize.sm,
        height: 1.5,
      ),
      bodySmall: raw.bodySmall?.copyWith(
        fontSize: AppFontSize.xs,
        height: 1.5,
      ),
      labelLarge: raw.labelLarge?.copyWith(
        fontSize: AppFontSize.compact,
        fontWeight: FontWeight.w600,
        height: 1.4,
      ),
      labelMedium: raw.labelMedium?.copyWith(
        fontSize: AppFontSize.xs,
        fontWeight: FontWeight.w500,
        height: 1.4,
      ),
      labelSmall: raw.labelSmall?.copyWith(
        fontSize: AppFontSize.xs,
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
