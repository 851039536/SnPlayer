// lib/theme/app_colors.dart — 语义化颜色 Token（GitHub Primer 固定浅色列表 + 播放器深色）

import 'package:flutter/material.dart';

/// 语义化颜色 Token
///
/// 视觉基准对齐 fnEncryptedPlayer：列表固定浅色 GitHub Primer 色板，
/// 播放页固定深色 GitHub Dark 色板。所有组件颜色引用均先使用本文件定义。
class AppColors {
  AppColors._();

  // ── 列表固定浅色（GitHub Primer Light） ──

  /// 品牌主色 / 链接蓝
  static const Color brand = Color(0xFF0969DA);

  /// 主色加深（hover/强调文字）
  static const Color brandStrong = Color(0xFF0550AE);

  /// 主按钮蓝
  static const Color primaryButton = Color(0xFF0B6BCB);

  /// 成功绿（解密导出、完成状态）
  static const Color success = Color(0xFF1A7F37);

  /// 成功浅底
  static const Color successSubtle = Color(0xFFE8F5EC);

  /// 警告黄（缓存文件）
  static const Color warning = Color(0xFF9A6700);

  /// 警告浅底
  static const Color warningSubtle = Color(0xFFFFF4D6);

  /// 危险红
  static const Color error = Color(0xFFCF222E);

  /// 危险浅底
  static const Color errorSubtle = Color(0xFFFDECEC);

  /// 信息浅底
  static const Color infoSubtle = Color(0xFFE8F3FF);

  /// 页面背景色
  static const Color background = Color(0xFFF6F8FA);

  /// 卡片/面板表面色
  static const Color surface = Color(0xFFFFFFFF);

  /// 主文字
  static const Color textPrimary = Color(0xFF1F2328);

  /// 次要文字
  static const Color textMuted = Color(0xFF59636E);

  /// 标准边框
  static const Color border = Color(0xFFD0D7DE);

  /// 弱边框（卡片/缩略图分隔线）
  static const Color borderMuted = Color(0xFFD8DEE4);

  /// 缩略图/画布浅底
  static const Color canvasSubtle = Color(0xFFF6F8FA);

  /// 文件夹预设颜色列表（GitHub Primer 低饱和色系）
  static const List<String> presetFolderColors = [
    '#0969DA', // 蓝
    '#1A7F37', // 绿
    '#9A6700', // 黄
    '#CF222E', // 红
    '#8250DF', // 紫
    '#BF3989', // 粉
    '#1B7C83', // 青
    '#BC4C00', // 橙
  ];

  // ── 主题感知的语义色（固定浅色，保持方法名兼容调用方） ──

  /// 成功色
  static Color successOf(BuildContext context) => success;

  /// 警告色
  static Color warningOf(BuildContext context) => warning;

  /// 品牌色
  static Color brandOf(BuildContext context) => brand;

  // ── 播放器专用色（固定深色 GitHub Dark，不受列表主题影响） ──

  /// 播放器页面背景
  static const Color playerBackground = Color(0xFF0D1117);

  /// 播放器视频画面区底色
  static const Color playerStage = Color(0xFF000000);

  /// 播放器顶栏/底栏/弹窗表面色
  static const Color playerSurface = Color(0xFF161B22);

  /// 播放器主色（进度条、高亮、选中态）
  static const Color playerAccent = Color(0xFF58A6FF);

  /// 播放器主文字/图标
  static const Color playerOnSurface = Color(0xFFF0F3F6);

  /// 播放器次要文字
  static const Color playerOnSurfaceMuted = Color(0xADFFFFFF);

  /// 播放器进度条轨道底色
  static const Color playerTrack = Color(0x29FFFFFF);

  /// 播放器已缓冲区间色
  static const Color playerBuffered = Color(0x47FFFFFF);

  /// 播放器按钮/淡底填充
  static const Color playerButtonFill = Color(0x1AFFFFFF);

  /// 播放器描边/分隔线（20% 白）
  static const Color playerOutline = Color(0x33FFFFFF);

  /// 播放器细分隔线（12% 白）
  static const Color playerBorder = Color(0x1FFFFFFF);

  /// 播放器未选中项底色（8% 白）
  static const Color playerSurfaceVariant = Color(0x14FFFFFF);

  /// 播放器/媒体浮层上的纯白前景
  static const Color playerOnAccent = Color(0xFFFFFFFF);

  /// 播放器警示文字（深底黄字）
  static const Color playerWarningText = Color(0xFFFFE4B0);

  /// 播放器错误强调（GitHub Dark danger fg）
  static const Color playerDanger = Color(0xFFFF7B72);

  /// 播放器浮层遮罩（54% 黑，提示条/拖动预览底）
  static const Color playerOverlay = Color(0x8A000000);

  /// 播放器浮层强遮罩（75% 黑）
  static const Color playerOverlayStrong = Color(0xBF000000);
}
