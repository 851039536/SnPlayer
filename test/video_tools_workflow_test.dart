// test/video_tools_workflow_test.dart — 视频工具工作流测试（裁切到列表/推进选区/片段排序删除/压缩列表）

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/config/video_tools.dart';
import 'package:sn_player/models/video_crop_range.dart';
import 'package:sn_player/models/video_item.dart';
import 'package:sn_player/models/video_merge_clip.dart';
import 'package:sn_player/models/video_tool_options.dart';
import 'package:sn_player/providers/video_tool_operations.dart';
import 'package:sn_player/providers/video_tool_progress_controller.dart';
import 'package:sn_player/screens/video_tools_workflow.dart';
import 'package:sn_player/services/video_tool_pipeline.dart';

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
      // 列表里仍存在同范围片段（0-10000）时，再次选中该范围仍不可重复加入
      workflow.updateRange(const VideoCropRange(startMs: 0, endMs: 10000));
      expect(workflow.canCut, isFalse);
      // 删除该片段后允许再次加入同一范围
      workflow.removeClip(0);
      expect(workflow.canCut, isTrue);
    });

    test('加入 A 后再加入 B，拖回 A 仍按列表内容判重', () {
      final workflow = VideoToolsWorkflow();
      workflow.setSource(_video('a'), 10000);
      workflow.updateRange(const VideoCropRange(startMs: 0, endMs: 3000));
      workflow.cutToMergeList();
      workflow.updateRange(const VideoCropRange(startMs: 3000, endMs: 6000));
      workflow.cutToMergeList();
      expect(workflow.clips.length, 2);
      workflow.updateRange(const VideoCropRange(startMs: 0, endMs: 3000));
      expect(workflow.canCut, isFalse);
      expect(workflow.cutDisabledReason, contains('已经加入列表'));
      workflow.cutToMergeList();
      expect(workflow.clips.length, 2);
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

  group('快速/精确模式与关键帧吸附', () {
    test('默认快速模式；吸附起点并提示；精确模式不吸附；过期结果丢弃', () async {
      final workflow = VideoToolsWorkflow(
        snapKeyframe: (video, startMs) async => 1200,
      );
      workflow.setSource(_video('a'), 10000);
      expect(workflow.trimMode, VideoTrimMode.fast);
      workflow.updateRange(const VideoCropRange(startMs: 1500, endMs: 5000));
      await workflow.snapTrimStartToKeyframe();
      expect(workflow.trimStartMs, 1200);
      expect(workflow.trimEndMs, 5000);
      expect(workflow.trimNotice, contains('起点已吸附到关键帧'));

      workflow.setTrimMode(VideoTrimMode.precise);
      expect(workflow.trimNotice, isEmpty);
      workflow.updateRange(const VideoCropRange(startMs: 1500, endMs: 5000));
      await workflow.snapTrimStartToKeyframe();
      expect(workflow.trimStartMs, 1500);

      final gate = Completer<int?>();
      final slow = VideoToolsWorkflow(
        snapKeyframe: (video, startMs) => gate.future,
      );
      slow.setSource(_video('a'), 10000);
      slow.updateRange(const VideoCropRange(startMs: 1500, endMs: 5000));
      final pending = slow.snapTrimStartToKeyframe();
      slow.updateRange(const VideoCropRange(startMs: 2000, endMs: 5000));
      gate.complete(1200);
      await pending;
      expect(slow.trimStartMs, 2000, reason: '等待期间选区已变动，过期吸附结果必须丢弃');
    });

    test('吸附点不早于终点/探测失败时保持原值', () async {
      final workflow = VideoToolsWorkflow(
        snapKeyframe: (video, startMs) async => 6000,
      );
      workflow.setSource(_video('a'), 10000);
      workflow.updateRange(const VideoCropRange(startMs: 1500, endMs: 5000));
      await workflow.snapTrimStartToKeyframe();
      expect(workflow.trimStartMs, 1500);

      final failed = VideoToolsWorkflow(
        snapKeyframe: (video, startMs) async => null,
      );
      failed.setSource(_video('a'), 10000);
      failed.updateRange(const VideoCropRange(startMs: 1500, endMs: 5000));
      await failed.snapTrimStartToKeyframe();
      expect(failed.trimStartMs, 1500);
      expect(failed.trimNotice, isEmpty);
    });

    testWidgets('runMerge 传入当前模式；快速模式不再自动回退重编码（提示保持已生成）',
        (tester) async {
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) {
              context = ctx;
              return const Scaffold(body: SizedBox.shrink());
            },
          ),
        ),
      );
      final notices = <String>[];
      final ops = _RecordingOperations()
        ..transmuxedOutcome = false
        ..onCrop = (video, range) async {
          return const VideoToolOutcome(
            outputPath: '/lock/out.enc',
            fileIdHex: 'id',
            displayName: 'demo_裁剪.mp4',
            transmuxed: false,
          );
        };
      final workflow = VideoToolsWorkflow(
        runWithProgress: (ctx,
            {required label,
            required fileName,
            required action}) async {
          final controller =
              VideoToolProgressController(label: label, fileName: fileName);
          try {
            return await action(controller);
          } finally {
            controller.dispose();
          }
        },
        collectPasswords: (ctx, videos) async => {},
        showNotice: (ctx, message) => notices.add(message),
        showCancelled: (ctx) {},
      );
      addTearDown(workflow.dispose);
      workflow.setSource(_video('a'), 10000);
      workflow.updateRange(const VideoCropRange(startMs: 1000, endMs: 4000));
      workflow.cutToMergeList();
      await workflow.runMerge(context, ops);
      expect(ops.cropMode, VideoTrimMode.fast);
      expect(notices.last, '已生成「demo_裁剪.mp4」');

      ops.cropMode = null;
      workflow.setTrimMode(VideoTrimMode.precise);
      await workflow.runMerge(context, ops);
      expect(ops.cropMode, VideoTrimMode.precise);
      expect(notices.last, '已生成「demo_裁剪.mp4」');
    });
  });
}

class _RecordingOperations extends VideoToolOperations {
  _RecordingOperations()
      : super(
          setProcessingState: (_, __) {},
          removeProcessingState: (_) {},
          reloadVideos: () async {},
        );

  VideoTrimMode? cropMode;
  VideoTrimMode? mergeMode;
  bool? transmuxedOutcome;
  Future<VideoToolOutcome> Function(VideoItem video, VideoCropRange range)?
      onCrop;

  @override
  Future<VideoToolOutcome> crop(
    VideoItem video,
    VideoCropRange range, {
    String? password,
    VideoTrimMode? mode,
    required VideoToolProgressController controller,
  }) async {
    cropMode = mode;
    final handler = onCrop;
    if (handler != null) {
      return handler(video, range);
    }
    return VideoToolOutcome(
      outputPath: '/lock/out.enc',
      fileIdHex: 'id',
      displayName: 'demo_裁剪.mp4',
      transmuxed: transmuxedOutcome,
    );
  }

  @override
  Future<VideoToolOutcome> merge(
    List<MergeClipSelection> selections,
    Map<String, String> passwordsByVideoId, {
    VideoTrimMode? mode,
    required VideoToolProgressController controller,
  }) async {
    mergeMode = mode;
    return VideoToolOutcome(
      outputPath: '/lock/out.enc',
      fileIdHex: 'id',
      displayName: 'demo_合并.mp4',
      transmuxed: transmuxedOutcome,
    );
  }
}
