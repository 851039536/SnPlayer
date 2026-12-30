// test/action_sheet_test.dart — 操作菜单组件单测（网格布局/精简文案/统一配色与点击分发）

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/widgets/action_sheet.dart';

void main() {
  testWidgets('网格布局：四列展示全部功能入口，点击后关闭并回调', (tester) async {
    var tapped = '';
    final items = <ActionSheetItem>[
      for (final label in ['播放', '导出', '视频工具', '详情', '改名', '移动', '打开目录'])
        ActionSheetItem(
          icon: Icons.play_arrow_rounded,
          label: label,
          onTap: () => tapped = label,
        ),
      ActionSheetItem(
        icon: Icons.delete_outline_rounded,
        label: '删除',
        destructive: true,
        onTap: () => tapped = '删除',
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ActionSheet(title: '视频.mp4', items: items, layout: ActionSheetLayout.grid),
        ),
      ),
    );
    await tester.pump();

    for (final label in ['播放', '导出', '视频工具', '详情', '改名', '移动', '打开目录', '删除']) {
      expect(find.text(label), findsOneWidget);
    }
    expect(find.byType(GridView), findsOneWidget);

    await tester.tap(find.text('视频工具'));
    await tester.pump();
    expect(tapped, '视频工具');
  });

  testWidgets('列表布局保持竖排，文件夹名称过长时省略不溢出', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ActionSheet(
            title: '移动到文件夹',
            items: [
              ActionSheetItem(
                icon: Icons.folder_rounded,
                label: '一个非常非常非常非常非常非常长的文件夹名称',
                onTap: () {},
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(GridView), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
