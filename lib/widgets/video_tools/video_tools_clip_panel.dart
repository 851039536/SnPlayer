// lib/widgets/video_tools/video_tools_clip_panel.dart — 片段草稿面板（列表/汇总/保存位置/提交按钮）

import 'package:flutter/material.dart';

import '../../models/video_tool_draft_clip.dart';
import '../../theme/app_font_size.dart';
import '../../theme/app_sizes.dart';
import '../../theme/app_spacing.dart';
import '../../utils/video_tool_naming.dart';
import '../../utils/video_tool_time.dart';
import 'merge_clip_list.dart';

/// 片段草稿面板
class VideoToolsClipPanel extends StatelessWidget {
  final List<VideoToolDraftClip> clips;
  final bool processing;
  final String? mergeError;
  final void Function(int index) onToggle;
  final void Function(int index) onMoveUp;
  final void Function(int index) onMoveDown;
  final void Function(int index) onRemove;
  final VoidCallback onStartMerge;

  const VideoToolsClipPanel({
    super.key,
    required this.clips,
    required this.processing,
    this.mergeError,
    required this.onToggle,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.onRemove,
    required this.onStartMerge,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final selected = clips.where((clip) => clip.selected).toList();
    final selectedDuration = selected.fold<int>(
      0,
      (sum, clip) => sum + clip.lengthMs,
    );
    final showSource = clips.map((clip) => clip.video.id).toSet().length > 1;
    final folderLabel = selected.isEmpty
        ? '尚未选择片段'
        : (selected.first.video.folderName ?? '根目录');
    final previewName = selected.isEmpty || selected.first.video.nameLocked
        ? null
        : VideoToolNaming.previewOutputName(
            selectedCount: selected.length,
            firstDisplayName: selected.first.video.displayName,
            now: DateTime.now(),
          );
    final previewNameHint = selected.isNotEmpty && selected.first.video.nameLocked
        ? '输出名 完成后按密码验证的名称生成'
        : (previewName == null ? null : '输出名 $previewName');
    return Container(
      padding: const EdgeInsets.all(AppSpacing.spacing4),
      decoration: BoxDecoration(
        border: Border.all(color: colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(AppSpacing.spacing2),
        color: colorScheme.surface,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            clips.isEmpty ? '片段列表' : '片段列表  ${clips.length} 段',
            style: textTheme.titleSmall?.copyWith(fontSize: AppFontSize.compact),
          ),
          if (clips.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.spacing1),
            Text(
              '勾选要合并的片段，可调整顺序或删除。',
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
                fontSize: AppFontSize.xs,
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.spacing2),
          if (mergeError != null)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.spacing2),
              child: Text(
                mergeError!,
                style: textTheme.bodySmall?.copyWith(color: colorScheme.error),
              ),
            ),
          if (clips.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.spacing4),
              child: Text(
                '列表里还没有片段。在上面的时间轴选好范围，点“裁切到列表”。',
                textAlign: TextAlign.center,
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            )
          else
            MergeClipList(
              clips: clips,
              showSource: showSource,
              enabled: !processing,
              onToggle: onToggle,
              onMoveUp: onMoveUp,
              onMoveDown: onMoveDown,
              onRemove: onRemove,
            ),
          const SizedBox(height: AppSpacing.spacing3),
          Wrap(
            spacing: AppSpacing.spacing4,
            runSpacing: AppSpacing.spacing2,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.end,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '选中 ${selected.length} 段 · '
                    '${formatVideoToolTime(selectedDuration)}',
                    style: textTheme.bodyMedium?.copyWith(
                      fontSize: AppFontSize.compact,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.spacing1),
                  Text(
                    '按列表顺序生成一个视频；需要精确裁剪或规格不同时重新编码。',
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                      fontSize: AppFontSize.xs,
                    ),
                  ),
                  if (previewNameHint != null)
                    Text(
                      previewNameHint,
                      style: textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                        fontSize: AppFontSize.xs,
                      ),
                    ),
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '保存到',
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                      fontSize: AppFontSize.xs,
                    ),
                  ),
                  Text(
                    folderLabel,
                    style: textTheme.bodyMedium?.copyWith(
                      fontSize: AppFontSize.compact,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.spacing3),
          FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(AppSizes.playerTouchHeight),
            ),
            onPressed: processing || selected.isEmpty ? null : onStartMerge,
            child: Text(
              processing
                  ? '正在提交…'
                  : selected.length == 1
                      ? '生成选中片段'
                      : '合并选中片段',
            ),
          ),
          const SizedBox(height: AppSpacing.spacing2),
          Text(
            '只生成一个新文件；失败、取消时不会留下成品或覆盖原视频。',
            textAlign: TextAlign.center,
            style: textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
              fontSize: AppFontSize.xs,
            ),
          ),
        ],
      ),
    );
  }
}
