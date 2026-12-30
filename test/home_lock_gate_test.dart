// test/home_lock_gate_test.dart — 首页锁屏门禁测试（冷启动门禁、三击解锁、退后台重锁、时钟与布局）

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/screens/home_lock_gate.dart';
import 'package:sn_player/widgets/lock/home_lock_overlay.dart';
import 'package:sn_player/widgets/lock/pixel_clock.dart';
import 'package:sn_player/widgets/lock/pixel_mural.dart';

void main() {
  testWidgets('首次进入只显示壁画与时间，不构建首页', (tester) async {
    var now = DateTime(2026, 12, 30, 15, 20);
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
    expect(find.byType(PixelMural), findsOneWidget);
    expect(find.byType(PixelClock), findsOneWidget);
    expect(tester.widget<PixelClock>(find.byType(PixelClock)).now, now);
    expect(find.text('轻触画面三次'), findsOneWidget);
    expect(find.text('HOME'), findsNothing);
    expect(initCount, 0);

    await _disposeTree(tester);
  });

  testWidgets('800ms 内连续三击解锁并显示首页', (tester) async {
    var now = DateTime(2026, 12, 30, 15, 20);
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

    now = now.add(const Duration(milliseconds: 300));
    await _tapLock(tester);
    expect(find.byType(HomeLockOverlay), findsOneWidget);
    expect(tester.widget<PixelMural>(find.byType(PixelMural)).progress, 1);

    now = now.add(const Duration(milliseconds: 300));
    await _tapLock(tester);
    expect(find.byType(HomeLockOverlay), findsOneWidget);
    expect(tester.widget<PixelMural>(find.byType(PixelMural)).progress, 2);

    now = now.add(const Duration(milliseconds: 300));
    await _tapLock(tester);
    expect(find.byType(HomeLockOverlay), findsNothing);
    expect(find.text('HOME'), findsOneWidget);
    expect(initCount, 1);

    await _disposeTree(tester);
    expect(disposeCount, 1);
  });

  testWidgets('相邻点击超过 800ms 会重新计数，不会误解锁', (tester) async {
    var now = DateTime(2026, 12, 30, 15, 20);
    var initCount = 0;
    await _pumpGate(
      tester,
      readNow: () => now,
      child: _Probe(
        onInit: () => initCount++,
        onDispose: () {},
      ),
    );

    for (var i = 0; i < 3; i++) {
      now = now.add(const Duration(milliseconds: 900));
      await _tapLock(tester);
      expect(find.byType(HomeLockOverlay), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 900));
      expect(tester.widget<PixelMural>(find.byType(PixelMural)).progress, 0);
    }

    expect(find.byType(HomeLockOverlay), findsOneWidget);
    expect(find.text('HOME'), findsNothing);
    expect(initCount, 0);

    await _disposeTree(tester);
  });

  testWidgets('退后台再回来重新上锁，并保留首页 State', (tester) async {
    var now = DateTime(2026, 12, 30, 15, 20);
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

    await _unlock(
        tester, () => now = now.add(const Duration(milliseconds: 300)));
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

    await _unlock(
        tester, () => now = now.add(const Duration(milliseconds: 300)));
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
    expect(tester.widget<PixelClock>(find.byType(PixelClock)).now, now);

    now = DateTime(2026, 12, 31, 0, 0);
    await tester.pump(const Duration(seconds: 2));
    expect(tester.widget<PixelClock>(find.byType(PixelClock)).now, now);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    now = DateTime(2026, 12, 31, 0, 5, 30);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(find.byType(HomeLockOverlay), findsOneWidget);
    expect(tester.widget<PixelClock>(find.byType(PixelClock)).now, now);

    await _disposeTree(tester);
  });

  testWidgets('小屏与横屏布局不溢出', (tester) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var now = DateTime(2026, 12, 30, 15, 20);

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
    var now = DateTime(2026, 12, 30, 15, 20);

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

Future<void> _tapLock(WidgetTester tester) async {
  await tester.tapAt(tester.getCenter(find.byType(HomeLockOverlay)));
  await tester.pump();
}

Future<void> _unlock(WidgetTester tester, void Function() advanceNow) async {
  for (var i = 0; i < 3; i++) {
    advanceNow();
    await _tapLock(tester);
  }
}

Future<void> _disposeTree(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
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
