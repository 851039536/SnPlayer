// lib/providers/crypto_progress_controller.dart — 加解密进度状态（ChangeNotifier，供进度对话框监听，不含 UI）

import 'package:flutter/foundation.dart';

/// 加解密进度控制器
///
/// 持有当前操作的标签/文件名/批量计数/进度值，供 CryptoProgressDialog 监听。
/// 进度更新按整数百分比节流：只有百分比整数位变化才 notifyListeners，
/// 避免 Isolate 高频进度回调导致对话框每帧重建。
class CryptoProgressController extends ChangeNotifier {
  String _label;
  String _fileName;
  int _current;
  int _total;
  double? _progress;

  CryptoProgressController({
    required String label,
    String fileName = '',
    int current = 0,
    int total = 0,
    double? progress,
  })  : _label = label,
        _fileName = fileName,
        _current = current,
        _total = total,
        _progress = progress;

  String get label => _label;
  String get fileName => _fileName;

  /// 批量场景的当前序号（1 起）；total <= 1 时对话框不显示计数
  int get current => _current;
  int get total => _total;

  /// 0.0 ~ 1.0，null 表示不定进度（转圈样式的线性条）
  double? get progress => _progress;

  /// 切换到下一个文件（批量场景），进度归零
  void nextFile({
    required String fileName,
    required int current,
    required int total,
  }) {
    _fileName = fileName;
    _current = current;
    _total = total;
    _progress = 0.0;
    notifyListeners();
  }

  /// 更新标签（如从"正在解密"切到"正在生成缩略图"），进度转为不定态
  void setLabel(String label, {bool indeterminate = false}) {
    _label = label;
    if (indeterminate) {
      _progress = null;
    }
    notifyListeners();
  }

  /// 更新进度值（整数百分比变化才通知）
  void updateProgress(double value) {
    final oldPercent = _progress == null ? -1 : (_progress! * 100).floor();
    final newPercent = (value * 100).floor();
    _progress = value;
    if (newPercent != oldPercent) {
      notifyListeners();
    }
  }
}
