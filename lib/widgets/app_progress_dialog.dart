// lib/widgets/app_progress_dialog.dart — 共享进度弹窗路由宿主（屏蔽返回/遮罩、只关闭自有路由、路由完全移除后释放 controller）

import 'dart:async';

import 'package:flutter/material.dart';

import 'progress_dialog_body.dart';

export 'progress_dialog_body.dart';

/// 进度弹窗句柄：只拥有自己那一条弹窗路由。
///
/// [close] 只会移除本句柄持有的弹窗路由：弹窗位于栈顶时走正常退场动画；
/// 被其他路由覆盖时只从 Navigator 中移除自己，绝不盲目 pop 栈顶。
class ProgressDialogHandle {
  ProgressDialogHandle._(this._route);

  final _OwnedDialogRoute _route;
  bool _closeRequested = false;

  /// 弹窗路由是否已完全移除（退场动画结束、组件树卸载、释放回调已执行）。
  bool get isClosed => _route.isDisposed;

  /// 关闭弹窗并等待自有路由完全移除；可安全重复调用。
  ///
  /// 返回的 Future 在路由完全卸载（绑定 controller 已释放）后完成。
  /// 调用方页面 context 已卸载时依然有效，因为这里不依赖该 context。
  Future<void> close() {
    if (_closeRequested) {
      return _route.removed;
    }
    _closeRequested = true;
    final navigator = _route.navigator;
    // 路由已不在栈上（如整棵 Navigator 被销毁）时无需操作，直接等待卸载完成。
    if (navigator != null && _route.isActive && !_route.isLeaving) {
      if (_route.isCurrent) {
        // 已确认栈顶就是自有路由：正常 pop 保留退场动画，不会误关其他路由。
        navigator.pop();
      } else {
        // 有覆盖路由时只移除自有路由，覆盖路由保持不动。
        navigator.removeRoute(_route);
      }
    }
    return _route.removed;
  }
}

/// 进度弹窗外壳：统一的阻塞弹窗路由宿主。
///
/// 加解密进度弹窗、视频工具进度弹窗与无操作按钮的阻塞加载弹窗共用同一个
/// 展示体 [ProgressDialogBody] 与同一个路由宿主：
/// - 遮罩不可点击、返回键由 [PopScope] 屏蔽；
/// - 返回 [ProgressDialogHandle]，关闭时只操作本次弹窗自有路由；
/// - 路由完全移除（退场动画结束且组件树卸载）后才执行 [onRouteDisposed]，
///   用于释放随弹窗生命周期存活的 controller；
/// - 弹窗打开后调用方页面 context 卸载不影响关闭。
class AppProgressDialog {
  AppProgressDialog._();

  /// 显示一个阻塞弹窗并返回自有路由句柄。
  ///
  /// [builder] 的 context 位于弹窗路由内（已恢复调用方的
  /// Theme/Directionality/MediaQuery）。[onRouteDisposed] 在路由完全移除后调用，
  /// 适合释放 controller。
  static ProgressDialogHandle show(
    BuildContext context, {
    required WidgetBuilder builder,
    VoidCallback? onRouteDisposed,
  }) {
    final navigator = Navigator.of(context, rootNavigator: true);
    final capturedThemes = InheritedTheme.capture(
      from: context,
      to: navigator.context,
    );
    final textDirection = Directionality.of(context);
    final themeData = Theme.of(context);
    final mediaQuery = MediaQuery.of(context);
    final barrierColor = DialogTheme.of(context).barrierColor ??
        Theme.of(context).dialogTheme.barrierColor ??
        Colors.black54;
    final barrierLabel =
        MaterialLocalizations.of(context).modalBarrierDismissLabel;

    final route = _OwnedDialogRoute(
      context: context,
      builder: (routeContext) => PopScope(
        canPop: false,
        child: Directionality(
          textDirection: textDirection,
          child: Theme(
            data: themeData,
            child: MediaQuery(
              data: mediaQuery,
              child: Builder(builder: builder),
            ),
          ),
        ),
      ),
      themes: capturedThemes,
      barrierColor: barrierColor,
      barrierLabel: barrierLabel,
      onRouteDisposed: onRouteDisposed,
    );
    navigator.push<Object?>(route);
    return ProgressDialogHandle._(route);
  }

  /// 显示绑定 [controller] 的进度弹窗；路由完全移除后释放 controller。
  static ProgressDialogHandle showWithController<T extends ChangeNotifier>(
    BuildContext context, {
    required T controller,
    required Widget Function(T controller) builder,
  }) {
    return show(
      context,
      builder: (_) => builder(controller),
      onRouteDisposed: controller.dispose,
    );
  }

  /// 显示绑定 [controller] 的进度弹窗并执行 [action]，结束后只关闭自有路由。
  ///
  /// 路由完全移除（controller 已释放）后才返回；[action] 抛出的异常会原样
  /// 向上抛出，由调用方决定提示方式。
  static Future<R> runWithController<T extends ChangeNotifier, R>(
    BuildContext context, {
    required T controller,
    required Widget Function(T controller) builder,
    required Future<R> Function(T controller) action,
  }) async {
    final handle = showWithController<T>(
      context,
      controller: controller,
      builder: builder,
    );
    try {
      return await action(controller);
    } finally {
      await handle.close();
    }
  }

  /// 无操作按钮的阻塞加载弹窗（如清理缓存），屏蔽返回键与遮罩，只能由句柄关闭。
  ///
  /// 进度条为不定态；返回句柄后调用 [ProgressDialogHandle.close] 只关自有路由。
  static ProgressDialogHandle showLoading(
    BuildContext context, {
    String label = '正在处理…',
    String? fileName,
  }) {
    return show(
      context,
      builder: (_) => ProgressDialogBody(
        title: label,
        fileName: fileName ?? '',
        progress: null,
      ),
    );
  }

  /// 显示阻塞加载弹窗并执行 [action]，结束后只关闭自有路由并返回结果。
  static Future<R> runLoading<R>(
    BuildContext context, {
    String label = '正在处理…',
    required Future<R> Function() action,
  }) async {
    final handle = showLoading(context, label: label);
    try {
      return await action();
    } finally {
      await handle.close();
    }
  }
}

/// 自有弹窗路由：记录退场状态，并在完全卸载后执行释放回调、完成 [removed]。
class _OwnedDialogRoute extends DialogRoute<Object?> {
  _OwnedDialogRoute({
    required super.context,
    required super.builder,
    required CapturedThemes themes,
    required Color barrierColor,
    required String barrierLabel,
    VoidCallback? onRouteDisposed,
  })  : _onRouteDisposed = onRouteDisposed,
        super(
          themes: themes,
          barrierColor: barrierColor,
          barrierDismissible: false,
          barrierLabel: barrierLabel,
          useSafeArea: true,
          traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
        );

  final VoidCallback? _onRouteDisposed;
  final Completer<void> _removed = Completer<void>();
  bool _leaving = false;
  bool _disposed = false;

  /// 路由完全移除后完成。
  Future<void> get removed => _removed.future;

  /// 路由是否已进入退场/移除流程（避免重复 pop）。
  bool get isLeaving => _leaving;

  /// 路由是否已完全移除。
  bool get isDisposed => _disposed;

  @override
  void didComplete(Object? result) {
    _leaving = true;
    super.didComplete(result);
  }

  @override
  void dispose() {
    _disposed = true;
    try {
      super.dispose();
    } finally {
      try {
        _onRouteDisposed?.call();
      } finally {
        if (!_removed.isCompleted) {
          _removed.complete();
        }
      }
    }
  }
}
