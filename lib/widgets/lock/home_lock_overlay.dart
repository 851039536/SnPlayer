// lib/widgets/lock/home_lock_overlay.dart — 首页假日记本锁屏覆盖层（假交互反馈 + 画圈解锁）

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../theme/diary_palette.dart';
import '../../utils/diary_entry.dart';
import '../../utils/lock_decoy_data.dart';
import 'circle_unlock.dart';
import 'diary_decoy_panels.dart';
import 'diary_lock_page.dart';
import 'fake_system_panel.dart';

enum _DecoyPanel { photo, weather, entry, system }

/// 全屏首页锁屏覆盖层。
///
/// 每次锁屏展示会随机挑选一本连续假日记；分钟刷新只更新时间，
/// 不会重新抽签。重新上锁时由外层重建本组件，因此会换一本新日记并复位假象状态。
/// 所有点击、翻页与假系统面板只产生本地假反馈，唯一进入应用的方式是画圈解锁。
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
  late final DiaryBook _book;
  late int _pageIndex;
  late final List<bool> _toggleStates;
  final Set<int> _readNotices = <int>{};
  _DecoyPanel? _panel;
  int _pageDirection = 0;
  Offset? _inkPosition;
  int _inkToken = 0;

  @override
  void initState() {
    super.initState();
    final injected = widget.diary;
    if (injected != null) {
      _book = DiaryBook(
        pages: <DiaryPageData>[injected],
        initialIndex: 0,
      );
    } else {
      _book = DiaryBook.random();
    }
    _pageIndex = _book.initialIndex;
    _toggleStates = List<bool>.generate(
      FakeLockData.toggles.length,
      (index) => index == 0 || index == FakeLockData.toggles.length - 1,
    );
  }

  void _openPanel(_DecoyPanel panel) {
    setState(() => _panel = panel);
  }

  void _closePanel() {
    if (_panel == null) {
      return;
    }
    setState(() => _panel = null);
  }

  void _handleHorizontalSwipe(int direction) {
    if (_panel != null) {
      return;
    }
    final nextIndex = _pageIndex + direction;
    if (nextIndex < 0 || nextIndex >= _book.pages.length) {
      return;
    }
    setState(() {
      _pageIndex = nextIndex;
      _pageDirection = direction;
    });
  }

  void _handleWrongGesture(Offset position) {
    setState(() {
      _inkPosition = position;
      _inkToken++;
    });
  }

  void _handleToggle(int index) {
    if (index < 0 || index >= _toggleStates.length) {
      return;
    }
    setState(() => _toggleStates[index] = !_toggleStates[index]);
  }

  void _handleReadNotice(int index) {
    setState(() => _readNotices.add(index));
  }

  Widget _buildPanel(DiaryPageData page, int progress) {
    final panel = _panel;
    if (panel == null) {
      return const SizedBox.shrink();
    }
    switch (panel) {
      case _DecoyPanel.photo:
        return DiaryPhotoViewerPanel(
          data: page,
          progress: progress,
          now: widget.now,
          onClose: _closePanel,
        );
      case _DecoyPanel.weather:
        return DiaryWeatherPanel(
          weather: page.entry.weather,
          onClose: _closePanel,
        );
      case _DecoyPanel.entry:
        return DiaryEntryPanel(data: page, onClose: _closePanel);
      case _DecoyPanel.system:
        return FakeSystemPanel(
          toggleStates: _toggleStates,
          readNotices: _readNotices,
          onToggle: _handleToggle,
          onReadNotice: _handleReadNotice,
          onClose: _closePanel,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final page = _book.pages[_pageIndex];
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
          onHorizontalSwipe: _handleHorizontalSwipe,
          onWrongGesture: _handleWrongGesture,
          builder: (context, progress) {
            return Stack(
              fit: StackFit.expand,
              children: <Widget>[
                DiaryLockPage(
                  now: widget.now,
                  data: page,
                  progress: progress,
                  totalPages: _book.pages.length,
                  pageDirection: _pageDirection,
                  inkPosition: _inkPosition,
                  inkToken: _inkToken,
                  onPhotoTap: () => _openPanel(_DecoyPanel.photo),
                  onWeatherTap: () => _openPanel(_DecoyPanel.weather),
                  onEntryTap: () => _openPanel(_DecoyPanel.entry),
                  onSystemTap: () => _openPanel(_DecoyPanel.system),
                ),
                if (_panel != null) _buildPanel(page, progress),
              ],
            );
          },
        ),
      ),
    );
  }
}
