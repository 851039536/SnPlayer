// test/lock_decoy_test.dart — 首页锁屏假象交互测试（点击/翻页/假面板不解锁，仅正确画圈解锁）

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/screens/home_lock_gate.dart';
import 'package:sn_player/utils/diary_entry.dart';
import 'package:sn_player/utils/lock_decoy_data.dart';
import 'package:sn_player/widgets/app_pressable.dart';
import 'package:sn_player/widgets/lock/diary_ink_ripple.dart';
import 'package:sn_player/widgets/lock/home_lock_overlay.dart';

void main() {
  group('假日记数据', () {
    test('DiaryBook 生成连续页码且初始停在中间', () {
      for (var seed = 0; seed < 20; seed++) {
        final book = DiaryBook.random(random: math.Random(seed));
        expect(book.pages.length, 5);
        expect(book.initialIndex, 2);
        expect(book.canGoPrevious(book.initialIndex), isTrue);
        expect(book.canGoNext(book.initialIndex), isTrue);
        expect(book.canGoPrevious(0), isFalse);
        expect(book.canGoNext(book.pages.length - 1), isFalse);
        for (var i = 0; i < book.pages.length; i++) {
          expect(book.pages[i].pageNumber, inInclusiveRange(23, 198));
          expect(book.pages[i].caption.trim(), isNotEmpty);
          if (i > 0) {
            expect(
              book.pages[i].pageNumber,
              book.pages[i - 1].pageNumber + 1,
            );
          }
        }
      }
    });

    test('假天气与假地点数据完整', () {
      for (final weather in <String>['晴', '多云', '小雨', '阴', '有风', '未知']) {
        final detail = FakeLockData.weatherFor(weather);
        expect(detail.temperature.trim(), isNotEmpty);
        expect(detail.range.trim(), isNotEmpty);
        expect(detail.wind.trim(), isNotEmpty);
        expect(detail.tomorrow.trim(), isNotEmpty);
      }
      expect(FakeLockData.placeFor(49).trim(), isNotEmpty);
    });
  });

  testWidgets('点击照片、天气、正文只打开假面板并可收起，不解锁', (tester) async {
    await _pumpGate(tester);
    final overlayFinder = find.byType(HomeLockOverlay);
    expect(overlayFinder, findsOneWidget);

    final taps = <String, String>{
      'diary-photo-tap': 'decoy-photo-panel',
      'diary-weather-tap': 'decoy-weather-panel',
      'diary-entry-tap': 'decoy-entry-panel',
    };
    for (final entry in taps.entries) {
      await tester.tap(find.byKey(Key(entry.key)));
      await tester.pump();
      expect(find.byKey(Key(entry.value)), findsOneWidget);
      expect(overlayFinder, findsOneWidget);
      expect(find.text('HOME'), findsNothing);

      await _tapScrim(tester);
      expect(find.byKey(Key(entry.value)), findsNothing);
      expect(overlayFinder, findsOneWidget);
      expect(find.text('HOME'), findsNothing);
    }

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('假系统面板的开关与通知点击只改本地状态，不解锁', (tester) async {
    await _pumpGate(tester);
    await tester.tap(find.byKey(const Key('diary-system-tap')));
    await tester.pump();
    expect(find.byKey(const Key('decoy-system-panel')), findsOneWidget);

    final before = tester
        .widget<AppPressable>(find.byKey(const Key('fake-toggle-1')))
        .selected;
    await tester.ensureVisible(find.byKey(const Key('fake-toggle-1')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('fake-toggle-1')));
    await tester.pump();
    final after = tester
        .widget<AppPressable>(find.byKey(const Key('fake-toggle-1')))
        .selected;
    expect(after, !before);
    expect(find.byType(HomeLockOverlay), findsOneWidget);
    expect(find.text('HOME'), findsNothing);

    await tester.ensureVisible(find.byKey(const Key('fake-notice-0')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('fake-notice-0')));
    await tester.pump();
    expect(find.byType(HomeLockOverlay), findsOneWidget);
    expect(find.text('HOME'), findsNothing);

    await _tapScrim(tester);
    expect(find.byKey(const Key('decoy-system-panel')), findsNothing);
    expect(find.byType(HomeLockOverlay), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('横滑翻页只切换假日记页，竖滑不翻页且都不解锁', (tester) async {
    await _pumpGate(tester);
    final initialPage = _readPageNumber(tester);
    final initialEntry = _readEntryText(tester);
    final pageLabel =
        tester.widget<Text>(find.byKey(const Key('diary-page-number'))).data!;
    expect(pageLabel, contains('共 5 页'));

    await tester.drag(find.byType(HomeLockOverlay), const Offset(-240, 0));
    await tester.pumpAndSettle();
    expect(find.byType(HomeLockOverlay), findsOneWidget);
    expect(find.text('HOME'), findsNothing);
    expect(_readPageNumber(tester), initialPage + 1);
    expect(_readEntryText(tester), isNot(initialEntry));

    await tester.drag(find.byType(HomeLockOverlay), const Offset(240, 0));
    await tester.pumpAndSettle();
    expect(_readPageNumber(tester), initialPage);

    // 往回翻到第一页后再滑仍停在第一页
    for (var i = 0; i < 5; i++) {
      final before = _readPageNumber(tester);
      await tester.drag(find.byType(HomeLockOverlay), const Offset(240, 0));
      await tester.pumpAndSettle();
      if (_readPageNumber(tester) == before) {
        break;
      }
    }
    final firstPage = _readPageNumber(tester);
    await tester.drag(find.byType(HomeLockOverlay), const Offset(240, 0));
    await tester.pumpAndSettle();
    expect(_readPageNumber(tester), firstPage);
    expect(find.byType(HomeLockOverlay), findsOneWidget);
    expect(find.text('HOME'), findsNothing);

    final pageBeforeVertical = _readPageNumber(tester);
    await tester.drag(find.byType(HomeLockOverlay), const Offset(0, 220));
    await tester.pumpAndSettle();
    expect(_readPageNumber(tester), pageBeforeVertical);
    expect(find.text('HOME'), findsNothing);

    // 一路向前滑到头，仍不解锁
    for (var i = 0; i < 6; i++) {
      await tester.drag(find.byType(HomeLockOverlay), const Offset(-240, 0));
      await tester.pumpAndSettle();
    }
    expect(find.byType(HomeLockOverlay), findsOneWidget);
    expect(find.text('HOME'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('假面板打开时画圈仍可解锁', (tester) async {
    await _pumpGate(tester);
    await tester.tap(find.byKey(const Key('diary-entry-tap')));
    await tester.pump();
    expect(find.byKey(const Key('decoy-entry-panel')), findsOneWidget);

    await _drawCircle(tester);
    expect(find.byType(HomeLockOverlay), findsNothing);
    expect(find.text('HOME'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('翻页后画圈仍可解锁', (tester) async {
    await _pumpGate(tester);
    await tester.drag(find.byType(HomeLockOverlay), const Offset(-240, 0));
    await tester.pumpAndSettle();
    expect(find.byType(HomeLockOverlay), findsOneWidget);

    await _drawCircle(tester, clockwise: false);
    expect(find.byType(HomeLockOverlay), findsNothing);
    expect(find.text('HOME'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('错误手势只给墨迹反馈，不出现解锁字样也不解锁', (tester) async {
    await _pumpGate(tester);
    await _drawCircle(tester, turns: 0.5);
    expect(find.byType(HomeLockOverlay), findsOneWidget);
    expect(find.text('HOME'), findsNothing);
    expect(find.byType(DiaryInkRipple), findsOneWidget);
    expect(find.textContaining('解锁'), findsNothing);
    expect(find.textContaining('锁定'), findsNothing);

    await tester.pumpAndSettle();
    expect(find.byType(HomeLockOverlay), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('退后台重锁后假象状态复位，无残留面板', (tester) async {
    addTearDown(
      () => tester.binding
          .handleAppLifecycleStateChanged(AppLifecycleState.resumed),
    );
    await _pumpGate(tester);
    await tester.drag(find.byType(HomeLockOverlay), const Offset(-240, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('diary-weather-tap')));
    await tester.pump();
    expect(find.byKey(const Key('decoy-weather-panel')), findsOneWidget);

    await _drawCircle(tester);
    expect(find.text('HOME'), findsOneWidget);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(find.byType(HomeLockOverlay), findsOneWidget);
    expect(find.text('HOME'), findsNothing);
    expect(find.byKey(const Key('decoy-weather-panel')), findsNothing);
    expect(find.byKey(const Key('decoy-entry-panel')), findsNothing);
    expect(find.textContaining('解锁失败'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}

Future<void> _pumpGate(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(
      home: HomeLockGate(
        now: () => DateTime(2026, 12, 31, 15, 20),
        child: const Scaffold(body: Center(child: Text('HOME'))),
      ),
    ),
  );
  await tester.pump();
}

Future<void> _tapScrim(WidgetTester tester) async {
  await tester.tapAt(const Offset(8, 8));
  await tester.pump();
}

int _readPageNumber(WidgetTester tester) {
  final text =
      tester.widget<Text>(find.byKey(const Key('diary-page-number'))).data!;
  return int.parse(RegExp(r'\d+').firstMatch(text)!.group(0)!);
}

String _readEntryText(WidgetTester tester) {
  return tester
      .widget<Text>(find.byKey(const Key('diary-entry-text')))
      .data!;
}

Future<void> _drawCircle(
  WidgetTester tester, {
  bool clockwise = true,
  double turns = 1.0,
}) async {
  const center = Offset(400, 300);
  const radius = 90.0;
  const steps = 48;
  final direction = clockwise ? 1.0 : -1.0;
  final gesture = await tester.startGesture(center + const Offset(radius, 0));
  for (var i = 1; i <= steps; i++) {
    final angle = direction * turns * 2 * math.pi * i / steps;
    await gesture.moveTo(
      center + Offset(math.cos(angle) * radius, math.sin(angle) * radius),
    );
  }
  await gesture.up();
  await tester.pump();
}
