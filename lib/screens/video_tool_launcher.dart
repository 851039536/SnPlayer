// lib/screens/video_tool_launcher.dart — 视频工具入口（格式校验/预览解锁/跳转页面/结果提示）

import 'package:flutter/material.dart';

import '../models/video_item.dart';
import '../providers/video_list_provider.dart';
import '../services/video_tool_pipeline.dart';
import '../services/video_tool_validation.dart';
import '../utils/video_tool_errors.dart';
import '../widgets/app_snack_bar.dart';
import 'video_compress_screen.dart';
import 'video_crop_screen.dart';
import 'video_merge_screen.dart';
import 'video_tool_ui.dart';

/// 视频工具入口
class VideoToolLauncher {
  VideoToolLauncher._();

  /// 打开裁剪页
  static Future<void> openCrop(
    BuildContext context,
    VideoItem video,
    VideoListProvider provider,
  ) async {
    if (!_checkSupported(context, video)) {
      return;
    }
    if (!await VideoToolUi.ensurePreviewUnlocked(context, video, provider) ||
        !context.mounted) {
      return;
    }
    final outcome = await Navigator.of(context).push<VideoToolOutcome>(
      MaterialPageRoute(builder: (_) => VideoCropScreen(video: video)),
    );
    if (context.mounted && outcome != null) {
      AppSnackBar.show(context, '裁剪完成，已保存为新视频');
    }
  }

  /// 打开压缩页
  static Future<void> openCompress(
    BuildContext context,
    VideoItem video,
    VideoListProvider provider,
  ) async {
    if (!_checkSupported(context, video)) {
      return;
    }
    final outcome = await Navigator.of(context).push<VideoToolOutcome>(
      MaterialPageRoute(builder: (_) => VideoCompressScreen(video: video)),
    );
    if (context.mounted && outcome != null) {
      AppSnackBar.show(context, '压缩完成，已保存为新视频');
    }
  }

  /// 打开合并页（带入当前视频为首片段）
  static Future<void> openMerge(
    BuildContext context,
    VideoItem video,
    VideoListProvider provider,
  ) async {
    if (!_checkSupported(context, video)) {
      return;
    }
    final outcome = await Navigator.of(context).push<VideoToolOutcome>(
      MaterialPageRoute(
        builder: (_) => VideoMergeScreen(initialVideos: [video]),
      ),
    );
    if (context.mounted && outcome != null) {
      AppSnackBar.show(context, '合并完成，已保存为新视频');
    }
  }

  static bool _checkSupported(BuildContext context, VideoItem video) {
    try {
      VideoToolValidation.ensureSupported(video);
      return true;
    } on VideoToolException catch (e) {
      VideoToolUi.showError(context, e);
      return false;
    }
  }
}
