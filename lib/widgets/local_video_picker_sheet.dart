// lib/widgets/local_video_picker_sheet.dart — 本地加密视频选择底部弹窗（单选/多选，云端上传与视频工具共用）

import 'package:flutter/material.dart';

import '../models/video_item.dart';
import '../theme/app_font_size.dart';
import '../theme/app_sizes.dart';
import '../theme/app_spacing.dart';
import 'app_bottom_sheet.dart';
import 'app_sheet_frame.dart';

/// 本地加密视频选择弹窗
///
/// 单选模式点击即返回（可带格式校验，失败在弹窗顶部内联提示）；
/// 多选模式支持已添加项禁用与剩余名额限制，底部固定「取消 / 确认」。
class LocalVideoPickerSheet extends StatefulWidget {
  final List<VideoItem> videos;
  final String title;
  final bool multiSelect;
  final Set<String> alreadyAdded;
  final int? maxSelection;
  final String confirmLabel;
  final String Function(int count)? confirmLabelForCount;
  final String? Function(VideoItem video)? validateSingle;
  final String emptyText;

  const LocalVideoPickerSheet({
    super.key,
    required this.videos,
    required this.title,
    required this.multiSelect,
    this.alreadyAdded = const <String>{},
    this.maxSelection,
    this.confirmLabel = '确认',
    this.confirmLabelForCount,
    this.validateSingle,
    this.emptyText = '媒体库中没有可用视频',
  });

  /// 选择单个视频（取消返回 null）
  static Future<VideoItem?> showSingle(
    BuildContext context, {
    required List<VideoItem> videos,
    String title = '添加一个视频',
    String? Function(VideoItem video)? validateSingle,
    String emptyText = '媒体库中没有可用视频',
  }) {
    return AppBottomSheet.show<VideoItem>(
      context,
      builder: (_) => LocalVideoPickerSheet(
        videos: videos,
        title: title,
        multiSelect: false,
        validateSingle: validateSingle,
        emptyText: emptyText,
      ),
    );
  }

  /// 多选视频（取消返回 null）
  static Future<List<VideoItem>?> showMulti(
    BuildContext context, {
    required List<VideoItem> videos,
    required String title,
    required String confirmLabel,
    String Function(int count)? confirmLabelForCount,
    Set<String> alreadyAdded = const <String>{},
    int? maxSelection,
    String emptyText = '媒体库中没有可用视频',
  }) {
    return AppBottomSheet.show<List<VideoItem>>(
      context,
      builder: (_) => LocalVideoPickerSheet(
        videos: videos,
        title: title,
        multiSelect: true,
        alreadyAdded: alreadyAdded,
        maxSelection: maxSelection,
        confirmLabel: confirmLabel,
        confirmLabelForCount: confirmLabelForCount,
        emptyText: emptyText,
      ),
    );
  }

  @override
  State<LocalVideoPickerSheet> createState() => _LocalVideoPickerSheetState();
}

class _LocalVideoPickerSheetState extends State<LocalVideoPickerSheet> {
  final Set<String> _selectedIds = <String>{};
  String? _singleError;

  bool _isAdded(VideoItem video) => widget.alreadyAdded.contains(video.id);

  int get _maxSelection => widget.maxSelection ?? widget.videos.length;

  bool get _slotsFull => _selectedIds.length >= _maxSelection;

  void _selectSingle(VideoItem video) {
    final error = widget.validateSingle?.call(video);
    if (error != null) {
      setState(() => _singleError = error);
      return;
    }
    Navigator.pop(context, video);
  }

  void _toggle(VideoItem video) {
    if (_isAdded(video)) {
      return;
    }
    final selected = _selectedIds.contains(video.id);
    if (!selected && _slotsFull) {
      return;
    }
    setState(() {
      if (selected) {
        _selectedIds.remove(video.id);
      } else {
        _selectedIds.add(video.id);
      }
    });
  }

  void _confirm() {
    final result = widget.videos
        .where((video) => _selectedIds.contains(video.id))
        .toList(growable: false);
    Navigator.pop(context, result);
  }

