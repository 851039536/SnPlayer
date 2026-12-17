/// 可取消操作令牌
///
/// 用于取消正在进行的加密/解密/缩略图加载等耗时操作
class CancellationToken {
  bool _isCancelled = false;

  /// 是否已取消
  bool get isCancelled => _isCancelled;

  /// 取消操作
  void cancel() {
    _isCancelled = true;
  }

  /// 重置令牌
  void reset() {
    _isCancelled = false;
  }
}
