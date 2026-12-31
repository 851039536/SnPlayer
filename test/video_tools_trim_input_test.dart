// test/video_tools_trim_input_test.dart — 裁剪区间状态（更新/选择整段/设为起止/裁切推进/清空换源）与中文时长展示

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/models/video_crop_range.dart';
import 'package:sn_player/models/video_item.dart';
import 'package:sn_player/screens/video_tools_workflow.dart';
import 'package:sn_player/utils/video_tool_time.dart';

VideoItem _video(String id) {
  return VideoItem(
    id: id,
    encPath: 'C:/lock/sn3_$id.enc',
    displayName: '$id.mp4',
    folderName: 'f',
    fileSize: 1024,
    encryptedAt: DateTime(2026, 1, 1),
    mediaExtension: 'mp4',
  );
}

void main() {
  group('裁剪区间状态', () {
    test('默认整段；裁掉整段后同一范围禁用且不重复加入', () async {
      final workflow = VideoToolsWorkflow();
      addTearDown(workflow.dispose);
      workflow.setSource(_video('a'), 10000);
      expect(workflow.trimStartMs, 0);
      expect(workflow.trimEndMs, 10000);

      await workflow.cutToMergeList();
      expect(workflow.clips.length, 1);
      expect(workflow.canCut, isFalse);
      expect(workflow.cutDisabledReason, contains('已经加入列表'));

      await workflow.cutToMergeList();
      expect(workflow.clips.length, 1);
    });

    test('外部变更选区与选择整段都会清除旧提示与错误', () {
      final workflow = VideoToolsWorkflow();
      addTearDown(workflow.dispose);
      workflow.setSource(_video('a'), 10000);
      workflow.setTrimError('旧错误');
      workflow.updateRange(const VideoCropRange(startMs: 1000, endMs: 6000));
      expect(workflow.trimStartMs, 1000);
      expect(workflow.trimEndMs, 6000);
      expect(workflow.trimError, isNull);

      workflow.selectWhole();
      expect(workflow.trimStartMs, 0);
      expect(workflow.trimEndMs, 10000);
    });

    test('设为起止按当前画面夹紧到有效区间', () {
      final workflow = VideoToolsWorkflow();
      addTearDown(workflow.dispose);
      workflow.setSource(_video('a'), 10000);
      workflow.snapStart(2000);
      workflow.snapEnd(8000);
      expect(workflow.trimStartMs, 2000);
      expect(workflow.trimEndMs, 8000);

      workflow.snapEnd(500);
      expect(workflow.trimEndMs, 2100, reason: '终点须晚于起点');
    });

    test('裁切后自动推进选区并给出下一段提示', () async {
      final workflow = VideoToolsWorkflow();
      addTearDown(workflow.dispose);
      workflow.setSource(_video('a'), 10000);
      workflow.updateRange(const VideoCropRange(startMs: 1000, endMs: 4000));
      await workflow.cutToMergeList();
      expect(workflow.trimStartMs, 4000);
      expect(workflow.trimEndMs, 10000);
      expect(workflow.trimNotice, contains('下一段起点'));
    });

    test('毫秒精度区间入列表不被四舍五入', () async {
      final workflow = VideoToolsWorkflow();
      addTearDown(workflow.dispose);
      workflow.setSource(_video('a'), 10000);
      workflow.updateRange(const VideoCropRange(startMs: 1234, endMs: 4000));
      await workflow.cutToMergeList();
      expect(workflow.clips.first.startMs, 1234);
      expect(workflow.clips.first.endMs, 4000);
    });

    test('清空/换源重置区间、提示与错误', () {
      final workflow = VideoToolsWorkflow();
      addTearDown(workflow.dispose);
      workflow.setSource(_video('a'), 10000);
      workflow.updateRange(const VideoCropRange(startMs: 1000, endMs: 5000));
      workflow.setTrimError('旧错误');
      workflow.clearTrimSource();
      expect(workflow.trimSource, isNull);
      expect(workflow.trimStartMs, 0);
      expect(workflow.trimEndMs, 0);
      expect(workflow.trimError, isNull);

      workflow.setSource(_video('b'), 5000);
      expect(workflow.trimStartMs, 0);
      expect(workflow.trimEndMs, 5000);
    });
  });

  group('中文时长展示', () {
    test('秒/分钟/小时按单位展示，整秒省略小数', () {
      expect(formatVideoToolDuration(0), '0 秒');
      expect(formatVideoToolDuration(2500), '2.5 秒');
      expect(formatVideoToolDuration(109000), '1 分 49 秒');
      expect(formatVideoToolDuration(65000), '1 分 5 秒');
      expect(formatVideoToolDuration(3661000), '1 时 1 分 1 秒');
    });
  });
}
