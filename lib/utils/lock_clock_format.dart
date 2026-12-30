// lib/utils/lock_clock_format.dart — 首页锁屏的本地时间、中文日期与下一整分钟计算纯函数

const List<String> _weekdayLabels = <String>[
  '周一',
  '周二',
  '周三',
  '周四',
  '周五',
  '周六',
  '周日',
];

/// 格式化为 24 小时制 `HH:mm`。
String formatLockTime(DateTime time) {
  final hour = time.hour.toString().padLeft(2, '0');
  final minute = time.minute.toString().padLeft(2, '0');
  return '$hour:$minute';
}

/// 格式化为 `M月d日 周X`，不依赖 intl。
String formatLockDate(DateTime time) {
  final weekday = _weekdayLabels[time.weekday - 1];
  return '${time.month}月${time.day}日 $weekday';
}

/// 返回下一个本地整分钟，用于让时钟在分钟边界更新。
///
/// 通过本地日历字段构造，跨小时、跨日、跨月、跨年由 DateTime 自动归一化。
DateTime nextLockMinute(DateTime time) {
  return DateTime(time.year, time.month, time.day, time.hour, time.minute + 1);
}

/// 供无障碍语义使用的完整时间描述。
String formatLockClockSemantics(DateTime time) {
  return '当前时间 ${formatLockTime(time)}，${formatLockDate(time)}';
}
