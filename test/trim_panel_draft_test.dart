// test/trim_panel_draft_test.dart — 裁剪面板拖动草稿读数回归（处理中/加载中中止拖动后读数必须回到已提交区间）

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/models/video_crop_range.dart';
import 'package:sn_player/models/video_item.dart';
import 'package:sn_player/models/video_tool_options.dart';
import 'package:sn_player/utils/video_tool_time.dart';
import 'package:sn_player/widgets/video_tools/trim_range_bar.dart';
import 'package:sn_player/widgets/video_tools/video_tools_trim_panel.dart';

VideoItem _source() {
  return VideoItem(
    id: 'trim-panel-draft',
    encPath: 'C:/lock/sn3_draft.enc',
    displayName: 'draft.mp4',
    folderName: 'f',
    fileSize: 1024,
    encryptedAt: DateTime(2026, 1, 1),
    mediaExtension: 'mp4',
  );
}

Widget _panelHarness({
  required ValueNotifier<bool> processing,
  required List<VideoCropRange> committed,
}) {
  return MaterialApp(
    home: Scaffold(
      body: ValueListenableBuilder<bool>(
        valueListenable: processing,
        builder: (context, busy, _) => SizedBox(
          width: 400,
          child: VideoToolsTrimPanel(
            source: _source(),
            controller: null,
            loading: false,
            error: null,
            switchError: null,
            playing: false,
            positionMs: 0,
            durationMs: 100000,
            trimStartMs: 10000,
            trimEndMs: 80000,
            fineTwoRows: false,
            pauseOnScrub: false,
            keyboardShortcuts: false,
            stepSeconds: 5,
            trimError: null,
            trimNotice: '',
            keyframeNotice: null,
            cutDisabledReason: null,
            canCut: true,
            processing: busy,
            trimMode: VideoTrimMode.fast,
            onTrimModeChanged: (_) {},
            onRangeChanged: committed.add,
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
  );
}

void main() {
  testWidgets('拖动中进入处理态：读数回到已提交区间，不残留未提交草稿', (tester) async {
    final processing = ValueNotifier<bool>(false);
    addTearDown(processing.dispose);
    final committed = <VideoCropRange>[];
    await tester.pumpWidget(
      _panelHarness(processing: processing, committed: committed),
    );
    expect(find.text('10 秒 → 1 分 20 秒'), findsOneWidget);

    final barRect = tester.getRect(find.byType(TrimRangeBar));
    final startX = barRect.left + (10000 / 100000) * barRect.width;
    final gesture = await tester.startGesture(Offset(startX, barRect.top + 10));
    await gesture.moveBy(const Offset(20, 0));
    await tester.pump();
    // 拖动中读数跟随临时区间（按时间轴实际宽度换算）
    final draggedStart = 10000 + (20 * 100000 / barRect.width).round();
    final draggedText =
        '${formatVideoToolDuration(draggedStart)} → 1 分 20 秒';
    expect(find.text(draggedText), findsOneWidget);
    expect(committed, isEmpty);

    // 另一只手触发处理：时间轴被禁用并中止拖动，未提交区间不得残留
    processing.value = true;
    await tester.pump();
    expect(find.text('10 秒 → 1 分 20 秒'), findsOneWidget);
    expect(committed, isEmpty);

    await gesture.up();
    await tester.pump();
    expect(committed, isEmpty);
  });
}
