// lib/services/remote_endpoint_poller.dart — 云空间端点周期复检与切换调度（操作进行中延迟，页面销毁停止）

import 'dart:async';

import '../config/cloud.dart';
import '../models/s3_connection.dart';
import 'remote_endpoint_manager.dart';

typedef RemoteEndpointApply = Future<void> Function(
  S3Connection connection,
  bool changed,
);

/// 负责端点探测时机、状态通知和切换回调；Provider 只处理客户端替换与目录刷新。
class RemoteEndpointPoller {
  RemoteEndpointPoller({
    required RemoteEndpointManager manager,
    required bool Function() canApply,
    required RemoteEndpointApply onResolved,
    required void Function() onStateChanged,
    void Function(String message)? onError,
    Duration interval = CloudConfig.endpointProbeInterval,
  })  : _manager = manager,
        _canApply = canApply,
        _onResolved = onResolved,
        _onStateChanged = onStateChanged,
        _onError = onError,
        _interval = interval;

  final RemoteEndpointManager _manager;
  final bool Function() _canApply;
  final RemoteEndpointApply _onResolved;
  final void Function() _onStateChanged;
  final void Function(String message)? _onError;
  final Duration _interval;

  bool _checking = false;
  String? _error;
  bool _pending = false;
  bool _disposed = false;
  bool _pollingRequested = false;
  Timer? _timer;

  bool get checking => _checking;
  String? get error => _error;
  S3EndpointKind? get activeKind => _manager.activeKind;

  /// 首次加载/保存配置时使用：必须返回一个可用连接或抛错。
  Future<S3Connection> resolveInitial() async {
    _setChecking(true);
    try {
      final resolved = await _manager.resolve(force: true);
      _error = null;
      _ensureTimer();
      return resolved;
    } catch (e) {
      _error = e.toString();
      rethrow;
    } finally {
      _setChecking(false);
    }
  }

  /// 重新探测并应用切换；操作进行中时记下待处理，空闲后由 [onOperationIdle] 触发。
  Future<void> recheck({bool force = true}) async {
    if (_disposed) {
      return;
    }
    if (_checking) {
      _pending = true;
      return;
    }
    if (!_canApply()) {
      _pending = true;
      return;
    }
    _setChecking(true);
    try {
      final previous = _manager.activeConnection?.endpoint;
      final resolved = await _manager.resolve(force: force);
      if (_disposed) {
        return;
      }
      if (!_canApply()) {
        _pending = true;
        return;
      }
      final changed = previous != resolved.endpoint;
      await _onResolved(resolved, changed);
      _error = null;
      _ensureTimer();
    } catch (e) {
      if (!_disposed) {
        _error = e.toString();
        _manager.invalidate();
        _onError?.call(_error!);
      }
    } finally {
      _setChecking(false);
      if (!_disposed && _pending) {
        _pending = false;
        unawaited(recheck(force: true));
      }
    }
  }

  /// 操作租约结束时调用：若探测曾因忙碌被推迟，现在补做。
  void onOperationIdle() {
    if (_disposed || !_pending || _checking || !_canApply()) {
      return;
    }
    _pending = false;
    unawaited(recheck(force: true));
  }

  void invalidate() {
    _manager.invalidate();
  }

  void startPolling() {
    _pollingRequested = true;
    _ensureTimer();
  }

  void stopPolling() {
    _pollingRequested = false;
    _timer?.cancel();
    _timer = null;
  }

  void _ensureTimer() {
    if (_disposed ||
        !_pollingRequested ||
        _timer != null ||
        _manager.activeConnection == null) {
      return;
    }
    _timer = Timer.periodic(_interval, (_) {
      unawaited(recheck(force: true));
    });
  }

  void _setChecking(bool value) {
    if (_checking == value) {
      return;
    }
    _checking = value;
    if (!_disposed) {
      _onStateChanged();
    }
  }

  void dispose() {
    _disposed = true;
    stopPolling();
  }
}
