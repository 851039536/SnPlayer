// lib/providers/video_tool_task_controller.dart — 视频工具后台任务状态（非模态进度/取消；单任务串行）

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../services/file_intent_gateway.dart';
import '../services/video_tool_pipeline.dart';
import '../utils/video_tool_errors.dart';
import 'video_tool_progress_controller.dart';

/// 视频工具任务进度门面（非模态）
///
/// 任务在后台运行，不弹模态窗、不阻塞页面；当前任务的阶段/进度/取消状态
/// 集中在此，由任意页面的进度横幅监听展示。同一时间只允许一个任务。
class VideoToolTaskController extends ChangeNotifier {
  VideoToolTaskController({
    this.keepAliveStopDelay = const Duration(seconds: 3),
  });

  /// 任务结束后延迟关闭保活前台服务的时长
  ///
  /// 批量压缩按文件逐个调用 [run]，文件之间间隔极短；若每个文件结束就立刻
  /// 停止前台服务，应用退到后台后下一次「后台启动前台服务」会被 Android 12+
  /// 拒绝（ForegroundServiceStartNotAllowedException），导致后续文件失去保活。
  /// 延迟关闭可让整个批量任务共用同一次前台服务会话。
  final Duration keepAliveStopDelay;

  VideoToolProgressController? _current;
  Timer? _keepAliveStopTimer;
  bool _keepAliveActive = false;
  bool _disposed = false;
  String? _lastNotificationText;
  int? _lastNotificationPercent;
  String? _pendingNotificationText;
  int? _pendingNotificationPercent;
  Timer? _notifyThrottleTimer;
  DateTime _lastNotificationPushAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// 当前任务进度（null 表示空闲）
  VideoToolProgressController? get current => _current;

  /// 是否有任务进行中
  bool get active => _current != null;

  /// 以非模态方式执行任务：进度经 [current] 通知，结束（成功/失败/取消）后自动清空
  Future<VideoToolOutcome> run(
    String label,
    String fileName,
    Future<VideoToolOutcome> Function(VideoToolProgressController controller)
        action,
  ) async {
    if (_current != null) {
      throw const VideoToolException(VideoToolErrorMapper.busy);
    }
    final controller = VideoToolProgressController(
      label: label,
      fileName: fileName,
    );
    _current = controller;
    controller.addListener(_forwardProgress);
    notifyListeners();
    // 息屏/切后台保活：原生前台服务持有 CPU 唤醒锁，覆盖解密、转换与重加密全过程
    _acquireKeepAlive();
    _lastNotificationText = null;
    _lastNotificationPercent = null;
    _pendingNotificationText = null;
    _pendingNotificationPercent = null;
    _notifyThrottleTimer?.cancel();
    _notifyThrottleTimer = null;
    _lastNotificationPushAt = DateTime.fromMillisecondsSinceEpoch(0);
    _pushNotification();
    try {
      return await action(controller);
    } finally {
      _flushPendingNotification();
      controller.removeListener(_forwardProgress);
      _current = null;
      notifyListeners();
      controller.dispose();
      _scheduleKeepAliveRelease();
    }
  }

  void _acquireKeepAlive() {
    _keepAliveStopTimer?.cancel();
    _keepAliveStopTimer = null;
    if (_keepAliveActive) {
      return;
    }
    _keepAliveActive = true;
    unawaited(FileIntentGateway.setVideoToolTaskActive(true));
  }

  void _scheduleKeepAliveRelease() {
    _keepAliveStopTimer?.cancel();
    if (keepAliveStopDelay <= Duration.zero) {
      _releaseKeepAlive();
      return;
    }
    _keepAliveStopTimer = Timer(keepAliveStopDelay, _releaseKeepAlive);
  }

  void _releaseKeepAlive() {
    _keepAliveStopTimer?.cancel();
    _keepAliveStopTimer = null;
    if (!_keepAliveActive) {
      return;
    }
    _keepAliveActive = false;
    unawaited(FileIntentGateway.setVideoToolTaskActive(false));
  }

  @override
  void notifyListeners() {
    if (!_disposed) {
      super.notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _notifyThrottleTimer?.cancel();
    _notifyThrottleTimer = null;
    final current = _current;
    if (current != null) {
      current.removeListener(_forwardProgress);
      _current = null;
    }
    _releaseKeepAlive();
    super.dispose();
  }

  /// 请求取消当前任务（幂等；具体取消由任务绑定的取消回调执行）
  void requestCancel() {
    _current?.requestCancel();
  }

  void _forwardProgress() {
    notifyListeners();
    _pushNotification();
  }

  static const Duration _notificationMinInterval = Duration(milliseconds: 300);

  /// 把当前阶段/文件名/百分比同步到原生常驻通知（阶段或整数百分比变化才下发，
  /// 且相邻两次下发至少间隔 [_notificationMinInterval]，尾值在定时器到点后补发）
  void _pushNotification() {
    final progress = _current;
    if (!_keepAliveActive || progress == null) {
      return;
    }
    final text = progress.fileName.isEmpty
        ? progress.stageLabel
        : '${progress.stageLabel} · ${progress.fileName}';
    final value = progress.progress;
    final percent =
        value == null ? null : (value * 100).round().clamp(0, 100);
    if (text == _lastNotificationText &&
        percent == _lastNotificationPercent) {
      return;
    }
    final now = DateTime.now();
    if (now.difference(_lastNotificationPushAt) >= _notificationMinInterval) {
      _sendNotification(text, percent);
      return;
    }
    _pendingNotificationText = text;
    _pendingNotificationPercent = percent;
    _notifyThrottleTimer ??=
        Timer(_notificationMinInterval, _flushPendingNotification);
  }

  void _flushPendingNotification() {
    _notifyThrottleTimer?.cancel();
    _notifyThrottleTimer = null;
    final text = _pendingNotificationText;
    if (_disposed || text == null) {
      return;
    }
    final percent = _pendingNotificationPercent;
    _pendingNotificationText = null;
    _pendingNotificationPercent = null;
    if (text == _lastNotificationText &&
        percent == _lastNotificationPercent) {
      return;
    }
    _sendNotification(text, percent);
  }

  void _sendNotification(String text, int? percent) {
    _lastNotificationText = text;
    _lastNotificationPercent = percent;
    _lastNotificationPushAt = DateTime.now();
    unawaited(FileIntentGateway.updateVideoToolTaskNotification(
      text: text,
      progressPercent: percent,
    ));
  }
}
