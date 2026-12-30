// lib/widgets/folder_manage_sheet.dart — 文件夹管理底部弹窗（列表/就地增删改，编辑对话框见 folder_edit_dialogs.dart）

import 'package:flutter/material.dart';

import '../models/video_folder.dart';
import '../theme/app_colors.dart';
import '../theme/app_radius.dart';
import '../theme/app_sizes.dart';
import '../theme/app_spacing.dart';
import '../utils/color_utils.dart';
import 'app_bottom_sheet.dart';
import 'app_icon_tile.dart';
import 'app_menu_item.dart';
import 'app_snack_bar.dart';
import 'folder_edit_dialogs.dart';

/// 文件夹管理弹窗（BottomSheet）
///
/// 支持创建/重命名/改色/删除文件夹，弹窗内就地刷新。
class FolderManageSheet extends StatefulWidget {
  final List<VideoFolder> folders;

  /// 物理目录名 → 视频数量（由调用方聚合，避免弹窗层感知视频列表）
  final Map<String, int> videoCounts;
  final Future<VideoFolder?> Function(String displayName, String color)
      onCreate;
  final Future<bool> Function(String folderName, String newName) onRename;
  final Future<bool> Function(String folderName, String color) onRecolor;
  final Future<DeleteFolderResult> Function(String folderName) onDelete;

  const FolderManageSheet({
    super.key,
    required this.folders,
    required this.videoCounts,
    required this.onCreate,
    required this.onRename,
    required this.onRecolor,
    required this.onDelete,
  });

  /// 显示文件夹管理弹窗
  static Future<void> show(
    BuildContext context, {
    required List<VideoFolder> folders,
    required Map<String, int> videoCounts,
    required Future<VideoFolder?> Function(String displayName, String color)
        onCreate,
    required Future<bool> Function(String folderName, String newName) onRename,
    required Future<bool> Function(String folderName, String color) onRecolor,
    required Future<DeleteFolderResult> Function(String folderName) onDelete,
  }) {
    return AppBottomSheet.show<void>(
      context,
      builder: (_) => FolderManageSheet(
        folders: folders,
        videoCounts: videoCounts,
        onCreate: onCreate,
        onRename: onRename,
        onRecolor: onRecolor,
        onDelete: onDelete,
      ),
    );
  }

  @override
  State<FolderManageSheet> createState() => _FolderManageSheetState();
}

class _FolderManageSheetState extends State<FolderManageSheet> {
  /// 本地可变副本：弹窗内增删改后就地刷新，无需重开
  /// （show 时传入的 widget.folders 是快照，StatefulWidget 不监听 Provider）
  late final List<VideoFolder> _folders =
      widget.folders.map(_localCopy).toList();

  /// 复制一份模型，避免就地编辑污染 Provider 持有的实例
  static VideoFolder _localCopy(VideoFolder folder) {
    return VideoFolder(
      name: folder.name,
      displayName: folder.displayName,
      color: folder.color,
    );
  }

  int _countOf(VideoFolder folder) => widget.videoCounts[folder.name] ?? 0;

  @override
  Widget build(BuildContext context) {
    return AppBottomSheet(
      title: '管理文件夹',
      trailing: TextButton.icon(
        onPressed: () => _showCreateDialog(context),
        icon: const Icon(Icons.add, size: AppSizes.iconLg),
        label: const Text('新建'),
      ),
      child: _buildFolderList(context),
    );
  }

