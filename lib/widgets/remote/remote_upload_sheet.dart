// lib/widgets/remote/remote_upload_sheet.dart — 云空间上传来源选择底部弹窗（本地加密库 / 设备明文加密上传）

import 'package:flutter/material.dart';

import '../../theme/app_spacing.dart';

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
    return showModalBottomSheet<RemoteUploadChoice>(
      context: context,
      builder: (_) => const RemoteUploadSheet(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.spacing4,
              AppSpacing.spacing4,
              AppSpacing.spacing4,
              AppSpacing.spacing2,
            ),
            child: Text('上传到云空间', style: theme.textTheme.titleMedium),
          ),
          ListTile(
            leading: const Icon(Icons.lock_rounded),
            title: const Text('从本地加密库选择'),
            subtitle: const Text('原样上传已加密视频，不重新加密，保留原始名称'),
            onTap: () =>
                Navigator.of(context).pop(RemoteUploadChoice.localEncrypted),
          ),
          ListTile(
            leading: const Icon(Icons.video_library_rounded),
            title: const Text('选择设备视频并加密上传'),
            subtitle: const Text('先在本机加密再上传，不加入本地视频库'),
            onTap: () =>
                Navigator.of(context).pop(RemoteUploadChoice.encryptPlaintext),
          ),
          const SizedBox(height: AppSpacing.spacing2),
        ],
      ),
    );
  }
}
