// lib/widgets/remote/remote_upload_sheet.dart — 云空间上传来源选择底部弹窗（主题化外壳/图标底板/分隔线与取消按钮）

import 'package:flutter/material.dart';

import '../../theme/app_font_size.dart';
import '../../theme/app_sizes.dart';
import '../../theme/app_spacing.dart';
import '../app_bottom_sheet.dart';
import '../app_icon_tile.dart';

/// 上传来源选择
enum RemoteUploadChoice {
  /// 从首页本地加密视频库选择原样上传
  localEncrypted,

  /// 选择设备明文视频，加密后上传（不进入本地库）
  encryptPlaintext,
}

/// 云空间上传方式底部弹窗
class RemoteUploadSheet extends StatelessWidget {
  const RemoteUploadSheet({super.key});

  static Future<RemoteUploadChoice?> show(BuildContext context) {
    return AppBottomSheet.show<RemoteUploadChoice>(
      context,
      builder: (_) => const RemoteUploadSheet(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return AppBottomSheet(
      title: '上传到云空间',
      leading: AppIconTile(
        icon: Icons.cloud_upload_rounded,
        color: colorScheme.primary,
        size: AppSizes.iconButtonSm,
        iconSize: AppSizes.iconSm,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: AppSpacing.spacing2),
          _buildOption(
            context,
            icon: Icons.lock_rounded,
            title: '从本地加密库选择',
            subtitle: '原样上传已加密视频，不重新加密，保留原始名称',
            choice: RemoteUploadChoice.localEncrypted,
          ),
          const Divider(height: 1),
          _buildOption(
            context,
            icon: Icons.video_library_rounded,
            title: '选择设备视频并加密上传',
            subtitle: '先在本机加密再上传，不加入本地视频库',
            choice: RemoteUploadChoice.encryptPlaintext,
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.sheetHorizontal,
              AppSpacing.spacing3,
              AppSpacing.sheetHorizontal,
              AppSpacing.spacing2,
            ),
            child: SizedBox(
              width: double.infinity,
              child: OutlinedButton(
                onPressed: () => Navigator.pop(context),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(AppSizes.playerTouchHeight),
                  padding: const EdgeInsets.symmetric(
                    vertical: AppSpacing.spacing2,
                  ),
                ),
                child: const Text('取消'),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOption(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
    required RemoteUploadChoice choice,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return InkWell(
      onTap: () => Navigator.pop(context, choice),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sheetHorizontal,
          vertical: AppSpacing.spacing3,
        ),
        child: Row(
          children: [
            AppIconTile(
              icon: icon,
              color: colorScheme.primary,
              size: AppSizes.iconButtonMd,
              iconSize: AppSizes.iconMd,
            ),
            const SizedBox(width: AppSpacing.spacing3),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.spacing1),
                  Text(
                    subtitle,
                    style: textTheme.bodySmall?.copyWith(
                      fontSize: AppFontSize.xs,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.spacing2),
            Icon(
              Icons.chevron_right_rounded,
              color: colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}
