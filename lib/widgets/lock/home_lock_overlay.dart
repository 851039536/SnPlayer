// lib/widgets/lock/home_lock_overlay.dart — 首页假日记本锁屏覆盖层（随机手记、纸张与画圈解锁组合）

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/diary_palette.dart';
import '../../utils/diary_entry.dart';
import 'circle_unlock.dart';
import 'diary_lock_page.dart';

/// 全屏首页锁屏覆盖层。
///
/// 每次锁屏展示会随机挑选一条假日记手记；分钟刷新只更新时间，
/// 不会重新抽签。重新上锁时由外层重建本组件，因此会换一条手记。
class HomeLockOverlay extends StatefulWidget {
  const HomeLockOverlay({
    super.key,
    required this.now,
    required this.onUnlocked,
    this.diary,
  });

  /// 当前展示时间（由门禁按整分钟刷新）。
  final DateTime now;

  final VoidCallback onUnlocked;

  /// 可注入固定日记数据，便于测试与预览；生产环境随机抽取。
  final DiaryPageData? diary;

  @override
  State<HomeLockOverlay> createState() => _HomeLockOverlayState();
}

class _HomeLockOverlayState extends State<HomeLockOverlay> {
  late final DiaryPageData _diary;

  @override
  void initState() {
    super.initState();
    _diary = widget.diary ?? DiaryPageData.random();
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: DiaryPalette.paper,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.dark.copyWith(
          statusBarColor: Colors.transparent,
          systemNavigationBarColor: DiaryPalette.paper,
          systemNavigationBarDividerColor: Colors.transparent,
        ),
        child: CircleUnlock(
          onUnlocked: widget.onUnlocked,
          builder: (context, progress) {
            return DiaryLockPage(
              now: widget.now,
              data: _diary,
              progress: progress,
            );
          },
        ),
      ),
    );
  }
}
