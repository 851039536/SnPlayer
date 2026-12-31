// test/trim_panel_layout_test.dart — 裁剪面板窄屏布局回归（取点/主操作按钮完整可见、主按钮等高、无溢出）

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/models/video_item.dart';
import 'package:sn_player/models/video_tool_options.dart';
import 'package:sn_player/theme/app_sizes.dart';
import 'package:sn_player/widgets/video_tools/trim_range_bar.dart';
import 'package:sn_player/widgets/video_tools/trim_range_row.dart';
import 'package:sn_player/widgets/video_tools/video_tools_trim_panel.dart';

VideoItem _source() {
  return VideoItem(
    id: 'trim-panel',
    encPath: 'C:/lock/sn3_trim.enc',
    displayName: 'dji_fly_20260217_001930_041.mp4',
    folderName: 'f',
    fileSize: 230058000,
    encryptedAt: DateTime(2026, 1, 1),
    mediaExtension: 'mp4',
  );
}

Future<void> _pumpPanel(
  WidgetTester tester, {
  required double width,
  double textScale = 1.0,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
        ),
        child: child!,
      ),
      home: Scaffold(
        body: SingleChildScrollView(
          child: SizedBox(
            width: width,
            child: VideoToolsTrimPanel(
              source: _source(),
              controller: null,
              loading: false,
              error: null,
              switchError: null,
              playing: false,
              positionMs: 1000,
              durationMs: 109000,
              trimStartMs: 0,
              trimEndMs: 109000,
              fineTwoRows: false,
              pauseOnScrub: false,
              keyboardShortcuts: false,
              stepSeconds: 5,
              trimError: null,
              trimNotice: '',
              keyframeNotice: null,
              cutDisabledReason: null,
              canCut: true,
              processing: false,
              trimMode: VideoTrimMode.fast,
              onTrimModeChanged: (_) {},
              onRangeChanged: (_) {},
              onRangeCommitted: () {},
              onPauseOnScrubChanged: (_) {},
              onFineTrimRowChanged: (_) {},
              onKeyboardShortcutsChanged: (_) {},
              onStepSecondsChanged: (_) {},
              onNudge: (_) {},
              onSnapStart: () {},
              onSnapEnd: () {},
              onSeek: (_) {},
              onRequestPause: () {},
              onTogglePlay: () {},
              onReplace: () {},
              onClear: () {},
              onCut: () {},
              onSelectWhole: () {},
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  const cases = [
    (label: '392.7dp 手机', width: 392.7 - 24 - 2),
    (label: '360dp 手机', width: 360.0 - 24 - 2),
  ];
  for (final c in cases) {
    testWidgets('${c.label}：取点/主操作按钮完整可见且主按钮达到触控高度', (tester) async {
      await _pumpPanel(tester, width: c.width, textScale: 1.0);
      expect(tester.takeException(), isNull);
      final panel = tester.getRect(find.byType(VideoToolsTrimPanel));
      for (final label in ['设为起点', '设为终点', '裁切到列表', '选择整段']) {
        final rect = tester.getRect(find.text(label));
        expect(rect.left, greaterThanOrEqualTo(panel.left));
        expect(rect.right, lessThanOrEqualTo(panel.right));
      }
      final cutButton = tester.getSize(
        find.widgetWithText(FilledButton, '裁切到列表'),
      );
      expect(cutButton.height, greaterThanOrEqualTo(44));
      final wholeButton = tester.getSize(
        find.widgetWithText(OutlinedButton, '选择整段'),
      );
      expect(wholeButton.height, cutButton.height, reason: '主次操作按钮等高');
    });
  }

  testWidgets('帮助按钮展示快速/精确区别与时间轴操作说明', (tester) async {
    await _pumpPanel(tester, width: 392.7 - 24 - 2);
    expect(find.textContaining('快速模式按关键帧切割'), findsNothing);
    expect(find.textContaining('拖动手柄改范围并预览'), findsNothing);
    await tester.tap(find.byTooltip('裁剪说明'));
    await tester.pumpAndSettle();
    expect(find.text('裁剪说明'), findsOneWidget);
    expect(find.textContaining('按关键帧切割、不重编码'), findsOneWidget);
    expect(find.textContaining('逐帧重编码'), findsOneWidget);
    expect(find.textContaining('拖动手柄改范围并预览'), findsOneWidget);
  });

  testWidgets('模式/快速/精确/帮助与起止时长在同一行，且无输入框', (tester) async {
    await _pumpPanel(tester, width: 360.0 - 24 - 2);
    expect(tester.takeException(), isNull);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('模式'), findsOneWidget);
    expect(find.text('快速'), findsOneWidget);
    expect(find.text('精确'), findsOneWidget);
    expect(find.text('0 秒 → 1 分 49 秒'), findsOneWidget);
    final rowY = tester.getCenter(find.text('模式')).dy;
    for (final label in ['快速', '精确']) {
      expect((tester.getCenter(find.text(label)).dy - rowY).abs(), lessThan(4));
    }
    expect(
      (tester.getCenter(find.byTooltip('裁剪说明')).dy - rowY).abs(),
      lessThan(4),
    );
    expect(
      (tester
                  .getCenter(find.text('0 秒 → 1 分 49 秒'))
                  .dy -
              rowY)
          .abs(),
      lessThan(4),
    );
  });

  testWidgets('时间轴减高约 1/3，工具条按钮放大并垂直居中', (tester) async {
    await _pumpPanel(tester, width: 392.7 - 24 - 2);
    expect(tester.takeException(), isNull);
    expect(TrimTimelineMetrics.rowHeight, 44);
    expect(tester.getSize(find.byType(TrimRangeBar)).height, 44);

    final back = find.byTooltip('后退 5 秒');
    final forward = find.byTooltip('前进 5 秒');
    final snapStart = find.widgetWithText(TextButton, '设为起点');
    final snapEnd = find.widgetWithText(TextButton, '设为终点');
    expect(tester.getSize(back).height, AppSizes.trimControlHeight);
    expect(tester.getSize(forward).height, AppSizes.trimControlHeight);
    expect(
      tester.getSize(snapStart.first).height,
      greaterThanOrEqualTo(AppSizes.trimControlHeight),
    );
    expect(
      tester.getSize(snapEnd.first).height,
      greaterThanOrEqualTo(AppSizes.trimControlHeight),
    );

    final stepCenter = tester.getCenter(back).dy;
    final dropdownCenter =
        tester.getCenter(find.byType(DropdownButton<int>)).dy;
    expect((dropdownCenter - stepCenter).abs(), lessThanOrEqualTo(1));
    expect(
      (tester.getCenter(forward).dy - stepCenter).abs(),
      lessThanOrEqualTo(1),
    );

    final snapCenter = tester.getCenter(snapStart.first).dy;
    expect(
      (tester.getCenter(snapEnd.first).dy - snapCenter).abs(),
      lessThanOrEqualTo(1),
    );
  });
}
