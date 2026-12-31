// lib/widgets/lock/fake_system_panel.dart — 锁屏假系统面板（假快捷开关与假通知，仅本地视觉状态）

import 'package:flutter/material.dart';

import '../../theme/app_font_size.dart';
import '../../theme/app_sizes.dart';
import '../../theme/app_spacing.dart';
import '../../theme/diary_palette.dart';
import '../../utils/lock_decoy_data.dart';
import '../app_pressable.dart';
import 'diary_decoy_frame.dart';

/// 假控制中心 + 假通知列表面板。
///
/// 开关与已读状态由外层保留在内存中，不触发任何真实系统操作，也不解锁。
class FakeSystemPanel extends StatelessWidget {
  const FakeSystemPanel({
    super.key,
    required this.toggleStates,
    required this.readNotices,
    required this.onToggle,
    required this.onReadNotice,
    required this.onClose,
  });

  final List<bool> toggleStates;
  final Set<int> readNotices;
  final ValueChanged<int> onToggle;
  final ValueChanged<int> onReadNotice;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return DiaryDecoyPanelFrame(
      key: const Key('decoy-system-panel'),
      onClose: onClose,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          const Text(
            '设备状态',
            style: TextStyle(
              color: DiaryPalette.accent,
              fontSize: AppFontSize.xs,
              fontWeight: FontWeight.w600,
              letterSpacing: 2,
              fontFamilyFallback: DiaryPalette.serifFallback,
            ),
          ),
          const SizedBox(height: AppSpacing.spacing2),
          const Text(
            '电量 ${FakeLockData.batteryPercent}% · '
            '${FakeLockData.networkLabel} · ${FakeLockData.deviceLabel}',
            style: TextStyle(
              color: DiaryPalette.inkSoft,
              fontSize: AppFontSize.xs,
              fontFamilyFallback: DiaryPalette.serifFallback,
            ),
          ),
          const SizedBox(height: AppSpacing.spacing3),
          for (var row = 0; row < 2; row++)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.spacing3),
              child: Row(
                children: <Widget>[
                  for (var column = 0; column < 2; column++)
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.only(
                          right: column == 0 ? AppSpacing.spacing3 : 0,
                        ),
                        child: _buildToggle(row * 2 + column),
                      ),
                    ),
                ],
              ),
            ),
          const Divider(color: DiaryPalette.paperEdge, height: AppSpacing.spacing4),
          const SizedBox(height: AppSpacing.spacing1),
          const Text(
            '通知',
            style: TextStyle(
              color: DiaryPalette.accent,
              fontSize: AppFontSize.xs,
              fontWeight: FontWeight.w600,
              letterSpacing: 2,
              fontFamilyFallback: DiaryPalette.serifFallback,
            ),
          ),
          const SizedBox(height: AppSpacing.spacing2),
          for (var i = 0; i < FakeLockData.notices.length; i++)
            _buildNotice(i),
        ],
      ),
    );
  }

  Widget _buildToggle(int index) {
    final toggle = FakeLockData.toggles[index];
    final enabled = index < toggleStates.length && toggleStates[index];
    return AppPressable(
      key: Key('fake-toggle-$index'),
      semanticLabel: '${toggle.name}${enabled ? '已开启' : '已关闭'}',
      selected: enabled,
      borderRadius: BorderRadius.circular(DiaryPalette.panelRadius),
      onTap: () => onToggle(index),
      child: Container(
        padding: const EdgeInsets.all(AppSpacing.spacing3),
        decoration: BoxDecoration(
          color: enabled
              ? DiaryPalette.toggleOn.withAlpha(30)
              : DiaryPalette.toggleOff.withAlpha(40),
          borderRadius: BorderRadius.circular(DiaryPalette.panelRadius),
          border: Border.all(
            color: enabled
                ? DiaryPalette.toggleOn
                : DiaryPalette.toggleOff,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              toggle.name,
              style: const TextStyle(
                color: DiaryPalette.ink,
                fontSize: AppFontSize.compact,
                fontWeight: FontWeight.w600,
                fontFamilyFallback: DiaryPalette.serifFallback,
              ),
            ),
            const SizedBox(height: AppSpacing.spacing1),
            Text(
              enabled ? '已开启' : '已关闭',
              style: const TextStyle(
                color: DiaryPalette.inkSoft,
                fontSize: AppFontSize.xs,
                fontFamilyFallback: DiaryPalette.serifFallback,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNotice(int index) {
    final notice = FakeLockData.notices[index];
    final read = readNotices.contains(index);
    final titleColor =
        read ? DiaryPalette.inkSoft : DiaryPalette.ink;
    return AppPressable(
      key: Key('fake-notice-$index'),
      semanticLabel: '${notice.title}${read ? '已读' : '未读'}',
      button: false,
      borderRadius: BorderRadius.circular(DiaryPalette.panelRadius),
      onTap: () => onReadNotice(index),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.spacing2),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.only(
                top: AppSpacing.spacing2,
                right: AppSpacing.spacing3,
              ),
              child: Container(
                width: AppSizes.statusDot,
                height: AppSizes.statusDot,
                decoration: BoxDecoration(
                  color: read
                      ? DiaryPalette.toggleOff
                      : DiaryPalette.noticeUnread,
                  shape: BoxShape.circle,
                ),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          notice.title,
                          style: TextStyle(
                            color: titleColor,
                            fontSize: AppFontSize.compact,
                            fontWeight: FontWeight.w600,
                            fontFamilyFallback: DiaryPalette.serifFallback,
                          ),
                        ),
                      ),
                      Text(
                        notice.time,
                        style: const TextStyle(
                          color: DiaryPalette.inkSoft,
                          fontSize: AppFontSize.xs,
                          fontFamilyFallback: DiaryPalette.serifFallback,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.spacing1),
                  Text(
                    notice.body,
                    style: const TextStyle(
                      color: DiaryPalette.inkSoft,
                      fontSize: AppFontSize.xs,
                      height: 1.5,
                      fontFamilyFallback: DiaryPalette.serifFallback,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
