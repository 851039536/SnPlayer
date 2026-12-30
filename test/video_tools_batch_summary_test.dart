// test/video_tools_batch_summary_test.dart — 批量压缩回执（成功移除/失败保留/取消汇总/重试）+ 单片段命名与执行路径

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/models/video_crop_range.dart';
import 'package:sn_player/models/video_item.dart';
import 'package:sn_player/models/video_merge_clip.dart';
import 'package:sn_player/models/video_tool_draft_clip.dart';
import 'package:sn_player/models/video_tool_options.dart';
import 'package:sn_player/providers/video_tool_operations.dart';
import 'package:sn_player/providers/video_tool_progress_controller.dart';
import 'package:sn_player/screens/video_tools_workflow.dart';
import 'package:sn_player/services/video_tool_pipeline.dart';
import 'package:sn_player/utils/video_tool_errors.dart';
import 'package:sn_player/utils/video_tool_naming.dart';
import 'package:sn_player/widgets/video_tools/video_tools_clip_panel.dart';

VideoItem _video(
  String id, {
  String? displayName,
  bool nameLocked = false,
}) {
  return VideoItem(
    id: id,
    encPath: 'C:/lock/sn3_$id.enc',
    displayName: displayName ?? '$id.mp4',
    folderName: 'f',
    fileSize: 1024,
    encryptedAt: DateTime(2026, 1, 1),
    mediaExtension: 'mp4',
    nameLocked: nameLocked,
  );
}

VideoToolOutcome _outcome(String displayName) {
  return VideoToolOutcome(
    outputPath: '/lock/$displayName.enc',
    fileIdHex: 'id',
    displayName: displayName,
  );
}

Future<VideoToolOutcome> _noDialogRunner(
  BuildContext context, {
  required String label,
  required String fileName,
  required Future<VideoToolOutcome> Function(
    VideoToolProgressController controller,
  ) action,
}) async {
  final controller = VideoToolProgressController(label: label, fileName: fileName);
  try {
    return await action(controller);
  } finally {
    controller.dispose();
  }
}

class _FakeOperations extends VideoToolOperations {
  _FakeOperations({
    required this.onCompress,
    this.onCrop,
    this.onMerge,
  }) : super(
          setProcessingState: (_, __) {},
          removeProcessingState: (_) {},
          reloadVideos: () async {},
        );

  final Future<VideoToolOutcome> Function(
    VideoItem video,
    CompressOptions options,
    String? password,
  ) onCompress;
  final Future<VideoToolOutcome> Function(
    VideoItem video,
    VideoCropRange range,
    String? password,
  )? onCrop;
  final Future<VideoToolOutcome> Function(
    List<MergeClipSelection> selections,
    Map<String, String> passwords,
  )? onMerge;

  @override
  Future<VideoToolOutcome> compress(
    VideoItem video,
    CompressOptions options, {
    String? password,
    required VideoToolProgressController controller,
  }) {
    return onCompress(video, options, password);
  }

  @override
  Future<VideoToolOutcome> crop(
    VideoItem video,
    VideoCropRange range, {
    String? password,
    VideoTrimMode? mode,
    required VideoToolProgressController controller,
  }) {
    final handler = onCrop;
    if (handler == null) {
      throw StateError('unexpected crop');
    }
    return handler(video, range, password);
  }

  @override
  Future<VideoToolOutcome> merge(
    List<MergeClipSelection> selections,
    Map<String, String> passwordsByVideoId, {
    VideoTrimMode? mode,
    required VideoToolProgressController controller,
  }) {
    final handler = onMerge;
    if (handler == null) {
      throw StateError('unexpected merge');
    }
    return handler(selections, passwordsByVideoId);
  }
}

Future<BuildContext> _pumpContext(WidgetTester tester) async {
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
  return context;
}

