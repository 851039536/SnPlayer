// test/video_tools_trim_input_test.dart — 裁剪输入草稿/已提交区间分离、动作前冲刷与外部覆盖（状态+输入框组件）

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/models/video_crop_range.dart';
import 'package:sn_player/models/video_item.dart';
import 'package:sn_player/screens/video_tools_workflow.dart';
import 'package:sn_player/widgets/video_tools/trim_range_editor.dart';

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
  group('裁剪时间输入：草稿 vs 已提交', () {
    test('默认整段；按键只改草稿，裁切动作先冲刷，显示值即执行值', () async {
      final workflow = VideoToolsWorkflow();
      addTearDown(workflow.dispose);
      workflow.setSource(_video('a'), 10000);
      expect(workflow.trimStartText, '0.0');
      expect(workflow.trimEndText, '10.0');
      expect(workflow.trimStartMs, 0);
      expect(workflow.trimEndMs, 10000);

      // 先裁掉整段（提交 0-10000），此时已提交范围与上次加入一致，按钮逻辑禁用
      await workflow.cutToMergeList();
      expect(workflow.clips.length, 1);
      expect(workflow.canCut, isFalse);

      // 只输入起点草稿，不改已提交区间；草稿有改动时允许动作（不再用陈旧状态禁用按钮）
      workflow.updateTrimDraft(true, '2.0');
      expect(workflow.trimStartText, '2.0');
      expect(workflow.trimStartMs, 0);
      expect(workflow.trimEndMs, 10000);
      expect(workflow.canCut, isTrue);
      expect(workflow.cutDisabledReason, isNull);

      // 裁切：先把草稿 2.0 → 提交 2000，再按 2000-10000 加入列表
      await workflow.cutToMergeList();
      expect(workflow.clips.length, 2);
      expect(workflow.clips.last.startMs, 2000);
      expect(workflow.clips.last.endMs, 10000);
      expect(workflow.trimStartMs, 2000);
      expect(workflow.trimStartText, '2.0');
      expect(workflow.trimEndText, '10.0');
      expect(workflow.trimError, isNull);
    });

    test('动作前草稿非法：报错、回退显示为已提交值、不加入片段', () async {
      final workflow = VideoToolsWorkflow();
      addTearDown(workflow.dispose);
      workflow.setSource(_video('a'), 10000);
      workflow.updateTrimDraft(false, '12.0');
      expect(workflow.trimEndMs, 10000, reason: '草稿未提交前不改变已提交区间');
      expect(workflow.canCut, isTrue);
      await workflow.cutToMergeList();
      expect(workflow.clips, isEmpty);
      expect(workflow.trimError, '时间不能超过原视频时长。');
      expect(workflow.trimEndMs, 10000);
      expect(workflow.trimEndText, '10.0');
      expect(workflow.trimStartText, '0.0');

      final revision = workflow.trimDraftRevision;
      workflow.updateTrimDraft(true, 'abc');
      await workflow.cutToMergeList();
      expect(workflow.clips, isEmpty);
      expect(workflow.trimError, '请输入有效的秒数。');
      expect(workflow.trimStartText, '0.0');
      expect(workflow.trimDraftRevision, greaterThan(revision));
    });

    test('外部变更覆盖陈旧草稿（即使已提交值恰好不变）', () {
      final workflow = VideoToolsWorkflow();
      addTearDown(workflow.dispose);
      workflow.setSource(_video('a'), 10000);
      workflow.updateTrimDraft(true, '2.0');
      workflow.updateTrimDraft(false, '8.0');
      final before = workflow.trimDraftRevision;
      // 拖动时间轴等外部提交：覆盖两份草稿并递增版本
      workflow.updateRange(const VideoCropRange(startMs: 1000, endMs: 6000));
      expect(workflow.trimStartText, '1.0');
      expect(workflow.trimEndText, '6.0');
      expect(workflow.trimStartMs, 1000);
      expect(workflow.trimEndMs, 6000);
      expect(workflow.trimDraftRevision, greaterThan(before));

      // 草稿再次偏离后，外部提交回全段（已提交值恰好是 0-10000）也必须覆盖
      workflow.updateTrimDraft(true, '3.0');
      workflow.updateTrimDraft(false, '4.0');
      workflow.selectWhole();
      expect(workflow.trimStartText, '0.0');
      expect(workflow.trimEndText, '10.0');
      expect(workflow.trimStartMs, 0);
      expect(workflow.trimEndMs, 10000);
    });

    test('提交单字段：合法归一化/夹紧；非法只恢复该字段并报错', () {
      final workflow = VideoToolsWorkflow();
      addTearDown(workflow.dispose);
      workflow.setSource(_video('a'), 10000);

      expect(workflow.commitTrimField(true, '3.0'), isTrue);
      expect(workflow.trimStartMs, 3000);
      expect(workflow.trimStartText, '3.0');

      // 起点超过原片时长：按「超过时长」报错（而非误报先后顺序）
      expect(workflow.commitTrimField(true, '12.0'), isFalse);
      expect(workflow.trimError, '时间不能超过原视频时长。');
      expect(workflow.trimStartMs, 3000);
      expect(workflow.trimStartText, '3.0');

      // 起点必须早于终点
      expect(workflow.commitTrimField(true, '10.0'), isFalse);
      expect(workflow.trimError, '开始时间必须早于结束时间。');
      expect(workflow.trimStartMs, 3000);
      expect(workflow.trimStartText, '3.0');

      // 终点必须晚于起点；非法时只回退终点，不影响起点
      workflow.updateTrimDraft(true, '5.0'); // 保留未提交起点草稿
      expect(workflow.commitTrimField(false, '2.0'), isFalse);
      expect(workflow.trimError, '结束时间必须晚于开始时间。');
      expect(workflow.trimEndMs, 10000);
      expect(workflow.trimEndText, '10.0');
      expect(workflow.trimStartText, '5.0', reason: '提交终点失败不应丢弃起点草稿');

      // 提交终点后两个输入框都显示已提交区间：未单独失效/提交的起点草稿
      // 不生效（真实 UI 中切到终点框前起点框会先失焦提交）
      expect(workflow.commitTrimField(false, '8.0'), isTrue);
      expect(workflow.trimEndMs, 8000);
      expect(workflow.trimEndText, '8.0');
      expect(workflow.trimStartText, '3.0');

      // 非数字
      expect(workflow.commitTrimField(true, '1.2.3'), isFalse);
      expect(workflow.trimError, '请输入有效的秒数。');
      expect(workflow.trimStartText, '3.0');
      expect(workflow.trimStartMs, 3000);
    });

    test('同值提交不改动区间也不重置草稿版本；毫秒精度区间入列表不被四舍五入', () async {
      final workflow = VideoToolsWorkflow();
      addTearDown(workflow.dispose);
      workflow.setSource(_video('a'), 10000);
      workflow.updateRange(const VideoCropRange(startMs: 1200, endMs: 4000));
      final revision = workflow.trimDraftRevision;
      expect(workflow.commitTrimField(true, '1.2'), isTrue);
      expect(workflow.trimStartMs, 1200);
      expect(workflow.trimDraftRevision, revision, reason: '同值提交不重置草稿版本');
      // 真正改动仍正常提交
      expect(workflow.commitTrimField(true, '2.0'), isTrue);
      expect(workflow.trimStartMs, 2000);

      // 毫秒精度区间（关键帧吸附后的起点）显示为 1.2 秒，入列表仍是 1234ms
      workflow.updateRange(const VideoCropRange(startMs: 1234, endMs: 4000));
      expect(workflow.trimStartText, '1.2');
      await workflow.cutToMergeList();
      expect(workflow.clips.first.startMs, 1234);
    });

    test('设为起止/终点前先冲刷草稿；非法草稿中止动作并回退', () {
      final workflow = VideoToolsWorkflow();
      addTearDown(workflow.dispose);
      workflow.setSource(_video('a'), 10000);
      workflow.updateTrimDraft(true, '2.0');
      workflow.snapEnd(8000);
      expect(workflow.trimStartMs, 2000, reason: '先冲刷起点草稿');
      expect(workflow.trimEndMs, 8000);
      expect(workflow.trimStartText, '2.0');
      expect(workflow.trimEndText, '8.0');

      workflow.updateTrimDraft(true, '9.0');
      workflow.updateTrimDraft(false, '3.0');
      workflow.snapStart(1000);
      expect(workflow.trimError, '开始时间必须早于结束时间。');
      expect(workflow.trimStartMs, 2000, reason: '非法草稿不得改变已提交区间');
      expect(workflow.trimEndMs, 8000);
      expect(workflow.trimStartText, '2.0');
      expect(workflow.trimEndText, '8.0');
    });

    test('裁切后自动推进选区并同步草稿文本', () async {
      final workflow = VideoToolsWorkflow();
      addTearDown(workflow.dispose);
      workflow.setSource(_video('a'), 10000);
      workflow.updateRange(const VideoCropRange(startMs: 1000, endMs: 4000));
      await workflow.cutToMergeList();
      expect(workflow.trimStartMs, 4000);
      expect(workflow.trimEndMs, 10000);
      expect(workflow.trimStartText, '4.0');
      expect(workflow.trimEndText, '10.0');
      expect(workflow.trimNotice, contains('下一段起点'));
    });

    test('清空/换源重置草稿与已提交区间', () {
      final workflow = VideoToolsWorkflow();
      addTearDown(workflow.dispose);
      workflow.setSource(_video('a'), 10000);
      workflow.updateTrimDraft(true, '2.0');
      workflow.updateRange(const VideoCropRange(startMs: 1000, endMs: 5000));
      workflow.updateTrimDraft(false, '9.0');
      workflow.clearTrimSource();
      expect(workflow.trimSource, isNull);
      expect(workflow.trimStartMs, 0);
      expect(workflow.trimEndMs, 0);
      expect(workflow.trimStartText, '0.0');
      expect(workflow.trimEndText, '0.0');

      workflow.setSource(_video('b'), 5000);
      expect(workflow.trimStartMs, 0);
      expect(workflow.trimEndMs, 5000);
      expect(workflow.trimStartText, '0.0');
      expect(workflow.trimEndText, '5.0');
    });
  });

  group('TrimRangeEditor 组件同步', () {
    testWidgets('输入只回传草稿；回车/失焦提交；外部版本变更强制覆盖聚焦中的旧草稿', (tester) async {
      final hostKey = GlobalKey<_EditorHostState>();
      final commits = <(bool, String)>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: _EditorHost(key: hostKey, commits: commits),
          ),
        ),
      );
      TextField startField() => tester.widget<TextField>(find.byType(TextField).at(0));
      TextField endField() => tester.widget<TextField>(find.byType(TextField).at(1));
      expect(startField().controller!.text, '0.0');
      expect(endField().controller!.text, '10.0');

      // 按键：只更新草稿文本，父层未重置版本
      await tester.enterText(find.byType(TextField).at(0), '2.0');
      await tester.pump();
      expect(startField().controller!.text, '2.0');
      expect(hostKey.currentState!.draftChanges.last, (true, '2.0'));

      // 回车提交
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      expect(commits.last, (true, '2.0'));

      // 外部变更（已提交值变化 + 版本递增）：即使起点输入框仍聚焦也覆盖陈旧草稿
      hostKey.currentState!.applyExternal(startMs: 5000, endMs: 9000);
      await tester.pump();
      expect(startField().controller!.text, '5.0');
      expect(endField().controller!.text, '9.0');

      // 草稿偏离后，外部提交相同数值（仍递增版本）也必须覆盖
      await tester.enterText(find.byType(TextField).at(0), '7.5');
      await tester.pump();
      expect(startField().controller!.text, '7.5');
      hostKey.currentState!.applyExternal(startMs: 5000, endMs: 9000);
      await tester.pump();
      expect(startField().controller!.text, '5.0');

      // 失焦提交：焦点从终点移到起点时提交终点当前文本
      await tester.enterText(find.byType(TextField).at(1), '8.5');
      await tester.pump();
      await tester.tap(find.byType(TextField).at(0));
      await tester.pump();
      expect(commits.last, (false, '8.5'));
    });

    testWidgets('未编辑失焦不提交；编辑后失焦才提交', (tester) async {
      final commits = <(bool, String)>[];
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: _EditorHost(commits: commits))),
      );
      await tester.tap(find.byType(TextField).at(0));
      await tester.pump();
      await tester.tap(find.byType(TextField).at(1));
      await tester.pump();
      expect(commits, isEmpty, reason: '文本未改动时失焦不得提交');

      await tester.enterText(find.byType(TextField).at(0), '3.0');
      await tester.pump();
      await tester.tap(find.byType(TextField).at(1));
      await tester.pump();
      expect(commits, [(true, '3.0')]);
    });
  });
}

class _EditorHost extends StatefulWidget {
  final List<(bool, String)> commits;

  const _EditorHost({super.key, required this.commits});

  @override
  State<_EditorHost> createState() => _EditorHostState();
}

class _EditorHostState extends State<_EditorHost> {
  String _startText = '0.0';
  String _endText = '10.0';
  int _revision = 0;
  final List<(bool, String)> draftChanges = [];

  void applyExternal({required int startMs, required int endMs}) {
    setState(() {
      _startText = (startMs / 1000).toStringAsFixed(1);
      _endText = (endMs / 1000).toStringAsFixed(1);
      _revision++;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: TrimRangeEditor(
        startMs: 0,
        endMs: 10000,
        startText: _startText,
        endText: _endText,
        draftRevision: _revision,
        currentMs: 0,
        onDraftChanged: (isStart, text) {
          // 仅记录草稿，不递增版本（模拟工作流不因按键重建输入框）
          draftChanges.add((isStart, text));
        },
        onCommitField: (isStart, text) {
          widget.commits.add((isStart, text));
        },
      ),
    );
  }
}
