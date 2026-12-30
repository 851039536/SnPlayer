// lib/screens/player_session_types.dart — 播放会话公共结果/取消异常与默认播放控制器工厂

import 'dart:io';

import 'package:video_player/video_player.dart';

import '../models/playback_source.dart';

/// 打开会话结果：可播放的控制器 + 恢复的续播位置（null 表示无需续播提示）
typedef PlayerOpenResult = ({
  VideoPlayerController controller,
  Duration? resumedFrom,
});

/// 会话已销毁，或本次打开已被更新的世代（dispose/reload/open）取代
class PlayerSessionCancelledException implements Exception {
  const PlayerSessionCancelledException();

  @override
  String toString() => '播放会话已取消';
}

/// 按播放源类型创建 video_player 控制器
VideoPlayerController createDefaultPlayerController(PlaybackSource source) {
  return source.kind == PlaybackSourceKind.proxy
      ? VideoPlayerController.networkUrl(Uri.parse(source.url!))
      : VideoPlayerController.file(File(source.filePath!));
}
