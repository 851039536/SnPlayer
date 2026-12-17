// lib/widgets/folder_edit_dialogs.dart — 文件夹新建/重命名/改色/删除对话框（纯 UI，结果经返回值交回调用方）

import 'package:flutter/material.dart';

import '../models/video_folder.dart';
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
  }) {
    String selectedColor = presetColors[0];

    return AppDialog.prompt<VideoFolder>(
      context,
      title: '新建文件夹',
      confirmText: '创建',
      hintText: '输入文件夹名称',
      maxLength: maxNameLength,
      extra: (ctx, setDialogState) => Wrap(
        spacing: AppSpacing.spacing3,
        children: presetColors.map((color) {
          return GestureDetector(
            onTap: () => setDialogState(() => selectedColor = color),
            child: _Swatch(
              color: color,
              isSelected: selectedColor == color,
              size: AppSizes.colorSwatch,
              borderWidth: 2.5,
            ),
          );
        }).toList(),
      ),
      onSubmit: (name) async {
        if (name.isEmpty) {
          return (result: null, error: '请输入文件夹名称');
        }
        if (isDuplicate(name)) {
          return (result: null, error: '已存在同名文件夹');
        }
        final created = await onCreate(name, selectedColor);
        if (created == null) {
          return (result: null, error: '创建失败，请重试');
        }
        return (result: created, error: null);
      },
    );
  }

  /// 重命名文件夹；返回新显示名，取消或失败返回 null
  static Future<String?> showRename(
    BuildContext context,
    VideoFolder folder, {
    required bool Function(String name, {String? excludeName}) isDuplicate,
    required Future<bool> Function(String folderName, String newName) onRename,
  }) {
    return AppDialog.prompt<String>(
      context,
      title: '重命名文件夹',
      confirmText: '确定',
      initialValue: folder.displayName,
      hintText: '输入新名称',
      maxLength: maxNameLength,
      onSubmit: (newName) async {
        if (newName.isEmpty) {
          return (result: null, error: '请输入新名称');
        }
        // 名称未变化：直接关闭，不触发保存
        if (newName == folder.displayName) {
          return (result: null, error: null);
        }
        if (isDuplicate(newName, excludeName: folder.name)) {
          return (result: null, error: '已存在同名文件夹');
        }
        final ok = await onRename(folder.name, newName);
        if (!ok) {
          return (result: null, error: '重命名失败，请重试');
        }
        return (result: newName, error: null);
      },
    );
  }

  /// 修改文件夹颜色；返回是否成功与所选颜色，取消返回 null
  static Future<({bool success, String color})?> showColor(
    BuildContext context,
    VideoFolder folder, {
    required Future<bool> Function(String folderName, String color) onRecolor,
  }) {
    return showDialog<({bool success, String color})>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('修改颜色'),
        content: Wrap(
          spacing: AppSpacing.spacing4,
          runSpacing: AppSpacing.spacing4,
          children: presetColors.map((color) {
            final isSelected = folder.color == color;
            return GestureDetector(
              onTap: () async {
                final ok = await onRecolor(folder.name, color);
                if (!ctx.mounted) {
                  return;
                }
                Navigator.pop(ctx, (success: ok, color: color));
              },
              child: _Swatch(
                color: color,
                isSelected: isSelected,
                size: AppSizes.iconButtonMd,
                borderWidth: 3,
                showCheck: isSelected,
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
  }) async {
    final confirmed = await AppDialog.confirm(
      context,
      title: '删除文件夹',
      message: '确定要删除「${folder.displayName}」吗？\n（只能删除空文件夹）',
      confirmText: '删除',
      destructive: true,
    );
    if (confirmed != true) {
      return null;
    }
    return onDelete(folder.name);
  }
}

/// 文件夹颜色色块（新建与改色弹窗共用）
class _Swatch extends StatelessWidget {
  final String color;
  final bool isSelected;
  final double size;
  final double borderWidth;
  final bool showCheck;

  const _Swatch({
    required this.color,
    required this.isSelected,
    required this.size,
    required this.borderWidth,
    this.showCheck = false,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: ColorUtils.parseHexColor(color),
        shape: BoxShape.circle,
        border: Border.all(
          color: isSelected ? colorScheme.onSurface : Colors.transparent,
          width: borderWidth,
        ),
      ),
      child: showCheck
          ? Icon(
              Icons.check,
              color: colorScheme.onSurface,
              size: AppSizes.iconSm,
            )
          : null,
    );
  }
}
