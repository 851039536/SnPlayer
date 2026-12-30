// lib/widgets/remote/remote_path_bar.dart — 云空间路径栏骨架（返回上级按钮 + 路径内容 + 可选尾部）

import 'package:flutter/material.dart';

import '../../theme/app_sizes.dart';
import '../../theme/app_spacing.dart';

/// 云空间路径栏骨架（目录页与移动目标选择器共用）
class RemotePathBar extends StatelessWidget {
  /// 是否显示返回上级按钮
  final bool showGoUp;

  /// 返回上级回调；为 null 时按钮禁用（已在根前缀）
  final VoidCallback? onGoUp;

  final Widget child;
  final Widget? trailing;
  final bool showBottomBorder;

  const RemotePathBar({
    super.key,
    this.showGoUp = false,
    this.onGoUp,
    required this.child,
    this.trailing,
    this.showBottomBorder = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: AppSizes.compactRowHeight,
      decoration: showBottomBorder
          ? BoxDecoration(
              border: Border(
                bottom: BorderSide(color: Theme.of(context).dividerColor),
              ),
            )
          : null,
      child: Row(
        children: [
          if (showGoUp)
            IconButton(
              tooltip: '返回上级',
              icon: const Icon(Icons.arrow_upward_rounded),
              onPressed: onGoUp,
            ),
          Expanded(child: child),
          if (trailing != null)
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.spacing3),
              child: trailing!,
            ),
        ],
      ),
    );
  }
}
