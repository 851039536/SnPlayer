// test/video_tools_snap_inflight_test.dart — 快速模式起点吸附在途状态、吸附后回调、拖动开始作废在途吸附

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/models/video_crop_range.dart';
import 'package:sn_player/models/video_item.dart';
import 'package:sn_player/screens/video_tools_workflow.dart';

VideoItem _video() {
  return VideoItem(
    id: 'a',
    encPath: 'C:/lock/sn3_a.enc',
    displayName: 'a.mp4',
    folderName: 'f',
    fileSize: 1024,
    encryptedAt: DateTime(2026, 1, 1),
    mediaExtension: 'mp4',
  );
}

void main() {
  test('吸附在途可查询，生效后回调吸附起点并结束在途状态', () async {
    final gate = Completer<int?>();
    final workflow = VideoToolsWorkflow(
      snapKeyframe: (video, startMs) => gate.future,
    );
    addTearDown(workflow.dispose);
    final snapped = <int>[];
    workflow.onStartSnapped = snapped.add;
    workflow.setSource(_video(), 10000);
    workflow.updateRange(const VideoCropRange(startMs: 1500, endMs: 5000));
    // 吸附开始后的通知中必须能读到「在途」，界面才会显示「正在吸附…」
    final notifiedInFlight = <bool>[];
    workflow.addListener(() {
      notifiedInFlight.add(workflow.startSnapInFlight);
    });
    final pending = workflow.snapTrimStartToKeyframe();
    expect(notifiedInFlight, contains(true));
    expect(workflow.startSnapInFlight, isTrue);
    gate.complete(1200);
    await pending;
    expect(workflow.startSnapInFlight, isFalse);
    expect(workflow.trimStartMs, 1200);
    expect(snapped, [1200]);
  });

  test('拖动开始作废在途吸附：立即退出在途状态，不改起点也不回调预览定位', () async {
    final gate = Completer<int?>();
    final workflow = VideoToolsWorkflow(
      snapKeyframe: (video, startMs) => gate.future,
    );
    addTearDown(workflow.dispose);
    final snapped = <int>[];
    workflow.onStartSnapped = snapped.add;
    workflow.setSource(_video(), 10000);
    workflow.updateRange(const VideoCropRange(startMs: 1500, endMs: 5000));
    final pending = workflow.snapTrimStartToKeyframe();
    expect(workflow.startSnapInFlight, isTrue);
    workflow.cancelStartSnap();
    expect(workflow.startSnapInFlight, isFalse, reason: '作废后提示应立即消失');
    gate.complete(1200);
    await pending;
    expect(workflow.trimStartMs, 1500);
    expect(snapped, isEmpty);
    expect(workflow.startSnapInFlight, isFalse);
  });
}
