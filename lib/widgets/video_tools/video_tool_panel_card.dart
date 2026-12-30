// lib/widgets/video_tools/video_tool_panel_card.dart — 视频工具面板卡片外壳（统一边框/圆角/底色/标题与说明排版）

import 'package:flutter/material.dart';

import '../../theme/app_font_size.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';

/// 视频工具面板卡片
///
/// 统一「surface 底色 + outlineVariant 边框 + 圆角 + spacing4 内边距」外壳，
/// 以及标题/副标题/右侧操作与底部说明的排版；各面板只负责业务内容。
class VideoToolPanelCard extends StatelessWidget {
  final String? title;
  final String? subtitle;
  final Widget? trailing;
  final Widget? header;
  final Widget child;

  const VideoToolPanelCard({
    super.key,
    this.title,
    this.subtitle,
    this.trailing,
    this.header,
    required this.child,
  });

  /// 面板标题样式（各面板说明/提示可复用）
  static TextStyle? titleStyle(BuildContext context) =>
      Theme.of(context).textTheme.titleSmall?.copyWith(
            fontSize: AppFontSize.compact,
          );

  /// 面板次要说明样式（提示/空态/错误共用）
  static TextStyle? hintStyle(BuildContext context, {bool error = false}) {
    final theme = Theme.of(context);
    return theme.textTheme.bodySmall?.copyWith(
      color:
          error ? theme.colorScheme.error : theme.colorScheme.onSurfaceVariant,
      fontSize: AppFontSize.xs,
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final headerWidget = header ??
        (title == null
            ? null
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title!,
                          style: textTheme.titleSmall
                              ?.copyWith(fontSize: AppFontSize.compact),
                        ),
                        if (subtitle != null) ...[
                          const SizedBox(height: AppSpacing.spacing1),
                          Text(
                            subtitle!,
                            style: textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                              fontSize: AppFontSize.xs,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (trailing != null) ...[
                    const SizedBox(width: AppSpacing.spacing3),
                    trailing!,
                  ],
                ],
              ));
    return Container(
      padding: const EdgeInsets.all(AppSpacing.spacing4),
      decoration: BoxDecoration(
        border: Border.all(color: colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(AppRadius.md),
        color: colorScheme.surface,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (headerWidget != null) ...[
            headerWidget,
            const SizedBox(height: AppSpacing.spacing2),
          ],
          child,
        ],
      ),
    );
  }
}
