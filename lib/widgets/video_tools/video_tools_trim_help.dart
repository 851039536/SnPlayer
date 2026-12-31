// lib/widgets/video_tools/video_tools_trim_help.dart — 裁剪说明弹窗（快速/精确模式与时间轴操作说明）

import 'package:flutter/material.dart';

import '../../theme/app_font_size.dart';
import '../../theme/app_spacing.dart';
import '../app_dialog.dart';

/// 展示裁剪说明弹窗
void showTrimHelpDialog(BuildContext context) {
  final colorScheme = Theme.of(context).colorScheme;
  final titleStyle = TextStyle(
    color: colorScheme.onSurface,
    fontSize: AppFontSize.compact,
    fontWeight: FontWeight.w600,
  );
  final bodyStyle = TextStyle(
    color: colorScheme.onSurfaceVariant,
    fontSize: AppFontSize.xs,
    height: 1.5,
  );
  Widget section(String title, String body) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.spacing3),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: titleStyle),
          const SizedBox(height: AppSpacing.spacing1),
          Text(body, style: bodyStyle),
        ],
      ),
    );
  }

  showDialog<void>(
    context: context,
    builder: (dialogContext) => AppDialog.build(
      dialogContext,
      title: '裁剪说明',
      icon: Icons.help_outline_rounded,
      content: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            section(
              '快速（关键帧对齐）',
              '按关键帧切割、不重编码，速度快且画质无损；起点会吸附到最近的关键帧（可能偏差几秒）。'
              '不支持流拷贝的编码会提示切换精确模式。',
            ),
            section(
              '精确（重编码）',
              '逐帧重编码，起止位置精确到画面帧，速度较慢且画质有轻微损失。',
            ),
            section(
              '时间轴操作',
              '拖动手柄改范围并预览，按住 Shift 精细拖动（0.1 秒/像素）；'
              '轨道点击或拖动定位（两行模式下仅在本行内）。',
            ),
            section(
              '精细调节（两行）',
              '把一条时间轴按先后折成两行：上行前半段、下行后半段，'
              '起点和终点仍是同一对手柄，拖到行尾会自动换到另一行继续。',
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('知道了'),
        ),
      ],
    ),
  );
}
