// lib/widgets/remote/remote_upload_sheet.dart — 云空间上传来源选择（复用通用 ActionSheet 列表布局）

import 'package:flutter/material.dart';

import '../action_sheet.dart';

/// 上传来源选择
enum RemoteUploadChoice {
  /// 从首页本地加密视频库选择原样上传
  localEncrypted,

  /// 选择设备明文视频，加密后上传（不进入本地库）
  encryptPlaintext,
}

/// 云空间上传方式底部弹窗
class RemoteUploadSheet {
  RemoteUploadSheet._();

  static Future<RemoteUploadChoice?> show(BuildContext context) async {
    RemoteUploadChoice? choice;
    await ActionSheet.show(
      context,
      title: '上传到云空间',
      leadingIcon: Icons.cloud_upload_rounded,
      items: [
        ActionSheetItem(
          icon: Icons.lock_rounded,
          label: '从本地加密库选择',
          subtitle: '原样上传已加密视频，不重新加密，保留原始名称',
          trailingChevron: true,
          onTap: () => choice = RemoteUploadChoice.localEncrypted,
        ),
        ActionSheetItem(
          icon: Icons.video_library_rounded,
          label: '选择设备视频并加密上传',
          subtitle: '先在本机加密再上传，不加入本地视频库',
          trailingChevron: true,
          onTap: () => choice = RemoteUploadChoice.encryptPlaintext,
        ),
      ],
    );
    return choice;
  }
}
