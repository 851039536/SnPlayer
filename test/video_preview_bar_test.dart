// test/video_preview_bar_test.dart — 预览播放条窄屏布局回归（文件名/元信息收缩省略、操作按钮不溢出）

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/models/video_item.dart';
import 'package:sn_player/widgets/video_tools/video_preview_dock.dart';

const String _longName = 'dji_fly_20260217_001930_041.mp4';

VideoItem _source() {
  final video = VideoItem(
    id: 'preview-bar',
    encPath: 'C:/lock/sn3_preview.enc',
    displayName: _longName,
    folderName: 'f',
    fileSize: 230058000,
    encryptedAt: DateTime(2026, 1, 1),
    mediaExtension: 'mp4',
  );
  video.videoWidth = 1920;
  video.videoHeight = 1080;
  video.durationMs = 109000;
  return video;
}

Future<void> _pumpBar(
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
        body: Center(
          child: SizedBox(
            width: width,
            child: PreviewPlayerBar(
              source: _source(),
              playing: false,
              enabled: true,
              positionMs: 0,
              durationMs: 109000,
              onSeekStart: () {},
              onTogglePlay: () {},
              onSeekEnd: () {},
              onReplace: () {},
              onClear: () {},
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  const cases = [
    (label: '392.7dp 手机', width: 392.7 - 24 - 2, textScale: 1.0),
    (label: '360dp 手机', width: 360.0 - 24 - 2, textScale: 1.0),
  ];
  for (final c in cases) {
    testWidgets('${c.label}：长文件名/元信息不溢出，更换与清除完整可见', (tester) async {
      await _pumpBar(tester, width: c.width, textScale: c.textScale);
      expect(tester.takeException(), isNull);
      final bar = tester.getRect(find.byType(PreviewPlayerBar));
      for (final label in ['更换', '清除']) {
        final rect = tester.getRect(find.text(label));
        expect(rect.left, greaterThanOrEqualTo(bar.left));
        expect(rect.right, lessThanOrEqualTo(bar.right));
      }
      final nameRect = tester.getRect(find.text(_longName));
      expect(nameRect.width, lessThanOrEqualTo(140));
    });
  }
}
