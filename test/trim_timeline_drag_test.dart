// test/trim_timeline_drag_test.dart — 裁剪时间轴指针拖动回归（不跳变/跟手/松手提交/尾帧补发/两行提示不抖动/节流器）

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/models/video_crop_range.dart';
import 'package:sn_player/utils/coalescing_throttle.dart';
import 'package:sn_player/widgets/video_tools/trim_range_bar.dart';

class _Recorder {
  final previews = <VideoCropRange>[];
  final ranges = <VideoCropRange>[];
  final seeks = <int>[];
  int commitCount = 0;
  int dragStartCount = 0;
  int pauseCount = 0;
}

Widget _bar({
  required _Recorder rec,
  int durationMs = 100000,
  int startMs = 10000,
  int endMs = 80000,
  int positionMs = 0,
  bool fineTwoRows = false,
  bool pauseOnScrub = false,
}) {
  return MaterialApp(
    home: Scaffold(
      body: Center(
        child: SizedBox(
          width: 400,
          child: TrimRangeBar(
            durationMs: durationMs,
            startMs: startMs,
            endMs: endMs,
            positionMs: positionMs,
            fineTwoRows: fineTwoRows,
            pauseOnScrub: pauseOnScrub,
            onRangeChanged: rec.ranges.add,
            onRangePreview: rec.previews.add,
            onRangeCommitted: () => rec.commitCount++,
            onDragStarted: () => rec.dragStartCount++,
            onSeek: rec.seeks.add,
            onRequestPause: () => rec.pauseCount++,
          ),
        ),
      ),
    ),
  );
}

