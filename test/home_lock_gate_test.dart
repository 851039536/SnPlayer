// test/home_lock_gate_test.dart — 首页锁屏门禁测试（冷启动门禁、画圈解锁、退后台重锁、时钟与布局）

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/screens/home_lock_gate.dart';
import 'package:sn_player/utils/diary_entry.dart';
import 'package:sn_player/widgets/lock/diary_lock_page.dart';
import 'package:sn_player/widgets/lock/home_lock_overlay.dart';
import 'package:sn_player/widgets/lock/pixel_mural.dart';

void main() {
  testWidgets('首次进入只显示日记页，不构建首页', (tester) async {
    final now = DateTime(2026, 12, 30, 15, 20);
    var initCount = 0;
    await _pumpGate(
      tester,
      readNow: () => now,
      child: _Probe(
        onInit: () => initCount++,
        onDispose: () {},
      ),
    );

    expect(find.byType(HomeLockOverlay), findsOneWidget);
    expect(find.byType(DiaryLockPage), findsOneWidget);
    expect(find.byType(PixelMural), findsOneWidget);
    final entryText =
        tester.widget<Text>(find.byKey(const Key('diary-entry-text'))).data;
    expect(
      DiaryEntryBank.entries.any((entry) => entry.text == entryText),
      isTrue,
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('diary-time'))).data,
      '15:20',
    );
    expect(find.text('轻触画面三次'), findsNothing);
    expect(find.text('HOME'), findsNothing);
    expect(initCount, 0);

    await _disposeTree(tester);
  });

  for (final entry in <String, bool>{'顺时针': true, '逆时针': false}.entries) {
    testWidgets('${entry.key}画一圈即可解锁并显示首页', (tester) async {
      final now = DateTime(2026, 12, 30, 15, 20);
      var initCount = 0;
      var disposeCount = 0;
      await _pumpGate(
        tester,
        readNow: () => now,
        child: _Probe(
          onInit: () => initCount++,
          onDispose: () => disposeCount++,
        ),
      );

      await _drawCircle(tester, clockwise: entry.value);
      expect(find.byType(HomeLockOverlay), findsNothing);
      expect(find.text('HOME'), findsOneWidget);
      expect(initCount, 1);

      await _disposeTree(tester);
      expect(disposeCount, 1);
    });
  }

  testWidgets('画圈过程中点亮萤火，未完成就松手会复位', (tester) async {
    final now = DateTime(2026, 12, 30, 15, 20);
    await _pumpGate(
      tester,
      readNow: () => now,
      child: const _Probe(onInit: _noop, onDispose: _noop),
    );

    const center = Offset(400, 300);
    const radius = 90.0;
    const turns = 0.65;
    const steps = 32;
    final gesture = await tester.startGesture(center + const Offset(radius, 0));
    for (var i = 1; i <= steps; i++) {
      final angle = turns * 2 * math.pi * i / steps;
      await gesture.moveTo(
        center + Offset(math.cos(angle) * radius, math.sin(angle) * radius),
      );
    }
    await tester.pump();
    expect(find.byType(HomeLockOverlay), findsOneWidget);
    expect(
      tester.widget<PixelMural>(find.byType(PixelMural)).progress,
      greaterThan(0),
    );

    await gesture.up();
    await tester.pump();
    expect(find.byType(HomeLockOverlay), findsOneWidget);
    expect(find.text('HOME'), findsNothing);
    expect(tester.widget<PixelMural>(find.byType(PixelMural)).progress, 0);

    await _disposeTree(tester);
  });

  testWidgets('半圈不会解锁', (tester) async {
    final now = DateTime(2026, 12, 30, 15, 20);
    await _pumpGate(
      tester,
      readNow: () => now,
      child: const _Probe(onInit: _noop, onDispose: _noop),
    );

    await _drawCircle(tester, turns: 0.5);
    expect(find.byType(HomeLockOverlay), findsOneWidget);
    expect(find.text('HOME'), findsNothing);

    await _disposeTree(tester);
  });

  testWidgets('横滑和竖滑都不会解锁', (tester) async {
    final now = DateTime(2026, 12, 30, 15, 20);
    await _pumpGate(
      tester,
      readNow: () => now,
      child: const _Probe(onInit: _noop, onDispose: _noop),
    );

    await tester.drag(find.byType(HomeLockOverlay), const Offset(240, 0));
    await tester.pump();
    expect(find.byType(HomeLockOverlay), findsOneWidget);

    await tester.drag(find.byType(HomeLockOverlay), const Offset(0, 240));
    await tester.pump();
    expect(find.byType(HomeLockOverlay), findsOneWidget);
    expect(find.text('HOME'), findsNothing);

    await _disposeTree(tester);
  });

  testWidgets('退后台再回来重新上锁，并保留首页 State', (tester) async {
    final now = DateTime(2026, 12, 30, 15, 20);
    var initCount = 0;
    var disposeCount = 0;
    addTearDown(
      () => tester.binding
          .handleAppLifecycleStateChanged(AppLifecycleState.resumed),
    );
    await _pumpGate(
      tester,
      readNow: () => now,
      child: _Probe(
        onInit: () => initCount++,
        onDispose: () => disposeCount++,
      ),
    );

    await _drawCircle(tester);
    expect(find.text('HOME'), findsOneWidget);
    await tester.tap(find.text('increment'));
    await tester.pump();
    expect(find.text('count=1'), findsOneWidget);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(find.byType(HomeLockOverlay), findsOneWidget);
    expect(find.text('HOME'), findsNothing);
    expect(find.text('HOME', skipOffstage: false), findsOneWidget);
    expect(initCount, 1);
    expect(disposeCount, 0);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.byType(HomeLockOverlay), findsOneWidget);

    await _drawCircle(tester);
    expect(find.text('HOME'), findsOneWidget);
    expect(find.text('count=1'), findsOneWidget);
    expect(initCount, 1);
    expect(disposeCount, 0);

    await _disposeTree(tester);
    expect(disposeCount, 1);
  });

  testWidgets('分钟边界更新时间，回到前台立即校准', (tester) async {
    var now = DateTime(2026, 12, 30, 23, 59, 58);
    addTearDown(
      () => tester.binding
          .handleAppLifecycleStateChanged(AppLifecycleState.resumed),
    );
    await _pumpGate(
      tester,
      readNow: () => now,
      child: const _Probe(onInit: _noop, onDispose: _noop),
    );
    final entryBefore =
        tester.widget<Text>(find.byKey(const Key('diary-entry-text'))).data;
    expect(
      tester.widget<Text>(find.byKey(const Key('diary-time'))).data,
      '23:59',
    );

    now = DateTime(2026, 12, 31, 0, 0);
    await tester.pump(const Duration(seconds: 2));
    expect(
      tester.widget<Text>(find.byKey(const Key('diary-time'))).data,
      '00:00',
    );
    expect(
      tester.widget<Text>(find.byKey(const Key('diary-entry-text'))).data,
      entryBefore,
    );

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    now = DateTime(2026, 12, 31, 0, 5, 30);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.byType(HomeLockOverlay), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const Key('diary-time'))).data,
      '00:05',
    );

    await _disposeTree(tester);
  });

  testWidgets('小屏与横屏布局不溢出', (tester) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final now = DateTime(2026, 12, 30, 15, 20);

    await _pumpGate(
      tester,
      readNow: () => now,
      child: const _Probe(onInit: _noop, onDispose: _noop),
    );
    expect(tester.takeException(), isNull);

    tester.view.physicalSize = const Size(800, 360);
    await tester.pump();
    expect(tester.takeException(), isNull);

    await _disposeTree(tester);
  });

  testWidgets('锁屏提供可读的时间与锁定语义', (tester) async {
    final semantics = tester.ensureSemantics();
    final now = DateTime(2026, 12, 30, 15, 20);

    await _pumpGate(
      tester,
      readNow: () => now,
      child: const _Probe(onInit: _noop, onDispose: _noop),
    );
    expect(find.bySemanticsLabel(RegExp('当前时间')), findsOneWidget);
    expect(find.bySemanticsLabel('首页已锁定'), findsOneWidget);

    semantics.dispose();
    await _disposeTree(tester);
  });

  testWidgets('锁屏态吞掉系统返回，不弹出被遮住的页面', (tester) async {
    final now = DateTime(2026, 12, 30, 15, 20);
    addTearDown(
      () => tester.binding
          .handleAppLifecycleStateChanged(AppLifecycleState.resumed),
    );
    await _pumpGate(
      tester,
      readNow: () => now,
      child: const _PushProbe(),
    );

    // 冷启动锁定：系统返回被门禁吞掉，不退出应用
    expect(await tester.binding.handlePopRoute(), isTrue);

    await _drawCircle(tester);
    await tester.tap(find.text('push'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('PUSHED'), findsOneWidget);

    // 退后台重锁：返回键被吞掉，被遮住的页面不被弹出
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(find.byType(HomeLockOverlay), findsOneWidget);
    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pump();

    await _drawCircle(tester);
    expect(find.text('PUSHED'), findsOneWidget);

    await _disposeTree(tester);
  });
}

void _noop() {}

Future<void> _pumpGate(
  WidgetTester tester, {
  required DateTime Function() readNow,
  required Widget child,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: HomeLockGate(now: readNow, child: child),
    ),
  );
  await tester.pump();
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

Future<void> _disposeTree(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

class _PushProbe extends StatelessWidget {
  const _PushProbe();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: TextButton(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const Scaffold(
                body: Center(child: Text('PUSHED')),
              ),
            ),
          ),
          child: const Text('push'),
        ),
      ),
    );
  }
}

class _Probe extends StatefulWidget {
  const _Probe({required this.onInit, required this.onDispose});

  final VoidCallback onInit;
  final VoidCallback onDispose;

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> {
  int _count = 0;

  @override
  void initState() {
    super.initState();
    widget.onInit();
  }

  @override
  void dispose() {
    widget.onDispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Text('HOME'),
            Text('count=$_count'),
            TextButton(
              onPressed: () => setState(() => _count++),
              child: const Text('increment'),
            ),
          ],
        ),
      ),
    );
  }
}
