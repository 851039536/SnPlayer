// test/video_card_layout_test.dart — 卡片信息区高度随文字缩放计算且两行标题不溢出（1.3 倍上限）

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/models/video_item.dart';
import 'package:sn_player/theme/app_theme.dart';
import 'package:sn_player/utils/grid_geometry.dart';
import 'package:sn_player/widgets/video_card.dart';

void main() {
  testWidgets('360dp 两列宽度、1.3 倍文字缩放下两行标题不溢出且元信息使用短日期', (tester) async {
    final now = DateTime.now();
    final video = VideoItem(
      id: 'v1',
      encPath: '/tmp/sn3_v1.enc',
      displayName: '这是一个很长的视频文件名称用于验证两行标题不会被裁切或压到元信息上',
      fileSize: 123 * 1024 * 1024,
      encryptedAt: DateTime(now.year, 12, 30, 20, 44),
    );
    const cardWidth = 162.0;
    const scaler = TextScaler.linear(1.3);
    final infoHeight = GridGeometry.cardInfoHeight(scaler);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: MediaQuery(
          data: const MediaQueryData(textScaler: scaler),
          child: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: cardWidth,
                height: GridGeometry.itemHeight(cardWidth, infoHeight),
                child: VideoCard(video: video, onTap: () {}),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.textContaining('12-30 20:44'), findsOneWidget);
  });
}
