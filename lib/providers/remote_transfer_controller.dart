// lib/providers/remote_transfer_controller.dart — 云空间传输进度与取消控制（复用加解密进度节流，供进度弹窗监听）

import '../services/s3/s3_cancel_token.dart';
import 'crypto_progress_controller.dart';

/// 云空间上传/下载进度控制器
///
/// 复用 [CryptoProgressController] 的标签/批量计数/百分比节流；
/// 额外支持取消令牌与取消可用状态（加密阶段不可中断）。
class RemoteTransferController extends CryptoProgressController {
  RemoteTransferController({super.label = ''}) : super(progress: 0.0);

  final S3CancelToken _cancelToken = S3CancelToken();
  bool _disposed = false;
  bool _cancelable = true;

  /// 本次操作共用的取消令牌
  S3CancelToken get cancelToken => _cancelToken;

  bool get isCancelled => _cancelToken.isCancelled;

  /// 当前阶段是否允许取消（如加密步骤不可中断）
  bool get cancelable => _cancelable;

  /// 切换阶段是否允许取消
  void setCancelable(bool value) {
    if (_cancelable == value) {
      return;
    }
    _cancelable = value;
    _safeNotify();
  }

  void cancel() {
    if (!_cancelable || _cancelToken.isCancelled) {
      return;
    }
    _cancelToken.cancel();
    _safeNotify();
  }

  /// 切换阶段文案（如加密 → 上传）并重置进度
  void setStage(String label, {double? progress = 0.0}) {
    setLabel(label, indeterminate: progress == null);
    if (progress != null) {
      updateProgress(progress);
    }
  }

  /// 更新 0.0~1.0 进度（仅整数百分比变化时通知）
  @override
  void updateProgress(double value) {
    super.updateProgress(value.clamp(0.0, 1.0));
  }

  void _safeNotify() {
    if (!_disposed) {
      notifyListeners();
    }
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
    _cancelToken.cancel();
    super.dispose();
  }
}
