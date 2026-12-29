// lib/providers/remote_transfer_controller.dart — 云空间传输进度与取消控制（ChangeNotifier，供进度弹窗监听）

import 'package:flutter/foundation.dart';

import '../services/s3/s3_cancel_token.dart';
import '../utils/percent.dart';

/// 云空间上传/下载进度控制器
class RemoteTransferController extends ChangeNotifier {
  RemoteTransferController({String label = ''}) : _label = label;

  String _label;
  String _fileName = '';
  int _current = 0;
  int _total = 0;
  double? _progress = 0.0;
  final S3CancelToken _cancelToken = S3CancelToken();
  bool _disposed = false;

  String get label => _label;
  String get fileName => _fileName;
  int get current => _current;
  int get total => _total;
  double? get progress => _progress;
  bool get isCancelled => _cancelToken.isCancelled;

  /// 本次操作共用的取消令牌
  S3CancelToken get cancelToken => _cancelToken;

  void cancel() {
    if (_cancelToken.isCancelled) {
      return;
    }
    _cancelToken.cancel();
    _safeNotify();
  }

  /// 切换到下一个文件（批量场景）
  void nextFile({
    required String fileName,
    required int current,
    required int total,
  }) {
    _fileName = fileName;
    _current = current;
    _total = total;
    _progress = 0.0;
    _safeNotify();
  }

  /// 切换阶段文案（如加密 → 上传）并重置进度
  void setStage(String label, {double? progress = 0.0}) {
    _label = label;
    _progress = progress;
    _safeNotify();
  }

  /// 更新 0.0~1.0 进度（仅整数百分比变化时通知）
  void updateProgress(double value) {
    final clamped = value.clamp(0.0, 1.0);
    final changed = PercentFormat.changedAtIntegerPercent(_progress, clamped);
    _progress = clamped;
    if (changed) {
      _safeNotify();
    }
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelToken.cancel();
    super.dispose();
  }
}
