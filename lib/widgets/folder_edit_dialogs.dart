// lib/widgets/folder_edit_dialogs.dart — 文件夹新建/重命名/改色/删除对话框（纯 UI，结果经返回值交回调用方）

import 'package:flutter/material.dart';

import '../models/video_folder.dart';
import '../services/folder_metadata_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_sizes.dart';
import '../theme/app_spacing.dart';
import '../utils/color_utils.dart';
import 'app_dialog.dart';

/// 文件夹编辑相关对话框
///
/// 只负责弹窗交互与输入校验，增删改的落盘与列表刷新由调用方（FolderManageSheet）处理。
class FolderEditDialogs {
  FolderEditDialogs._();

  static const List<String> presetColors = AppColors.presetFolderColors;

  /// 文件夹名称长度上限（防止超长名撑破标签布局）
  static const int maxNameLength = 20;

  /// 新建文件夹；返回创建成功的文件夹，取消或失败返回 null
  static Future<VideoFolder?> showCreate(
    BuildContext context, {
    required bool Function(String name) isDuplicate,
    required Future<VideoFolder?> Function(String displayName, String color)
        onCreate,
  }) async {
    final controller = TextEditingController();
    String selectedColor = presetColors[0];
    String? errorText;
    final colorScheme = Theme.of(context).colorScheme;

    try {
      return await showDialog<VideoFolder>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: const Text('新建文件夹'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: controller,
                  maxLength: maxNameLength,
                  decoration: InputDecoration(
                    hintText: '输入文件夹名称',
                    errorText: errorText,
                  ),
                  autofocus: true,
                ),
                const SizedBox(height: AppSpacing.spacing4),
                Wrap(
                  spacing: AppSpacing.spacing3,
                  children: presetColors.map((color) {
                    final parsed = ColorUtils.parseHexColor(color);
                    return GestureDetector(
                      onTap: () {
                        setDialogState(() {
                          selectedColor = color;
                        });
                      },
                      child: Container(
                        width: AppSizes.colorSwatch,
                        height: AppSizes.colorSwatch,
                        decoration: BoxDecoration(
                          color: parsed,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: selectedColor == color
                                ? colorScheme.onSurface
                                : Colors.transparent,
                            width: 2.5,
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () async {
                  final name = controller.text.trim();
                  if (name.isEmpty) {
                    setDialogState(() => errorText = '请输入文件夹名称');
                    return;
                  }
                  if (isDuplicate(name)) {
                    setDialogState(() => errorText = '已存在同名文件夹');
                    return;
                  }
                  final created = await onCreate(name, selectedColor);
                  if (!ctx.mounted) {
                    return;
                  }
                  if (created != null) {
                    Navigator.pop(ctx, created);
                  } else {
                    setDialogState(() => errorText = '创建失败，请重试');
                  }
                },
                child: const Text('创建'),
              ),
            ],
          ),
        ),
      );
    } finally {
      controller.dispose();
    }
  }

  /// 重命名文件夹；返回新显示名，取消或失败返回 null
  static Future<String?> showRename(
    BuildContext context,
    VideoFolder folder, {
    required bool Function(String name, {String? excludeName}) isDuplicate,
    required Future<bool> Function(String folderName, String newName) onRename,
  }) async {
    final controller = TextEditingController(text: folder.displayName);
    String? errorText;

    try {
      return await showDialog<String>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: const Text('重命名文件夹'),
            content: TextField(
              controller: controller,
              maxLength: maxNameLength,
              decoration: InputDecoration(
                hintText: '输入新名称',
                errorText: errorText,
              ),
              autofocus: true,
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () async {
                  final newName = controller.text.trim();
                  if (newName.isEmpty) {
                    setDialogState(() => errorText = '请输入新名称');
                    return;
                  }
                  // 名称未变化：直接关闭，不触发保存
                  if (newName == folder.displayName) {
                    Navigator.pop(ctx);
                    return;
                  }
                  if (isDuplicate(newName, excludeName: folder.name)) {
                    setDialogState(() => errorText = '已存在同名文件夹');
                    return;
                  }
                  final ok = await onRename(folder.name, newName);
                  if (!ctx.mounted) {
                    return;
                  }
                  if (ok) {
                    Navigator.pop(ctx, newName);
                  } else {
                    setDialogState(() => errorText = '重命名失败，请重试');
                  }
                },
                child: const Text('确定'),
              ),
            ],
          ),
        ),
      );
    } finally {
      controller.dispose();
    }
  }

  /// 修改文件夹颜色；返回是否成功与所选颜色，取消返回 null
  static Future<({bool success, String color})?> showColor(
    BuildContext context,
    VideoFolder folder, {
    required Future<bool> Function(String folderName, String color) onRecolor,
  }) {
    final colorScheme = Theme.of(context).colorScheme;

    return showDialog<({bool success, String color})>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('修改颜色'),
        content: Wrap(
          spacing: AppSpacing.spacing4,
          runSpacing: AppSpacing.spacing4,
          children: presetColors.map((color) {
            final parsed = ColorUtils.parseHexColor(color);
            final isSelected = folder.color == color;
            return GestureDetector(
              onTap: () async {
                final ok = await onRecolor(folder.name, color);
                if (!ctx.mounted) {
                  return;
                }
                Navigator.pop(ctx, (success: ok, color: color));
              },
              child: Container(
                width: AppSizes.iconButtonMd,
                height: AppSizes.iconButtonMd,
                decoration: BoxDecoration(
                  color: parsed,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: isSelected
                        ? colorScheme.onSurface
                        : Colors.transparent,
                    width: 3,
                  ),
                ),
                child: isSelected
                    ? Icon(
                        Icons.check,
                        color: colorScheme.onSurface,
                        size: AppSizes.iconSm,
                      )
                    : null,
              ),
            );
          }).toList(),
        ),
      ),
    );
  }

  /// 删除文件夹确认；返回删除结果，取消返回 null
  static Future<DeleteFolderResult?> showDelete(
    BuildContext context,
    VideoFolder folder, {
    required Future<DeleteFolderResult> Function(String folderName) onDelete,
  }) {
    return showDialog<DeleteFolderResult>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除文件夹'),
        content: Text(
          '确定要删除「${folder.displayName}」吗？\n（只能删除空文件夹）',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            style: AppDialog.destructiveButtonStyle(
              Theme.of(context).colorScheme,
            ),
            onPressed: () async {
              final result = await onDelete(folder.name);
              if (!ctx.mounted) {
                return;
              }
              Navigator.pop(ctx, result);
            },
            child: const Text('删除'),
          ),
        ],
      ),
    );
  }
}