void main() {
  // 宽度 400、时长 100s：单行 250ms/px；两行每行 50000ms → 125ms/px
  testWidgets('按下握柄不跳变，越过阈值后按全程位移跟手，松手只提交一次', (tester) async {
    final rec = _Recorder();
    await tester.pumpWidget(_bar(rec: rec));
    final origin = tester.getTopLeft(find.byType(TrimRangeBar));
    // 起点锚点在 x=40，抓在握柄中心 x=36
    final gesture = await tester.startGesture(origin + const Offset(36, 10));
    await tester.pump();
    expect(rec.previews, isEmpty);
    expect(rec.seeks, isEmpty);

    // 未越过 touch slop：不产生任何回调
    await gesture.moveBy(const Offset(12, 0));
    await tester.pump();
    expect(rec.previews, isEmpty);
    expect(rec.seeks, isEmpty);
    expect(rec.ranges, isEmpty);

    // 累计 20px：按按下点到当前的全程位移计算（10000 + 20*250 = 15000）
    await gesture.moveBy(const Offset(8, 0));
    await tester.pump();
    expect(rec.previews.last.startMs, 15000);
    expect(rec.previews.last.endMs, 80000);
    expect(rec.seeks.first, 15000);

    // 继续拖动 40px（累计 60px → 25000）；拖动期间不提交工作流
    await gesture.moveBy(const Offset(40, 0));
    await tester.pump();
    expect(rec.previews.last.startMs, 25000);
    expect(rec.ranges, isEmpty);

    // 手指停住：冷却窗口结束后补发最新 seek，无需等到松手
    await tester.pump(const Duration(milliseconds: 100));
    expect(rec.seeks.last, 25000);

    await gesture.up();
    await tester.pump();
    expect(rec.ranges.length, 1);
    expect(rec.ranges.single.startMs, 25000);
    expect(rec.ranges.single.endMs, 80000);
    expect(rec.commitCount, 1);
    expect(rec.dragStartCount, 1);
    expect(rec.seeks.last, 25000);
  });

  testWidgets('抓在握柄命中区边缘时保留按下偏移，不吸到手指位置', (tester) async {
    final rec = _Recorder();
    await tester.pumpWidget(_bar(rec: rec));
    final origin = tester.getTopLeft(find.byType(TrimRangeBar));
    // 起点锚点 x=40，按下点 x=60（偏移 +20px）
    final gesture = await tester.startGesture(origin + const Offset(60, 10));
    await gesture.moveBy(const Offset(20, 0));
    await tester.pump();
    // 手指到 x=80，扣除偏移 20px → 等效锚点 60 → 15000（而非绝对映射的 20000）
    expect(rec.previews.last.startMs, 15000);
    await gesture.up();
    await tester.pump();
    expect(rec.ranges.single.startMs, 15000);
  });

  testWidgets('两行精细模式：微调提示以浮层显示，不改变时间轴高度', (tester) async {
    final rec = _Recorder();
    await tester.pumpWidget(
      _bar(rec: rec, fineTwoRows: true, startMs: 0, endMs: 100000),
    );
    final idleHeight = tester.getSize(find.byType(TrimRangeBar)).height;
    expect(idleHeight, 88);
    final origin = tester.getTopLeft(find.byType(TrimRangeBar));
    // 起点在首行左边缘 x=0
    final gesture = await tester.startGesture(origin + const Offset(2, 10));
    await gesture.moveBy(const Offset(32, 0));
    await tester.pump();
    expect(rec.previews.last.startMs, 0 + 32 * 125);
    expect(find.textContaining('正在第 1 行微调'), findsOneWidget);
    expect(tester.getSize(find.byType(TrimRangeBar)).height, idleHeight);
    await gesture.up();
    await tester.pump();
    expect(find.textContaining('正在第 1 行微调'), findsNothing);
    expect(tester.getSize(find.byType(TrimRangeBar)).height, idleHeight);
  });

  testWidgets('纵向占优的手势不触发裁剪拖动，留给外层滚动', (tester) async {
    final rec = _Recorder();
    await tester.pumpWidget(_bar(rec: rec));
    final origin = tester.getTopLeft(find.byType(TrimRangeBar));
    final gesture = await tester.startGesture(origin + const Offset(36, 10));
    await gesture.moveBy(const Offset(4, 40));
    await tester.pump();
    expect(rec.previews, isEmpty);
    expect(rec.seeks, isEmpty);
    expect(rec.ranges, isEmpty);
    await gesture.up();
    await tester.pump();
    expect(rec.ranges, isEmpty);
    expect(rec.seeks, isEmpty);
  });

  testWidgets('指针被系统取消时按当前拖动值提交一次', (tester) async {
    final rec = _Recorder();
    await tester.pumpWidget(_bar(rec: rec));
    final origin = tester.getTopLeft(find.byType(TrimRangeBar));
    final gesture = await tester.startGesture(origin + const Offset(36, 10));
    await gesture.moveBy(const Offset(20, 0));
    await tester.pump();
    expect(rec.previews.last.startMs, 15000);
    await gesture.cancel();
    await tester.pump();
    expect(rec.ranges.length, 1);
    expect(rec.ranges.single.startMs, 15000);
    expect(rec.seeks.last, 15000);
  });

  testWidgets('轻触轨道定位并支持定位前暂停', (tester) async {
    final rec = _Recorder();
    await tester.pumpWidget(_bar(rec: rec, pauseOnScrub: true));
    final origin = tester.getTopLeft(find.byType(TrimRangeBar));
    final gesture = await tester.startGesture(origin + const Offset(100, 10));
    await gesture.up();
    await tester.pump();
    expect(rec.seeks, [25000]);
    expect(rec.pauseCount, 1);
    expect(rec.ranges, isEmpty);
  });

  testWidgets('节流器：首帧立即发送，冷却期合并最新值并在窗口结束补发，flush 立即补发', (
    tester,
  ) async {
    final emitted = <int>[];
    final throttle = CoalescingThrottle<int>(
      interval: const Duration(milliseconds: 80),
      onEmit: emitted.add,
    );
    throttle.submit(1);
    expect(emitted, [1]);
    throttle.submit(2);
    throttle.submit(3);
    await tester.pump(const Duration(milliseconds: 50));
    expect(emitted, [1]);
    await tester.pump(const Duration(milliseconds: 40));
    expect(emitted, [1, 3]);
    throttle.submit(4);
    throttle.submit(5);
    throttle.flush();
    expect(emitted, [1, 3, 5]);
    // flush 后冷却窗口已结束，下一次提交立即发出
    throttle.submit(6);
    expect(emitted, [1, 3, 5, 6]);
    throttle.submit(7);
    throttle.cancel();
    await tester.pump(const Duration(milliseconds: 200));
    expect(emitted, [1, 3, 5, 6]);
    throttle.dispose();
  });
}