void main() {
  group('批量压缩回执', () {
    testWidgets('全部成功：逐项移出队列、汇总真实成功数并提示一次', (tester) async {
      final context = await _pumpContext(tester);
      final calls = <String>[];
      final notices = <String>[];
      final cancelledNotices = <int>[];
      final workflow = VideoToolsWorkflow(
        runWithProgress: _noDialogRunner,
        collectPasswords: (ctx, videos) async => {'b': 'pw-b'},
        showNotice: (ctx, message) => notices.add(message),
        showCancelled: (ctx) => cancelledNotices.add(1),
      );
      addTearDown(workflow.dispose);
      workflow.addCompressVideos([_video('a'), _video('b'), _video('c')]);
      final passwords = <String, String?>{};
      final ops = _FakeOperations(
        onCompress: (video, options, password) async {
          calls.add(video.id);
          passwords[video.id] = password;
          return _outcome('${video.id}_压缩.mp4');
        },
      );
      await workflow.runCompress(context, ops);

      expect(calls, ['a', 'b', 'c']);
      expect(passwords['b'], 'pw-b');
      expect(workflow.compressItems, isEmpty, reason: '成功项必须移出队列');
      expect(workflow.compressSucceededCount, 3);
      expect(workflow.compressCancelled, isFalse);
      expect(workflow.compressError, isNull);
      expect(workflow.compressNotice, '压缩完成，已保存 3 个新视频');
      expect(notices, ['压缩完成，已保存 3 个新视频']);
      expect(cancelledNotices, isEmpty);
      expect(workflow.processing, isFalse);
    });

    testWidgets('部分失败：成功项移除、失败项保留，汇总同时报告已保存数与失败明细；重试不重复', (tester) async {
      final context = await _pumpContext(tester);
      final calls = <String>[];
      final notices = <String>[];
      final workflow = VideoToolsWorkflow(
        runWithProgress: _noDialogRunner,
        collectPasswords: (ctx, videos) async => {},
        showNotice: (ctx, message) => notices.add(message),
        showCancelled: (ctx) {},
      );
      addTearDown(workflow.dispose);
      workflow.addCompressVideos([_video('a'), _video('b'), _video('c')]);
      var failB = true;
      final ops = _FakeOperations(
        onCompress: (video, options, password) async {
          calls.add(video.id);
          if (video.id == 'b' && failB) {
            throw const VideoToolException(VideoToolErrorMapper.encodeFailed);
          }
          return _outcome('${video.id}_压缩.mp4');
        },
      );
      await workflow.runCompress(context, ops);

      expect(workflow.compressItems.map((v) => v.id), ['b']);
      expect(workflow.compressSucceededCount, 2);
      expect(workflow.compressCancelled, isFalse);
      expect(workflow.compressNotice, isNull);
      expect(workflow.compressError, contains('已保存 2 个新视频'));
      expect(workflow.compressError, contains('b.mp4：'));
      expect(notices, isEmpty, reason: '有失败时不得只提示成功');
      expect(calls, ['a', 'b', 'c']);

      // 重试：只压缩仍留在队列里的 b；a/c 不重复
      failB = false;
      await workflow.runCompress(context, ops);
      expect(calls, ['a', 'b', 'c', 'b']);
      expect(workflow.compressItems, isEmpty);
      expect(workflow.compressSucceededCount, 1);
      expect(workflow.compressError, isNull);
      expect(workflow.compressNotice, '压缩完成，已保存 1 个新视频');
      expect(notices, ['压缩完成，已保存 1 个新视频']);
    });

    testWidgets('中途取消：已保存项移除，当前/未处理项保留，汇总报告已保存与剩余；重试不重复', (tester) async {
      final context = await _pumpContext(tester);
      final calls = <String>[];
      final notices = <String>[];
      final cancelledNotices = <int>[];
      final workflow = VideoToolsWorkflow(
        runWithProgress: _noDialogRunner,
        collectPasswords: (ctx, videos) async => {},
        showNotice: (ctx, message) => notices.add(message),
        showCancelled: (ctx) => cancelledNotices.add(1),
      );
      addTearDown(workflow.dispose);
      workflow.addCompressVideos([_video('a'), _video('b'), _video('c')]);
      var cancelB = true;
      final ops = _FakeOperations(
        onCompress: (video, options, password) async {
          calls.add(video.id);
          if (video.id == 'b' && cancelB) {
            throw const VideoToolException(VideoToolErrorMapper.cancelled);
          }
          return _outcome('${video.id}_压缩.mp4');
        },
      );
      await workflow.runCompress(context, ops);

      expect(calls, ['a', 'b']);
      expect(workflow.compressItems.map((v) => v.id), ['b', 'c']);
      expect(workflow.compressSucceededCount, 1);
      expect(workflow.compressCancelled, isTrue);
      expect(workflow.compressError, isNull);
      expect(workflow.compressNotice, '已取消；已保存 1 个新视频，剩余 2 个未压缩。');
      expect(cancelledNotices, [1]);
      expect(notices, isEmpty);

      // 重试取消的整批剩余项：a 不再重复
      cancelB = false;
      await workflow.runCompress(context, ops);
      expect(calls, ['a', 'b', 'b', 'c']);
      expect(workflow.compressItems, isEmpty);
      expect(workflow.compressSucceededCount, 2);
      expect(workflow.compressCancelled, isFalse);
      expect(workflow.compressError, isNull);
      expect(workflow.compressNotice, '压缩完成，已保存 2 个新视频');
      expect(cancelledNotices, [1]);
      expect(notices, ['压缩完成，已保存 2 个新视频']);
    });

    testWidgets('密码收集阶段取消：队列原样保留，汇总未保存/剩余并提示取消', (tester) async {
      final context = await _pumpContext(tester);
      final calls = <String>[];
      final cancelledNotices = <int>[];
      final notices = <String>[];
      final workflow = VideoToolsWorkflow(
        runWithProgress: _noDialogRunner,
        collectPasswords: (ctx, videos) async {
          throw const VideoToolException(VideoToolErrorMapper.cancelled);
        },
        showNotice: (ctx, message) => notices.add(message),
        showCancelled: (ctx) => cancelledNotices.add(1),
      );
      addTearDown(workflow.dispose);
      workflow.addCompressVideos([_video('a'), _video('b')]);
      final ops = _FakeOperations(
        onCompress: (video, options, password) async {
          calls.add(video.id);
          return _outcome('${video.id}_压缩.mp4');
        },
      );
      await workflow.runCompress(context, ops);

      expect(calls, isEmpty);
      expect(workflow.compressItems.map((v) => v.id), ['a', 'b']);
      expect(workflow.compressSucceededCount, 0);
      expect(workflow.compressCancelled, isTrue);
      expect(workflow.compressError, isNull);
      expect(workflow.compressNotice, '已取消；未保存新视频，剩余 2 个未压缩。');
      expect(cancelledNotices, [1]);
      expect(notices, isEmpty);
    });

    testWidgets('全部失败：不报告已保存数、不展示成功提示，失败项保留', (tester) async {
      final context = await _pumpContext(tester);
      final notices = <String>[];
      final workflow = VideoToolsWorkflow(
        runWithProgress: _noDialogRunner,
        collectPasswords: (ctx, videos) async => {},
        showNotice: (ctx, message) => notices.add(message),
        showCancelled: (ctx) {},
      );
      addTearDown(workflow.dispose);
      workflow.addCompressVideos([_video('a'), _video('b')]);
      final ops = _FakeOperations(
        onCompress: (video, options, password) async {
          throw const VideoToolException(VideoToolErrorMapper.encodeFailed);
        },
      );
      await workflow.runCompress(context, ops);

      expect(workflow.compressItems.map((v) => v.id), ['a', 'b']);
      expect(workflow.compressSucceededCount, 0);
      expect(workflow.compressNotice, isNull);
      expect(workflow.compressError, isNot(contains('已保存')));
      expect(workflow.compressError, contains('a.mp4：'));
      expect(workflow.compressError, contains('b.mp4：'));
      expect(notices, isEmpty);
    });

    testWidgets('空队列/非法参数保持原有兜底校验；移除压缩项清空提示', (tester) async {
      final context = await _pumpContext(tester);
      final workflow = VideoToolsWorkflow(
        runWithProgress: _noDialogRunner,
        collectPasswords: (ctx, videos) async => {},
        showNotice: (ctx, message) {},
        showCancelled: (ctx) {},
      );
      addTearDown(workflow.dispose);
      final ops = _FakeOperations(
        onCompress: (video, options, password) async =>
            _outcome('${video.id}_压缩.mp4'),
      );
      await workflow.runCompress(context, ops);
      expect(workflow.compressError, '请先添加要压缩的视频。');

      workflow.addCompressVideos([_video('a'), _video('b')]);
      await workflow.runCompress(context, ops);
      expect(workflow.compressNotice, isNotNull);
      workflow.removeCompressAt(0);
      expect(workflow.compressNotice, isNull);
      expect(workflow.compressError, isNull);
    });
  });

  group('单片段命名与执行路径', () {
    test('预览输出名：1 段为裁剪名、≥2 段为合并名', () {
      final now = DateTime(2026, 1, 2, 3, 4, 5);
      expect(
        VideoToolNaming.previewOutputName(
          selectedCount: 1,
          firstDisplayName: 'demo.mp4',
          now: now,
        ),
        'demo_裁剪.mp4',
      );
      expect(
        VideoToolNaming.previewOutputName(
          selectedCount: 2,
          firstDisplayName: 'demo.mp4',
          now: now,
        ),
        'demo_合并_20260102_030405.mp4',
      );
      expect(
        VideoToolNaming.previewOutputName(
          selectedCount: 0,
          firstDisplayName: 'demo.mp4',
          now: now,
        ),
        isNull,
      );
    });

    testWidgets('片段面板：单段显示裁剪输出名，多段显示合并输出名，锁定名称不展示占位输出名', (tester) async {
      Future<void> pumpPanel(List<VideoToolDraftClip> clips) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: VideoToolsClipPanel(
                  clips: clips,
                  processing: false,
                  onToggle: (_) {},
                  onMoveUp: (_) {},
                  onMoveDown: (_) {},
                  onRemove: (_) {},
                  onStartMerge: () {},
                ),
              ),
            ),
          ),
        );
      }

      final single = VideoToolDraftClip(
        id: 'c1',
        video: _video('demo'),
        startMs: 0,
        endMs: 2000,
      );
      await pumpPanel([single]);
      expect(find.textContaining('输出名 demo_裁剪.mp4'), findsOneWidget);
      expect(find.textContaining('_合并_'), findsNothing);

      await pumpPanel([
        single,
        VideoToolDraftClip(
          id: 'c2',
          video: _video('demo'),
          startMs: 2000,
          endMs: 5000,
        ),
      ]);
      expect(find.textContaining('输出名 demo_合并_'), findsOneWidget);
      expect(find.textContaining('_裁剪.mp4'), findsNothing);

      await pumpPanel([
        VideoToolDraftClip(
          id: 'c3',
          video: _video(
            'locked',
            displayName: VideoItem.lockedDisplayName,
            nameLocked: true,
          ),
          startMs: 0,
          endMs: 1000,
        ),
      ]);
      expect(find.textContaining('输出名 完成后按密码验证的名称生成'), findsOneWidget);
      expect(find.textContaining('加密视频（需要密码）'), findsNothing);
    });

    testWidgets('单片段执行 crop（命名_裁剪），多片段执行 merge（命名_合并）', (tester) async {
      final context = await _pumpContext(tester);
      final notices = <String>[];
      final cropCalls = <(String, VideoCropRange)>[];
      final mergeCalls = <List<MergeClipSelection>>[];
      final workflow = VideoToolsWorkflow(
        runWithProgress: _noDialogRunner,
        collectPasswords: (ctx, videos) async => {},
        showNotice: (ctx, message) => notices.add(message),
        showCancelled: (ctx) {},
      );
      addTearDown(workflow.dispose);
      final ops = _FakeOperations(
        onCompress: (video, options, password) async =>
            _outcome('${video.id}_压缩.mp4'),
        onCrop: (video, range, password) async {
          cropCalls.add((video.id, range));
          return _outcome('${video.id}_裁剪.mp4');
        },
        onMerge: (selections, passwords) async {
          mergeCalls.add(selections);
          return _outcome('${selections.first.video.id}_合并_20260102_030405.mp4');
        },
      );
      workflow.setSource(_video('demo'), 10000);
      workflow.updateRange(const VideoCropRange(startMs: 0, endMs: 2000));
      await workflow.cutToMergeList();
      await workflow.runMerge(context, ops);
      expect(cropCalls.length, 1);
      expect(cropCalls.single.$1, 'demo');
      expect(cropCalls.single.$2.startMs, 0);
      expect(cropCalls.single.$2.endMs, 2000);
      expect(mergeCalls, isEmpty);
      expect(notices.last, '已生成「demo_裁剪.mp4」');

      // 再裁一段并取消选中第一段? 两段均选中 → merge
      workflow.updateRange(const VideoCropRange(startMs: 2000, endMs: 5000));
      await workflow.cutToMergeList();
      expect(workflow.clips.length, 2);
      await workflow.runMerge(context, ops);
      expect(mergeCalls.length, 1);
      expect(mergeCalls.single.length, 2);
      expect(cropCalls.length, 1, reason: '两段走 merge，不再调用 crop');
      expect(notices.last, '已生成「demo_合并_20260102_030405.mp4」');
    });
  });
}
