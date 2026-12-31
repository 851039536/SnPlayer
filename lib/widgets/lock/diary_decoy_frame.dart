// lib/widgets/lock/diary_decoy_frame.dart — 锁屏假面板公共外壳（遮罩、居中滚动面板与收起按钮）

import 'package:flutter/material.dart';

import '../../theme/app_font_size.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../../theme/diary_palette.dart';
import '../app_pressable.dart';

/// 假面板公共外壳：半透明纸墨遮罩（点击收起）+ 居中可滚动面板 + 底部收起按钮。
class DiaryDecoyPanelFrame extends StatelessWidget {
  const DiaryDecoyPanelFrame({
    super.key,
    required this.onClose,
    required this.child,
  });

  final VoidCallback onClose;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          AppPressable(
            button: false,
            semanticLabel: '收起面板',
            onTap: onClose,
            child: const ColoredBox(color: DiaryPalette.panelScrim),
          ),
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(AppSpacing.spacing5),
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (_) {},
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: DiaryPalette.panelMaxWidth,
                    ),
                    child: Container(
                      padding: const EdgeInsets.all(DiaryPalette.panelPadding),
                      decoration: BoxDecoration(
                        color: DiaryPalette.panelSurface,
                        borderRadius:
                            BorderRadius.circular(DiaryPalette.panelRadius),
                        border: Border.all(
                          color: DiaryPalette.paperEdge,
                          width: 0.8,
                        ),
                        boxShadow: const <BoxShadow>[
                          BoxShadow(
                            color: DiaryPalette.panelShadow,
                            blurRadius: 18,
                            offset: Offset(0, 8),
                          ),
                        ],
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          child,
                          const SizedBox(height: AppSpacing.spacing4),
                          Align(
                            alignment: Alignment.centerRight,
                            child: _PanelCloseButton(onClose: onClose),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PanelCloseButton extends StatelessWidget {
  const _PanelCloseButton({required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return AppPressable(
      key: const Key('decoy-close'),
      semanticLabel: '收起',
      borderRadius: BorderRadius.circular(AppRadius.md),
      onTap: onClose,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.spacing4,
          vertical: AppSpacing.spacing2,
        ),
        decoration: BoxDecoration(
          border: Border.all(color: DiaryPalette.paperEdge),
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        child: const Text(
          '收起',
          style: TextStyle(
            color: DiaryPalette.ink,
            fontSize: AppFontSize.xs,
            fontFamilyFallback: DiaryPalette.serifFallback,
          ),
        ),
      ),
    );
  }
}
