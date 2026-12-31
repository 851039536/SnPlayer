// lib/utils/video_tool_time.dart — 视频工具时间显示（m:ss.S 或 h:mm:ss.S，十分之一秒四舍五入）

/// 格式化视频工具时长（中文时/分/秒，十分之一秒精度，整秒省略小数）
String formatVideoToolDuration(int milliseconds) {
  final clamped = milliseconds < 0 ? 0 : milliseconds;
  final totalTenths = (clamped + 50) ~/ 100;
  final tenths = totalTenths % 10;
  final totalSeconds = totalTenths ~/ 10;
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  final secondText = tenths == 0 ? '$seconds' : '$seconds.$tenths';
  if (hours > 0) {
    return '$hours 时 $minutes 分 $secondText 秒';
  }
  if (minutes > 0) {
    return '$minutes 分 $secondText 秒';
  }
  return '$secondText 秒';
}

/// 格式化为十分之一秒精度的时间文本（用于裁剪区间/片段列表显示）
String formatVideoToolTime(int milliseconds) {
  final totalTenths = ((milliseconds < 0 ? 0 : milliseconds) + 50) ~/ 100;
  final tenths = totalTenths % 10;
  final totalSeconds = totalTenths ~/ 10;
  final seconds = totalSeconds % 60;
  final totalMinutes = totalSeconds ~/ 60;
  final minutes = totalMinutes % 60;
  final hours = totalMinutes ~/ 60;
  final secondsText = seconds.toString().padLeft(2, '0');
  if (hours > 0) {
    return '$hours:${minutes.toString().padLeft(2, '0')}:$secondsText.$tenths';
  }
  return '$minutes:$secondsText.$tenths';
}
