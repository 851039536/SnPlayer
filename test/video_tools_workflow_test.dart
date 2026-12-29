// test/video_tools_workflow_test.dart — 视频工具工作流测试（裁切到列表/推进选区/片段排序删除/压缩列表）

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/config/video_tools.dart';
import 'package:sn_player/models/video_crop_range.dart';
import 'package:sn_player/models/video_item.dart';
import 'package:sn_player/models/video_tool_options.dart';
import 'package:sn_player/screens/video_tools_workflow.dart';

VideoItem _video(String id, {String? folder}) {
  return VideoItem(
    id: id,
    encPath: 'C:/lock/sn3_$id.enc',
    displayName: '$id.mp4',
    folderName: folder,
    fileSize: 1024,
    encryptedAt: DateTime(2026, 1, 1),
    mediaExtension: 'mp4',
  );
}

void main() {
  group('分割合并草稿', () {
    test('新来源默认整段选中', () {
      final workflow = VideoToolsWorkflow();
      workflow.setSource(_video('a'), 10000);
      expect(workflow.trimStartMs, 0);
      expect(workflow.trimEndMs, 10000);
      expect(workflow.canCut, isTrue);
    });

    test('裁切到列表追加片段并自动把起点推进到上次终点', () {
      final workflow = VideoToolsWorkflow();
      workflow.setSource(_video('a'), 10000);
      workflow.updateRange(const VideoCropRange(startMs: 1000, endMs: 4000));
      workflow.cutToMergeList();
      expect(workflow.clips.length, 1);
      expect(workflow.clips.first.startMs, 1000);
      expect(workflow.clips.first.endMs, 4000);
      expect(workflow.clips.first.selected, isTrue);
      expect(workflow.trimStartMs, 4000);
      expect(workflow.trimEndMs, 10000);
      expect(workflow.trimNotice, contains('已加入第 1 段'));
      expect(workflow.trimNotice, contains('下一段起点'));

      workflow.cutToMergeList();
      expect(workflow.clips.length, 2);
      expect(workflow.clips.last.startMs, 4000);
      expect(workflow.clips.last.endMs, 10000);
      expect(workflow.trimNotice, contains('已到原片结尾'));
      expect(workflow.canCut, isFalse);
    });

    test('相同范围未改动不可重复加入，改动或删除后可再次加入', () {
      final workflow = VideoToolsWorkflow();
      workflow.setSource(_video('a'), 10000);
      workflow.cutToMergeList();
      expect(workflow.clips.length, 1);
      expect(workflow.canCut, isFalse);
      expect(workflow.cutDisabledReason, contains('已经加入列表'));

      workflow.cutToMergeList();
      expect(workflow.clips.length, 1);
      expect(workflow.trimError, contains('未重复加入'));

      workflow.updateRange(const VideoCropRange(startMs: 0, endMs: 8000));
      expect(workflow.canCut, isTrue);
      workflow.cutToMergeList();
      expect(workflow.clips.length, 2);

      workflow.removeClip(workflow.clips.length - 1);
      expect(workflow.clips.length, 1);
      // 删除了与上次加入匹配的片段后允许再次加入同一范围
      workflow.updateRange(const VideoCropRange(startMs: 0, endMs: 10000));
      expect(workflow.canCut, isTrue);
    });

    test('片段可勾选、上下移动与删除', () {
      final workflow = VideoToolsWorkflow();
      workflow.setSource(_video('a'), 10000);
      workflow.updateRange(const VideoCropRange(startMs: 0, endMs: 3000));
      workflow.cutToMergeList();
      workflow.updateRange(const VideoCropRange(startMs: 3000, endMs: 6000));
      workflow.cutToMergeList();
      expect(workflow.selectedClipCount, 2);

      workflow.toggleClip(0);
      expect(workflow.selectedClipCount, 1);
      expect(workflow.clips[0].selected, isFalse);

      workflow.moveClip(1, -1);
      expect(workflow.clips[0].startMs, 3000);
      expect(workflow.clips[1].startMs, 0);

      workflow.removeClip(0);
      expect(workflow.clips.length, 1);
      expect(workflow.clips.first.startMs, 0);
    });

    test('清空当前视频保留片段列表', () {
      final workflow = VideoToolsWorkflow();
      workflow.setSource(_video('a'), 10000);
      workflow.cutToMergeList();
      workflow.clearTrimSource();
      expect(workflow.trimSource, isNull);
      expect(workflow.clips.length, 1);
      expect(workflow.canCut, isFalse);
    });

    test('精细调节切换与步进/设为起止', () {
      final workflow = VideoToolsWorkflow();
      workflow.setSource(_video('a'), 10000);
      workflow.updateRange(const VideoCropRange(startMs: 2000, endMs: 8000));
      workflow.snapStart(9000);
      expect(workflow.trimStartMs, 7900);
      workflow.snapEnd(100);
      expect(workflow.trimEndMs, 8000);
      workflow.selectWhole();
      expect(workflow.trimStartMs, 0);
      expect(workflow.trimEndMs, 10000);
      workflow.setFineTrimRow(true);
      workflow.setStepSeconds(15);
      workflow.setKeyboardShortcuts(true);
      workflow.setPauseOnScrub(true);
      expect(workflow.fineTrimRow, isTrue);
      expect(workflow.trimStepSeconds, 15);
      expect(workflow.keyboardShortcuts, isTrue);
      expect(workflow.pauseOnScrub, isTrue);
    });
  });

  group('压缩列表', () {
    test('去重添加并遵守 16 个上限', () {
      final workflow = VideoToolsWorkflow();
      workflow.addCompressVideos([_video('a'), _video('a'), _video('b')]);
      expect(workflow.compressItems.length, 2);
      expect(workflow.compressError, isNull);

      final many = [for (var i = 0; i < 20; i++) _video('v$i')];
      workflow.addCompressVideos(many);
      expect(workflow.compressItems.length, VideoToolsConfig.compressMaxBatch);
      expect(workflow.compressAtLimit, isTrue);
      expect(workflow.compressError, contains('超出部分未添加'));

      workflow.removeCompressAt(0);
      expect(workflow.compressItems.length, 15);
      expect(workflow.compressAtLimit, isFalse);
    });

    test('选项更新与默认值', () {
      final workflow = VideoToolsWorkflow();
      expect(workflow.compressOptions.resolution, CompressResolution.p720);
      final next = workflow.compressOptions.copyWith(
        resolution: CompressResolution.p480,
        videoBitrateKbps: 350,
      );
      workflow.setCompressOptions(next);
      expect(workflow.compressOptions.resolution, CompressResolution.p480);
      expect(workflow.compressOptions.videoBitrateKbps, 350);
    });
  });
}
