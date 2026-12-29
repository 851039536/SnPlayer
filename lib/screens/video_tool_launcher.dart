// lib/screens/video_tool_launcher.dart — 视频工具入口（格式校验/解锁并打开统一工具页）

import 'package:flutter/material.dart';

import '../models/video_item.dart';
import '../providers/video_list_provider.dart';
import '../services/video_tool_validation.dart';
import '../utils/video_tool_errors.dart';
import 'video_tool_ui.dart';
import 'video_tools_screen.dart';

/// 视频工具入口
class VideoToolLauncher {
  VideoToolLauncher._();

  /// 打开统一视频工具页（携带当前视频进入分割合并）
  static Future<void> open(
    BuildContext context,
    VideoItem video,
    VideoListProvider provider,
  ) async {
    try {
      VideoToolValidation.ensureSupported(video);
    } on VideoToolException catch (e) {
      await VideoToolUi.showError(context, e);
      return;
    }
    if (!context.mounted) {
      return;
    }
    final unlocked =
        await VideoToolUi.ensurePreviewUnlocked(context, video, provider);
    if (!unlocked || !context.mounted) {
      return;
    }
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => VideoToolsScreen(initialVideo: video),
      ),
    );
  }
}
