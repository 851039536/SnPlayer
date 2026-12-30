// lib/widgets/remote/remote_folder_picker.dart — 云空间移动目标选择底部弹窗（仅浏览根前缀内文件夹）

import 'package:flutter/material.dart';

import '../../theme/app_sizes.dart';
import '../../theme/app_spacing.dart';
import '../../utils/remote_path.dart';
import '../app_icon_tile.dart';
import '../sheet_handle.dart';

/// 选择移动目标文件夹；返回目标目录前缀，取消返回 null。
class RemoteFolderPicker extends StatefulWidget {
  final String rootPrefix;
  final String initialPrefix;
  final String noOpPrefix;
  final String? excludedPrefix;
  final Future<List<String>> Function(String prefix) loadFolders;

  const RemoteFolderPicker({
    super.key,
    required this.rootPrefix,
    required this.initialPrefix,
    required this.noOpPrefix,
    required this.loadFolders,
    this.excludedPrefix,
  });

  static Future<String?> show(
    BuildContext context, {
    required String rootPrefix,
    required String noOpPrefix,
    required Future<List<String>> Function(String prefix) loadFolders,
    String? excludedPrefix,
  }) {
    final root = normalizeRemotePrefix(rootPrefix);
    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (_) => RemoteFolderPicker(
        rootPrefix: root,
        initialPrefix: root,
        noOpPrefix: normalizeRemotePrefix(noOpPrefix),
        excludedPrefix: excludedPrefix == null
            ? null
            : normalizeRemotePrefix(excludedPrefix),
        loadFolders: loadFolders,
      ),
    );
  }

  @override
  State<RemoteFolderPicker> createState() => _RemoteFolderPickerState();
}

class _RemoteFolderPickerState extends State<RemoteFolderPicker> {
  late String _currentPrefix;
  List<String> _folders = const <String>[];
  bool _loading = true;
  String? _error;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _currentPrefix = widget.initialPrefix;
    _load(_currentPrefix);
  }

  Future<void> _load(String prefix) async {
    final gen = ++_generation;
    setState(() {
      _currentPrefix = prefix;
      _loading = true;
      _error = null;
    });
    try {
      final folders = await widget.loadFolders(prefix);
      if (!mounted || gen != _generation) {
        return;
      }
      final excluded = widget.excludedPrefix;
      setState(() {
        _folders = excluded == null
            ? folders
            : folders
                .where((folder) =>
                    !isRemotePrefixSameOrDescendant(folder, excluded))
                .toList(growable: false);
        _loading = false;
      });
    } catch (e) {
      if (!mounted || gen != _generation) {
        return;
      }
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  void _goUp() {
    if (_currentPrefix == widget.rootPrefix) {
      return;
    }
    var parent = remoteParentPrefix(_currentPrefix);
    if (parent.length < widget.rootPrefix.length ||
        !parent.startsWith(widget.rootPrefix)) {
      parent = widget.rootPrefix;
    }
    _load(parent);
  }

  bool get _canSelect {
    if (_loading || _currentPrefix == widget.noOpPrefix) {
      return false;
    }
    final excluded = widget.excludedPrefix;
    if (excluded != null &&
        isRemotePrefixSameOrDescendant(_currentPrefix, excluded)) {
      return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final height = MediaQuery.sizeOf(context).height * 0.7;
    return SafeArea(
      child: SizedBox(
        height: height,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SheetHandle(
              topPadding: AppSpacing.spacing2,
              bottomPadding: AppSpacing.spacing2,
            ),
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sheetHorizontal,
                vertical: AppSpacing.spacing3,
              ),
              child: Row(
                children: [
                  AppIconTile(
                    icon: Icons.drive_file_move_outlined,
                    color: theme.colorScheme.primary,
                    size: AppSizes.iconButtonSm,
                    iconSize: AppSizes.iconSm,
                  ),
                  const SizedBox(width: AppSpacing.spacing3),
                  Text('移动到', style: theme.textTheme.titleMedium),
                ],
              ),
            ),
            Row(
              children: [
                IconButton(
                  tooltip: '返回上级',
                  onPressed: _currentPrefix == widget.rootPrefix ? null : _goUp,
                  icon: const Icon(Icons.arrow_upward_rounded),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    reverse: true,
                    padding: const EdgeInsets.only(right: AppSpacing.spacing4),
                    child: Text(
                      _currentPrefix.isEmpty ? '存储桶根目录' : '/$_currentPrefix',
                      style: theme.textTheme.bodyMedium,
                    ),
                  ),
                ),
              ],
            ),
            const Divider(height: 1),
            Expanded(child: _buildBody(theme)),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.sheetHorizontal,
                AppSpacing.spacing3,
                AppSpacing.sheetHorizontal,
                AppSpacing.spacing3,
              ),
              child: Row(
                children: [
                  OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: OutlinedButton.styleFrom(
                      minimumSize:
                          const Size.fromHeight(AppSizes.playerTouchHeight),
                    ),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: AppSpacing.spacing3),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _canSelect
                          ? () => Navigator.of(context).pop(_currentPrefix)
                          : null,
                      style: FilledButton.styleFrom(
                        minimumSize:
                            const Size.fromHeight(AppSizes.playerTouchHeight),
                      ),
                      icon: const Icon(Icons.drive_file_move_rounded),
                      label: Text(
                        _currentPrefix == widget.noOpPrefix ? '已在该目录' : '移动到这里',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(ThemeData theme) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.spacing4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '无法加载文件夹：${_error!}',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: AppSpacing.spacing3),
              OutlinedButton(
                onPressed: () => _load(_currentPrefix),
                child: const Text('重试'),
              ),
            ],
          ),
        ),
      );
    }
    if (_folders.isEmpty) {
      return Center(
        child: Text(
          '当前目录没有子文件夹',
          style: theme.textTheme.bodySmall,
        ),
      );
    }
    return ListView.separated(
      itemCount: _folders.length,
      separatorBuilder: (_, __) => const Divider(height: 1),
      itemBuilder: (context, index) {
        final folder = _folders[index];
        return ListTile(
          leading: const Icon(Icons.folder_rounded),
          title: Text(
            remoteBaseName(folder),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => _load(folder),
        );
      },
    );
  }
}