  String _confirmLabel() {
    if (_selectedIds.isEmpty) {
      return widget.confirmLabel;
    }
    final formatter = widget.confirmLabelForCount;
    if (formatter != null) {
      return formatter(_selectedIds.length);
    }
    return '${widget.confirmLabel}（${_selectedIds.length}）';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final Widget body;
    if (widget.videos.isEmpty) {
      body = Center(
        child: Text(
          widget.emptyText,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium
              ?.copyWith(color: colorScheme.onSurfaceVariant),
        ),
      );
    } else if (widget.multiSelect) {
      body = ListView.builder(
        itemCount: widget.videos.length,
        itemBuilder: (context, index) =>
            _buildMultiRow(context, widget.videos[index]),
      );
    } else {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_singleError != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.sheetHorizontal,
                AppSpacing.spacing3,
                AppSpacing.sheetHorizontal,
                AppSpacing.spacing1,
              ),
              child: Text(
                _singleError!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.error,
                ),
              ),
            ),
          Expanded(
            child: ListView.builder(
              itemCount: widget.videos.length,
              itemBuilder: (context, index) =>
                  _buildSingleRow(context, widget.videos[index]),
            ),
          ),
        ],
      );
    }

    return AppSheetFrame(
      title: widget.title,
      leadingIcon: Icons.video_library_rounded,
      heightFactor: 0.72,
      maxHeight: 560,
      trailing: widget.multiSelect && widget.maxSelection != null
          ? Text(
              '已选 ${_selectedIds.length}/${widget.maxSelection}',
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: colorScheme.onSurfaceVariant),
            )
          : null,
      footer: widget.multiSelect ? _buildFooter(context) : null,
      child: body,
    );
  }

  Widget _buildSingleRow(BuildContext context, VideoItem video) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: () => _selectSingle(video),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sheetHorizontal,
          vertical: AppSpacing.spacing3,
        ),
        child: Row(
          children: [
            Expanded(child: _VideoRowText(video: video)),
            const SizedBox(width: AppSpacing.spacing3),
            Text(
              '选择',
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMultiRow(BuildContext context, VideoItem video) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final added = _isAdded(video);
    final selected = _selectedIds.contains(video.id);
    final disabled = added || (!selected && _slotsFull);
    return InkWell(
      onTap: disabled ? null : () => _toggle(video),
      child: Opacity(
        opacity: added ? 0.6 : 1,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sheetHorizontal,
            vertical: AppSpacing.spacing1,
          ),
          child: Row(
            children: [
              SizedBox(
                width: AppSizes.iconButtonXs,
                child: Checkbox(
                  value: added || selected,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onChanged: disabled ? null : (_) => _toggle(video),
                ),
              ),
              const SizedBox(width: AppSpacing.spacing2),
              Expanded(child: _VideoRowText(video: video)),
              if (added)
                Text(
                  '已添加',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFooter(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.sheetHorizontal,
        AppSpacing.spacing3,
        AppSpacing.sheetHorizontal,
        AppSpacing.spacing3,
      ),
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton(
              onPressed: () => Navigator.pop(context),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, AppSizes.playerTouchHeight),
              ),
              child: const Text('取消'),
            ),
          ),
          const SizedBox(width: AppSpacing.spacing3),
          Expanded(
            child: FilledButton.icon(
              onPressed: _selectedIds.isEmpty ? null : _confirm,
              style: FilledButton.styleFrom(
                minimumSize: const Size(0, AppSizes.playerTouchHeight),
              ),
              icon: widget.multiSelect
                  ? const Icon(Icons.check_rounded, size: AppSizes.iconSm)
                  : const SizedBox.shrink(),
              label: Text(_confirmLabel()),
            ),
          ),
        ],
      ),
    );
  }
}

/// 视频选择行文本（名称 + 时长/分辨率/大小）
class _VideoRowText extends StatelessWidget {
  final VideoItem video;

  const _VideoRowText({required this.video});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final meta = video.mediaMetaLabel;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          video.displayName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: textTheme.bodyMedium?.copyWith(
            color: colorScheme.onSurface,
            fontSize: AppFontSize.compact,
          ),
        ),
        const SizedBox(height: AppSpacing.spacing1),
        Text(
          meta,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: textTheme.bodySmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
            fontSize: AppFontSize.xs,
          ),
        ),
      ],
    );
  }
}
