// test/local_video_picker_sheet_test.dart — 本地加密视频选择器组件测试（多选名额/已添加禁用/单选校验）

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/models/video_item.dart';
import 'package:sn_player/theme/app_theme.dart';
import 'package:sn_player/widgets/local_video_picker_sheet.dart';

void main() {
  VideoItem video(String id, String name) {
    return VideoItem(
      id: id,
      encPath: '/lock/sn3_$id.enc',
      displayName: name,
      fileSize: 1024,
      encryptedAt: DateTime(2026, 12, 30, 10, 0),
    );
  }

  testWidgets('多选弹窗：显示列表、已添加禁用、受剩余名额限制并返回选中项', (tester) async {
    final videos = [
      video('a' * 32, '已添加.mp4'),
      video('b' * 32, '视频B.mp4'),
      video('c' * 32, '视频C.mp4'),
    ];
    List<VideoItem>? picked;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  picked = await LocalVideoPickerSheet.showMulti(
                    context,
                    videos: videos,
                    title: '选择本地加密视频',
                    confirmLabel: '上传',
                    confirmLabelForCount: (count) => '上传（$count）',
                    alreadyAdded: {'a' * 32},
                    maxSelection: 2,
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('选择本地加密视频'), findsOneWidget);
    expect(find.text('已添加.mp4'), findsOneWidget);
    expect(find.text('视频B.mp4'), findsOneWidget);
    expect(find.text('已添加'), findsOneWidget);
    expect(find.text('已选 0/2'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('已添加.mp4'));
    await tester.pump();
    expect(find.text('已选 0/2'), findsOneWidget);

    await tester.tap(find.text('视频B.mp4'));
    await tester.tap(find.text('视频C.mp4'));
    await tester.pump();
    expect(find.text('已选 2/2'), findsOneWidget);
    expect(find.text('上传（2）'), findsOneWidget);

    await tester.tap(find.text('上传（2）'));
    await tester.pumpAndSettle();
    expect(picked?.map((item) => item.displayName).toList(), ['视频B.mp4', '视频C.mp4']);
  });

  testWidgets('单选校验失败时内联报错，合法项可选并返回', (tester) async {
    final videos = [
      video('a' * 32, '不支持.avi'),
      video('b' * 32, '可用.mp4'),
    ];
    VideoItem? picked;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  picked = await LocalVideoPickerSheet.showSingle(
                    context,
                    videos: videos,
                    validateSingle: (video) =>
                        video.displayName.endsWith('.avi') ? '不支持的视频格式' : null,
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('不支持.avi'));
    await tester.pump();
    expect(find.text('不支持的视频格式'), findsOneWidget);
    expect(picked, isNull);

    await tester.tap(find.text('可用.mp4'));
    await tester.pumpAndSettle();
    expect(picked?.displayName, '可用.mp4');
  });
}
