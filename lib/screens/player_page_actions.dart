// lib/screens/player_page_actions.dart — 播放页系统 UI 与提示动作（全屏系统栏/方向切换、断点续播 SnackBar）

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../config/playback.dart';
import '../theme/app_colors.dart';
import '../utils/file_utils.dart';
import '../widgets/app_snack_bar.dart';

/// 播放页系统 UI 动作（全屏切换与退出恢复）
class PlayerSystemUi {
  PlayerSystemUi._();

  /// 进入全屏：隐藏系统栏 + 横屏
  static Future<void> enterFullscreen() async {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
  }

  /// 退出全屏：恢复系统栏 + 竖屏
  static Future<void> exitFullscreen() async {
    await SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.edgeToEdge,
      overlays: SystemUiOverlay.values,
    );
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
    ]);
  }

  /// 恢复系统 UI 与方向（dispose 时必须调用，否则退出页面后仍停留在全屏态）
  static Future<void> restore() async {
    await SystemChrome.setEnabledSystemUIMode(
      SystemUiMode.edgeToEdge,
      overlays: SystemUiOverlay.values,
    );
    await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
  }
}

/// 显示断点续播提示；点击「从头开始」时回调 [onRestart]
void showResumeSnackBar(
  BuildContext context,
  Duration saved,
  VoidCallback onRestart,
) {
  ScaffoldMessenger.of(context).hideCurrentSnackBar();
  AppSnackBar.show(
    context,
    '已从 ${FileUtils.formatPlaybackTime(saved)} 继续播放',
    duration: playerResumeNoticeDuration,
    action: SnackBarAction(
      label: '从头开始',
      textColor: AppColors.playerAccent,
      onPressed: onRestart,
    ),
  );
}
