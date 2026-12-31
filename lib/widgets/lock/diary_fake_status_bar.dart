// lib/widgets/lock/diary_fake_status_bar.dart — 锁屏页头假设备状态条（假电量/网络，点击打开假系统面板）

import 'package:flutter/material.dart';

import '../../theme/app_font_size.dart';
import '../../theme/app_sizes.dart';
import '../../theme/app_spacing.dart';
import '../../theme/diary_palette.dart';
import '../../utils/lock_decoy_data.dart';
import '../app_pressable.dart';

/// 日记页顶部的假状态条，只显示固定假数据并回调打开假系统面板。
class DiaryFakeStatusBar extends StatelessWidget {
  const DiaryFakeStatusBar({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const iconColor = DiaryPalette.statusInk;
    return AppPressable(
      key: const Key('diary-system-tap'),
      semanticLabel: '设备状态，电量${FakeLockData.batteryPercent}%',
      borderRadius: BorderRadius.circular(2),
      onTap: onTap,
      child: const SizedBox(
        height: DiaryPalette.statusBarHeight,
        child: Row(
          children: <Widget>[
            Text(
              '只写给自己',
              style: TextStyle(
                color: DiaryPalette.inkSoft,
                fontSize: AppFontSize.xs,
                letterSpacing: 0.6,
                fontFamilyFallback: DiaryPalette.serifFallback,
              ),
            ),
            Spacer(),
            Icon(
              Icons.signal_cellular_alt_rounded,
              size: AppSizes.iconXxs,
              color: iconColor,
            ),
            Text(
              FakeLockData.networkLabel,
              style: TextStyle(
                color: iconColor,
                fontSize: AppFontSize.xs,
                fontFamilyFallback: DiaryPalette.serifFallback,
              ),
            ),
            SizedBox(width: AppSpacing.spacing2),
            Icon(
              Icons.wifi_rounded,
              size: AppSizes.iconXxs,
              color: iconColor,
            ),
            SizedBox(width: AppSpacing.spacing2),
            Icon(
              Icons.battery_full_rounded,
              size: AppSizes.iconXxs,
              color: iconColor,
            ),
            Text(
              '${FakeLockData.batteryPercent}%',
              style: TextStyle(
                color: iconColor,
                fontSize: AppFontSize.xs,
                fontFamilyFallback: DiaryPalette.serifFallback,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
