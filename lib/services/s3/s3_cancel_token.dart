// lib/services/s3/s3_cancel_token.dart — S3 操作取消令牌（监听器取消时中止在途 HTTP 请求）

/// S3 取消令牌
///
/// 取消后新请求直接抛 [S3CancelledException]；已注册的监听器（通常是
/// `HttpClientRequest.abort`）在取消瞬间全部触发。
class S3CancelToken {
  bool _cancelled = false;
  final Set<void Function()> _listeners = <void Function()>{};

  bool get isCancelled => _cancelled;

  void cancel() {
    if (_cancelled) {
      return;
    }
    _cancelled = true;
    final listeners = List<void Function()>.of(_listeners);
    _listeners.clear();
    for (final listener in listeners) {
      try {
        listener();
      } catch (_) {
        // 单个取消回调异常不影响其余回调
      }
    }
  }

  void addListener(void Function() listener) {
    if (_cancelled) {
      try {
        listener();
      } catch (_) {
        // 忽略
      }
      return;
    }
    _listeners.add(listener);
  }

  void removeListener(void Function() listener) {
    _listeners.remove(listener);
  }

  void throwIfCancelled() {
    if (_cancelled) {
      throw const S3CancelledException();
    }
  }
}

/// S3 操作被取消
class S3CancelledException implements Exception {
  const S3CancelledException();

  @override
  String toString() => '操作已取消';
}
