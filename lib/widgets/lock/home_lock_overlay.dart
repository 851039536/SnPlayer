// lib/widgets/lock/home_lock_overlay.dart — 首页锁屏视觉组装（壁画、点阵时钟、提示与系统栏样式）

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/app_font_size.dart';
import '../../theme/app_spacing.dart';
import '../../theme/pixel_lock_palette.dart';
import 'pixel_clock.dart';
import 'pixel_mural.dart';
import 'triple_tap_unlock.dart';

/// 全屏首页锁屏覆盖层。
class HomeLockOverlay extends StatelessWidget {
  const HomeLockOverlay({
    super.key,
    required this.now,
    required this.readNow,
    required this.onUnlocked,
  });

  /// 当前展示时间（由门禁按整分钟刷新）。
  final DateTime now;

  /// 实时时钟，供三击节奏判断使用，不能使用分钟粒度的 [now]。
  final DateTime Function() readNow;

  final VoidCallback onUnlocked;

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: PixelLockPalette.skyTop,
        systemNavigationBarDividerColor: Colors.transparent,
      ),
      child: TripleTapUnlock(
        readNow: readNow,
        onUnlocked: onUnlocked,
        builder: (context, progress) {
          return ColoredBox(
            color: PixelLockPalette.skyTop,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final compact = constraints.maxHeight < 520;
                return Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    ExcludeSemantics(child: PixelMural(progress: progress)),
                    Align(
                      alignment: Alignment.bottomCenter,
                      child: FractionallySizedBox(
                        widthFactor: 1,
                        heightFactor: compact ? 0.56 : 0.42,
                        child: const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: <Color>[
                                PixelLockPalette.scrimClear,
                                PixelLockPalette.scrimDeep,
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    SafeArea(
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: Padding(
                          padding: EdgeInsets.only(
                            left: AppSpacing.spacing7,
                            right: AppSpacing.spacing7,
                            bottom: compact
                                ? PixelLockPalette.compactBottomPadding
                                : PixelLockPalette.bottomPadding,
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.bottomCenter,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                PixelClock(now: now, compact: compact),
                                const SizedBox(height: AppSpacing.spacing2),
                                const ExcludeSemantics(
                                  child: Text(
                                    '轻触画面三次',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: PixelLockPalette.clockHint,
                                      fontSize: AppFontSize.xs,
                                      letterSpacing: 1.5,
                                      shadows: <Shadow>[
                                        Shadow(
                                          color: PixelLockPalette.clockShadow,
                                          offset: Offset(0, 1),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          );
        },
      ),
    );
  }
}
