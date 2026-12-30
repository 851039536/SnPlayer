// lib/widgets/video_list_toolbar.dart — 列表工具条（搜索输入 / 排序下拉 / 卡片·紧凑视图切换）

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/video_sort.dart';
import '../providers/video_list_provider.dart';
import '../theme/app_colors.dart';
import '../theme/app_font_size.dart';
import '../theme/app_radius.dart';
import '../theme/app_sizes.dart';
import '../theme/app_spacing.dart';
import 'app_pressable.dart';

/// 列表工具条（对齐 fnEncryptedPlayer 的常驻工具条）
class VideoListToolbar extends StatelessWidget {
  final ValueChanged<String> onSearchChanged;
  final ValueChanged<VideoSortOption> onSortSelected;
  final VoidCallback onToggleViewMode;

  const VideoListToolbar({
    super.key,
    required this.onSearchChanged,
    required this.onSortSelected,
    required this.onToggleViewMode,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.spacing4,
        AppSpacing.spacing3,
        AppSpacing.spacing4,
        AppSpacing.spacing2,
      ),
      child: SizedBox(
        height: AppSizes.toolbarControlHeight,
        child: Row(
          children: [
            Expanded(child: _SearchField(onChanged: onSearchChanged)),
            const SizedBox(width: AppSpacing.spacing3),
            _SortButton(onSelected: onSortSelected),
            const SizedBox(width: AppSpacing.spacing3),
            _ViewModeToggle(onTap: onToggleViewMode),
          ],
        ),
      ),
    );
  }
}

/// 搜索输入框（常驻，自持输入态；清空时回调空串）
class _SearchField extends StatefulWidget {
  final ValueChanged<String> onChanged;

  const _SearchField({required this.onChanged});

  @override
  State<_SearchField> createState() => _SearchFieldState();
}

class _SearchFieldState extends State<_SearchField> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _clear() {
    _controller.clear();
    widget.onChanged('');
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: _controller,
      textInputAction: TextInputAction.search,
      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            fontSize: AppFontSize.compact,
            color: AppColors.textPrimary,
          ),
      textAlignVertical: TextAlignVertical.center,
      decoration: InputDecoration(
        hintText: '搜索视频名称…',
        prefixIcon: const Icon(
          Icons.search_rounded,
          size: AppSizes.iconXs,
          color: AppColors.textMuted,
        ),
        prefixIconConstraints: const BoxConstraints(
          minWidth: AppSpacing.spacing8,
          minHeight: AppSizes.toolbarControlHeight,
        ),
        suffixIcon: ValueListenableBuilder<TextEditingValue>(
          valueListenable: _controller,
          builder: (context, value, _) {
            if (value.text.isEmpty) {
              return const SizedBox.shrink();
            }
            return IconButton(
              icon: const Icon(Icons.close_rounded, size: AppSizes.iconXs),
              color: AppColors.textMuted,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(
                minWidth: AppSpacing.spacing8,
                minHeight: AppSizes.toolbarControlHeight,
              ),
              tooltip: '清空搜索',
              onPressed: _clear,
            );
          },
        ),
        suffixIconConstraints: const BoxConstraints(
          minWidth: AppSpacing.spacing8,
          minHeight: AppSizes.toolbarControlHeight,
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.spacing3,
        ),
      ),
      onChanged: widget.onChanged,
    );
  }
}

/// 排序下拉（现有 3 条排序规则，GitHub 浅色按钮样式）
class _SortButton extends StatelessWidget {
  final ValueChanged<VideoSortOption> onSelected;

  const _SortButton({required this.onSelected});

  @override
  Widget build(BuildContext context) {
    return Selector<VideoListProvider, VideoSortOption>(
      selector: (_, provider) => provider.sortOption,
      builder: (context, current, _) {
        return PopupMenuButton<VideoSortOption>(
          tooltip: '排序',
          padding: EdgeInsets.zero,
          onSelected: onSelected,
          itemBuilder: (_) => VideoSortOption.values
              .map(
                (option) => PopupMenuItem<VideoSortOption>(
                  value: option,
                  child: Row(
                    children: [
                      Icon(
                        option == current
                            ? Icons.check_rounded
                            : Icons.sort_rounded,
                        size: AppSizes.iconXs,
                        color: option == current
                            ? AppColors.brand
                            : AppColors.textMuted,
                      ),
                      const SizedBox(width: AppSpacing.spacing3),
                      Text(option.label),
                    ],
                  ),
                ),
              )
              .toList(),
          child: Container(
            height: AppSizes.toolbarControlHeight,
            padding:
                const EdgeInsets.symmetric(horizontal: AppSpacing.spacing3),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(AppRadius.button),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.swap_vert_rounded,
                  size: AppSizes.iconXs,
                  color: AppColors.textMuted,
                ),
                const SizedBox(width: AppSpacing.spacing1),
                Text(
                  current.label,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: AppColors.textPrimary,
                      ),
                ),
                const Icon(
                  Icons.arrow_drop_down_rounded,
                  size: AppSizes.iconSm,
                  color: AppColors.textMuted,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 视图切换（卡片 / 紧凑，对齐 fnEncryptedPlayer 用词）
class _ViewModeToggle extends StatelessWidget {
  final VoidCallback onTap;

  const _ViewModeToggle({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Selector<VideoListProvider, VideoViewMode>(
      selector: (_, provider) => provider.viewMode,
      builder: (context, mode, _) {
        return Container(
          height: AppSizes.toolbarControlHeight,
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(AppRadius.button),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _segment(context, '卡片', mode == VideoViewMode.grid),
              _segment(context, '紧凑', mode == VideoViewMode.list),
            ],
          ),
        );
      },
    );
  }

  Widget _segment(BuildContext context, String label, bool selected) {
    return AppPressable(
      onTap: selected ? null : onTap,
      selected: selected,
      semanticLabel: label,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.spacing3),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: selected ? AppColors.infoSubtle : Colors.transparent,
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
        child: Text(
          label,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: selected ? AppColors.brand : AppColors.textMuted,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              ),
        ),
      ),
    );
  }
}