  /// 文件夹列表：空态提示或可就地刷新的列表
  Widget _buildFolderList(BuildContext context) {
    if (_folders.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(AppSpacing.spacing8),
        child: Text(
          '还没有文件夹，点击右上角创建一个吧',
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
        ),
      );
    }
    return ListView.separated(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding:
          const EdgeInsets.symmetric(horizontal: AppSpacing.sheetHorizontal),
      itemCount: _folders.length,
      separatorBuilder: (_, __) => const SizedBox(height: AppSpacing.spacing3),
      itemBuilder: (context, index) =>
          _buildFolderRow(context, _folders[index]),
    );
  }

  Widget _buildFolderRow(BuildContext context, VideoFolder folder) {
    final colorScheme = Theme.of(context).colorScheme;
    final color = ColorUtils.parseFolderColor(folder.color, AppColors.brand);

    return Container(
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
      child: ListTile(
        leading: AppIconTile(
          icon: Icons.folder_rounded,
          color: color,
          size: AppSizes.iconButtonSm,
          iconSize: AppSizes.iconMd,
          alpha: 0.2,
        ),
        title: Text(folder.displayName),
        subtitle: Text(
          '${_countOf(folder)} 个视频',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
        ),
        trailing: PopupMenuButton<String>(
          onSelected: (action) {
            switch (action) {
              case 'rename':
                _showRenameDialog(context, folder);
                break;
              case 'color':
                _showColorPicker(context, folder);
                break;
              case 'delete':
                _showDeleteConfirm(context, folder);
                break;
            }
          },
          itemBuilder: (_) => const [
            PopupMenuItem(
              value: 'rename',
              child: AppMenuItem(
                icon: Icons.edit_rounded,
                label: '重命名',
              ),
            ),
            PopupMenuItem(
              value: 'color',
              child: AppMenuItem(
                icon: Icons.color_lens_outlined,
                label: '修改颜色',
              ),
            ),
            PopupMenuItem(
              value: 'delete',
              child: AppMenuItem(
                icon: Icons.delete_outline_rounded,
                label: '删除',
                destructive: true,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showCreateDialog(BuildContext context) async {
    final created = await FolderEditDialogs.showCreate(
      context,
      isDuplicate: (name, {excludeName}) => VideoFolder.hasDuplicateDisplayName(
          _folders, name,
          excludeName: excludeName),
      onCreate: widget.onCreate,
    );
    if (!mounted || created == null) {
      return;
    }
    _addFolder(_localCopy(created));
  }

  Future<void> _showRenameDialog(
    BuildContext context,
    VideoFolder folder,
  ) async {
    final newName = await FolderEditDialogs.showRename(
      context,
      folder,
      isDuplicate: (name, {excludeName}) => VideoFolder.hasDuplicateDisplayName(
          _folders, name,
          excludeName: excludeName),
      onRename: widget.onRename,
    );
    if (!mounted || newName == null) {
      return;
    }
    _replaceFolder(folder.name, displayName: newName);
  }

  Future<void> _showColorPicker(
    BuildContext context,
    VideoFolder folder,
  ) async {
    final result = await FolderEditDialogs.showColor(
      context,
      folder,
      onRecolor: widget.onRecolor,
    );
    if (!mounted || result == null) {
      return;
    }
    if (result.success) {
      _replaceFolder(folder.name, color: result.color);
    } else {
      _showError('修改颜色失败，请重试');
    }
  }

  Future<void> _showDeleteConfirm(
    BuildContext context,
    VideoFolder folder,
  ) async {
    final result = await FolderEditDialogs.showDelete(
      context,
      folder,
      onDelete: widget.onDelete,
    );
    if (!mounted || result == null) {
      return;
    }
    switch (result) {
      case DeleteFolderResult.success:
        _removeFolder(folder.name);
        break;
      case DeleteFolderResult.notEmpty:
        _showError('无法删除非空文件夹，请先移出其中的视频');
        break;
      case DeleteFolderResult.notFound:
        // 已被删除：同步本地列表即可，无需报错
        _removeFolder(folder.name);
        break;
      case DeleteFolderResult.saveFailed:
        _showError('删除失败：文件夹信息保存出错，请重试');
        break;
    }
  }

  /// 显示错误提示（弹窗关闭后仍可见）
  void _showError(String message) {
    AppSnackBar.showError(context, message);
  }

  /// 就地替换某文件夹的显示名/颜色并刷新弹窗列表
  void _replaceFolder(String name, {String? displayName, String? color}) {
    final index = _folders.indexWhere((f) => f.name == name);
    if (index == -1) {
      return;
    }
    setState(() {
      if (displayName != null) {
        _folders[index].displayName = displayName;
      }
      if (color != null) {
        _folders[index].color = color;
      }
    });
  }

  /// 就地移除某文件夹并刷新弹窗列表
  void _removeFolder(String name) {
    setState(() {
      _folders.removeWhere((f) => f.name == name);
    });
  }

  /// 就地追加新建的文件夹并刷新弹窗列表（无需重开弹窗）
  void _addFolder(VideoFolder folder) {
    setState(() {
      _folders.add(folder);
    });
  }
}
