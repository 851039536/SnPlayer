// lib/providers/video_tool_progress_controller.dart — 视频工具进度状态（阶段文案/百分比/取消请求）

import 'crypto_progress_controller.dart';

/// 视频工具进度控制器
///
/// 复用 [CryptoProgressController] 的整数百分比节流通知；
/// 额外支持阶段文案、不定进度与取消请求状态。
class VideoToolProgressController extends CryptoProgressController {
  bool _cancelling = false;
  void Function()? _onCancel;

  VideoToolProgressController({
    required super.label,
    super.fileName = '',
  }) : super(progress: 0.0);

  /// 是否已请求取消（按钮变为等待文案）
  bool get cancelling => _cancelling;

  /// 当前阶段文案
  String get stageLabel => label;

  /// 切换阶段文案（[indeterminate] 为 true 时进度条显示不定态）
  ///
  /// 同一阶段且状态未变时不重复通知，避免高频进度回调触发重建。
  void setStage(String stage, {bool indeterminate = false}) {
    if (stage == label && (!indeterminate || progress == null)) {
      return;
    }
    setLabel(stage, indeterminate: indeterminate);
  }

  /// 绑定当前任务的取消回调
  void bindCancel(void Function()? onCancel) {
    _onCancel = onCancel;
  }

  /// 请求取消当前任务
  void requestCancel() {
    if (_cancelling) {
      return;
    }
    _cancelling = true;
    _onCancel?.call();
    notifyListeners();
  }

  @override
  void dispose() {
    _onCancel = null;
    super.dispose();
  }
}
