// lib/utils/cancellable.dart — 可取消令牌（取消标志 + 代际，防止 reset 复活旧循环）

/// 可取消操作令牌
///
/// 用于取消正在进行的加密/解密/缩略图加载等耗时操作。
/// [reset] 开启新一轮并递增代际；循环在开始时捕获 [generation]，
/// 通过 [isStale] 判断自己是否属于已取消/已过期的旧一轮，避免 reset 复活旧循环。
class CancellationToken {
  bool _isCancelled = false;
  int _generation = 0;

  /// 是否已取消
  bool get isCancelled => _isCancelled;

  /// 当前代际（每次 [reset] 递增）
  int get generation => _generation;

  /// 取消操作
  void cancel() {
    _isCancelled = true;
  }

  /// 重置令牌并开启新一轮（递增代际，使旧循环自动失效）
  void reset() {
    _isCancelled = false;
    _generation++;
  }

  /// 相对于启动时捕获的 [tokenGeneration] 是否应停止（已取消或已进入新一轮）
  bool isStale(int tokenGeneration) =>
      _isCancelled || _generation != tokenGeneration;
}
