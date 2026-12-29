// test/progress_dialog_test.dart — 共享进度弹窗外壳测试（返回/遮罩拦截、只关自有路由、controller 释放时机、取消与阻塞加载）

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:sn_player/providers/crypto_progress_controller.dart';
import 'package:sn_player/providers/video_tool_progress_controller.dart';
import 'package:sn_player/widgets/app_progress_dialog.dart';
import 'package:sn_player/widgets/crypto_progress_dialog.dart';
import 'package:sn_player/widgets/video_tools/video_tool_progress_dialog.dart';

/// 挂载带列表页的最小 MaterialApp，返回页面内可用的 BuildContext。
Future<BuildContext> _pumpPage(WidgetTester tester) async {
  late BuildContext pageContext;
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) {
          pageContext = context;
          return const Scaffold(body: Center(child: Text('列表页')));
        },
      ),
    ),
  );
  return pageContext;
}

/// 挂载可在「列表页 / 替换页」间切换的 MaterialApp；切到替换页会卸载列表页 context。
Future<BuildContext> _pumpSwitchablePage(
  WidgetTester tester,
  ValueNotifier<bool> showPage,
) async {
  late BuildContext pageContext;
  await tester.pumpWidget(
    MaterialApp(
      home: ValueListenableBuilder<bool>(
        valueListenable: showPage,
        builder: (context, show, _) {
          if (!show) {
            return const Scaffold(body: Center(child: Text('替换页')));
          }
          return Builder(
            builder: (innerContext) {
              pageContext = innerContext;
              return const Scaffold(body: Center(child: Text('列表页')));
            },
          );
        },
      ),
    ),
  );
  return pageContext;
}

/// 向根 Navigator 压入一个覆盖当前弹窗的普通页面路由。
void _pushCoveringPage(NavigatorState navigator) {
  navigator.push<void>(
    MaterialPageRoute<void>(
      builder: (_) => const Scaffold(body: Center(child: Text('覆盖页'))),
    ),
  );
}

/// 模拟 Android 系统返回键（经 flutter/navigation 的 popRoute 消息）。
///
/// [settle] 为 false 时只推进固定帧，适用于弹窗内存在不定进度条等持续动画、
/// 无法 pumpAndSettle 的场景。
Future<void> _pressSystemBack(WidgetTester tester, {bool settle = true}) async {
  final ByteData message = const JSONMethodCodec().encodeMethodCall(
    const MethodCall('popRoute'),
  );
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/navigation',
    message,
    (_) {},
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// 推进固定帧数（不定进度条持续动画时替代 pumpAndSettle）。
Future<void> _pumpFrames(WidgetTester tester, {int frames = 6}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// 推动帧直到弹窗自有路由完全移除，并等待关闭 Future 完成。
Future<void> _finishClosing(
  WidgetTester tester,
  ProgressDialogHandle handle,
) async {
  final closeFuture = handle.close();
  for (var i = 0; i < 20 && !handle.isClosed; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(handle.isClosed, isTrue, reason: '弹窗路由应已完全移除');
  await closeFuture;
}

void _expectNotDisposed(ChangeNotifier notifier) {
  expect(() => ChangeNotifier.debugAssertNotDisposed(notifier), returnsNormally);
}

void _expectDisposed(ChangeNotifier notifier) {
  expect(
    () => ChangeNotifier.debugAssertNotDisposed(notifier),
    throwsA(isA<FlutterError>()),
  );
}

void main() {
  testWidgets('CryptoProgressDialog 屏蔽返回键/遮罩并展示批量进度', (tester) async {
    final pageContext = await _pumpPage(tester);
    final controller = CryptoProgressController(
      label: '正在加密',
      fileName: '旅行视频.mp4',
      current: 2,
      total: 3,
      progress: 0.42,
    );
    final handle = CryptoProgressDialog.show(pageContext, controller);
    await tester.pumpAndSettle();

    expect(find.text('正在加密（2/3）'), findsOneWidget);
    expect(find.text('旅行视频.mp4'), findsOneWidget);
    expect(find.text('42%'), findsOneWidget);
    expect(find.byType(AlertDialog), findsOneWidget);
    final indicator = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(indicator.value, 0.42);

    controller.updateProgress(0.9);
    await tester.pump();
    expect(find.text('90%'), findsOneWidget);

    // 返回键不关闭
    await _pressSystemBack(tester);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('正在加密（2/3）'), findsOneWidget);
    expect(handle.isClosed, isFalse);
    _expectNotDisposed(controller);

    // 点遮罩不关闭
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(handle.isClosed, isFalse);

    final closeFuture = handle.close();
    await tester.pumpAndSettle();
    await closeFuture;
    expect(find.byType(AlertDialog), findsNothing);
    expect(handle.isClosed, isTrue);
    _expectDisposed(controller);
  });

  testWidgets('VideoToolProgressDialog 取消按钮触发取消并在结束后关闭/释放', (tester) async {
    final pageContext = await _pumpPage(tester);
    var cancelCalls = 0;
    final released = Completer<void>();
    final outcome = Completer<int>();
    late VideoToolProgressController captured;

    final runFuture = VideoToolProgressDialog.run<int>(
      pageContext,
      label: '正在压缩视频',
      fileName: '旅行视频.mp4',
      action: (controller) async {
        captured = controller;
        controller.bindCancel(() {
          cancelCalls++;
          controller.setStage('正在取消', indeterminate: true);
          released.complete();
        });
        controller.updateProgress(0.3);
        await released.future;
        return outcome.future;
      },
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('正在压缩视频'), findsOneWidget);
    expect(find.text('旅行视频.mp4'), findsOneWidget);
    expect(find.text('30%'), findsOneWidget);
    final cancelButton = find.widgetWithText(TextButton, '取消');
    expect(cancelButton, findsOneWidget);

    await tester.tap(cancelButton);
    await tester.pump();
    expect(cancelCalls, 1);
    expect(find.text('正在取消…'), findsOneWidget);
    expect(find.text('取消'), findsNothing);
    final cancellingButton = tester.widget<TextButton>(
      find.widgetWithText(TextButton, '正在取消…'),
    );
    expect(cancellingButton.onPressed, isNull);

    // 取消中不可重复触发
    await tester.tap(find.text('正在取消…'), warnIfMissed: false);
    await tester.pump();
    expect(cancelCalls, 1);
    expect(find.byType(AlertDialog), findsOneWidget);
    _expectNotDisposed(captured);

    outcome.complete(0);
    await tester.pumpAndSettle();
    expect(await runFuture, 0);
    expect(find.byType(AlertDialog), findsNothing);
    _expectDisposed(captured);
  });

  testWidgets('进度弹窗完成时只关闭自有路由，不 pop 覆盖路由', (tester) async {
    final pageContext = await _pumpPage(tester);
    final actionGate = Completer<int>();
    late CryptoProgressController captured;

    final runFuture = CryptoProgressDialog.run<int>(
      pageContext,
      label: '正在解密导出',
      fileName: '旅行视频.mp4',
      action: (controller) {
        captured = controller;
        return actionGate.future;
      },
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(AlertDialog), findsOneWidget);

    final navigator = Navigator.of(pageContext);
    _pushCoveringPage(navigator);
    await tester.pumpAndSettle();
    expect(find.text('覆盖页'), findsOneWidget);

    actionGate.complete(7);
    await tester.pumpAndSettle();
    expect(await runFuture, 7);
    _expectDisposed(captured);

    // 覆盖路由保持不动，没有被进度弹窗的关闭误 pop
    expect(find.text('覆盖页'), findsOneWidget);

    // 关闭覆盖路由后回到列表页，进度弹窗没有残留
    navigator.pop();
    await tester.pumpAndSettle();
    expect(find.text('覆盖页'), findsNothing);
    expect(find.text('列表页'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('页面 context 卸载后 run 仍关闭自有路由并释放 controller', (tester) async {
    final showPage = ValueNotifier<bool>(true);
    addTearDown(showPage.dispose);
    final pageContext = await _pumpSwitchablePage(tester, showPage);

    final actionGate = Completer<int>();
    late CryptoProgressController captured;
    final runFuture = CryptoProgressDialog.run<int>(
      pageContext,
      label: '正在加密',
      progress: 0.0,
      action: (controller) {
        captured = controller;
        return actionGate.future;
      },
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(AlertDialog), findsOneWidget);

    showPage.value = false;
    await tester.pumpAndSettle();
    expect(pageContext.mounted, isFalse);
    expect(find.text('替换页'), findsOneWidget);
    expect(find.byType(AlertDialog), findsOneWidget);

    actionGate.complete(3);
    await tester.pumpAndSettle();
    expect(await runFuture, 3);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('替换页'), findsOneWidget);
    _expectDisposed(captured);
  });

  testWidgets('controller 只在弹窗路由完全移除后释放（退场动画期间仍存活）', (tester) async {
    final pageContext = await _pumpPage(tester);
    final controller = VideoToolProgressController(
      label: '正在生成选中片段',
      fileName: '旅行视频.mp4',
    );
    final handle = VideoToolProgressDialog.show(pageContext, controller);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    _expectNotDisposed(controller);

    final closeFuture = handle.close();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    // 退场动画中：路由仍挂载、弹窗仍可见、controller 尚未释放
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(handle.isClosed, isFalse);
    _expectNotDisposed(controller);

    await tester.pumpAndSettle();
    await closeFuture;
    expect(find.byType(AlertDialog), findsNothing);
    expect(handle.isClosed, isTrue);
    _expectDisposed(controller);

    // 幂等：重复关闭不会再操作路由
    await handle.close();
    expect(find.text('列表页'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('run 向上抛出 action 异常，同时仍关闭弹窗并释放 controller', (tester) async {
    final pageContext = await _pumpPage(tester);
    final gate = Completer<void>();
    late CryptoProgressController captured;
    final runFuture = CryptoProgressDialog.run<int>(
      pageContext,
      label: '正在加密',
      action: (controller) async {
        captured = controller;
        await gate.future;
        throw StateError('加密失败');
      },
    );
    final expectation = expectLater(runFuture, throwsA(isA<StateError>()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('正在加密'), findsOneWidget);

    gate.complete();
    await tester.pumpAndSettle();
    await expectation;
    expect(find.byType(AlertDialog), findsNothing);
    _expectDisposed(captured);
  });

  testWidgets('action 在首帧前同步抛错/立即完成时仍只关闭自有路由', (tester) async {
    final pageContext = await _pumpPage(tester);

    final failing = CryptoProgressDialog.run<int>(
      pageContext,
      label: '正在加密',
      progress: 0.0,
      action: (controller) => Future<int>.error(StateError('立即失败')),
    );
    final failingExpectation = expectLater(failing, throwsA(isA<StateError>()));
    await tester.pumpAndSettle();
    await failingExpectation;
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('列表页'), findsOneWidget);

    final completed = CryptoProgressDialog.run<int>(
      pageContext,
      label: '正在加密',
      progress: 0.0,
      action: (controller) async => 5,
    );
    await tester.pumpAndSettle();
    expect(await completed, 5);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('列表页'), findsOneWidget);

    // 句柄在路由尚未完成入场动画时立即关闭
    final controller = CryptoProgressController(label: '正在加密', progress: 0.0);
    final handle = CryptoProgressDialog.show(pageContext, controller);
    final closeFuture = handle.close();
    await tester.pumpAndSettle();
    await closeFuture;
    expect(handle.isClosed, isTrue);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('列表页'), findsOneWidget);
    _expectDisposed(controller);
  });

  testWidgets('showLoading 屏蔽返回键/遮罩，close 只关闭自有路由且可重复调用', (tester) async {
    final pageContext = await _pumpPage(tester);
    final handle = AppProgressDialog.showLoading(pageContext, label: '正在清理缓存');
    await tester.pump();
    await _pumpFrames(tester);

    expect(find.text('正在清理缓存'), findsOneWidget);
    expect(find.byType(AlertDialog), findsOneWidget);
    // 无操作按钮的阻塞加载：不定进度、没有取消按钮
    expect(find.byType(TextButton), findsNothing);
    final indicator = tester.widget<LinearProgressIndicator>(
      find.byType(LinearProgressIndicator),
    );
    expect(indicator.value, isNull);

    await _pressSystemBack(tester, settle: false);
    expect(find.text('正在清理缓存'), findsOneWidget);
    expect(handle.isClosed, isFalse);

    await tester.tapAt(const Offset(5, 5));
    await _pumpFrames(tester, frames: 2);
    expect(find.text('正在清理缓存'), findsOneWidget);

    // 被其他路由覆盖时关闭只移除自有路由
    final navigator = Navigator.of(pageContext);
    _pushCoveringPage(navigator);
    await _pumpFrames(tester, frames: 10);
    expect(find.text('覆盖页'), findsOneWidget);

    final firstClose = handle.close();
    final secondClose = handle.close();
    await _pumpFrames(tester, frames: 2);
    await Future.wait([firstClose, secondClose]);
    expect(handle.isClosed, isTrue);
    expect(find.text('覆盖页'), findsOneWidget);

    navigator.pop();
    // 加载弹窗路由已移除，剩余退场动画可正常 settle
    await tester.pumpAndSettle();
    expect(find.text('覆盖页'), findsNothing);
    expect(find.text('列表页'), findsOneWidget);
    expect(find.text('正在清理缓存'), findsNothing);
  });

  testWidgets('showLoading 在页面 context 卸载后仍可关闭自有路由', (tester) async {
    final showPage = ValueNotifier<bool>(true);
    addTearDown(showPage.dispose);
    final pageContext = await _pumpSwitchablePage(tester, showPage);

    final handle = AppProgressDialog.showLoading(pageContext, label: '正在清理缓存');
    await tester.pump();
    await _pumpFrames(tester);
    expect(find.text('正在清理缓存'), findsOneWidget);

    showPage.value = false;
    await _pumpFrames(tester, frames: 3);
    expect(pageContext.mounted, isFalse);
    expect(find.text('正在清理缓存'), findsOneWidget);

    await _finishClosing(tester, handle);
    expect(find.text('正在清理缓存'), findsNothing);
    expect(find.text('替换页'), findsOneWidget);
  });

  testWidgets('runLoading 关闭自有路由并返回/抛出 action 结果', (tester) async {
    final pageContext = await _pumpPage(tester);
    final gate = Completer<String>();
    final future = AppProgressDialog.runLoading<String>(
      pageContext,
      label: '正在清理缓存',
      action: () => gate.future,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('正在清理缓存'), findsOneWidget);

    gate.complete('done');
    await tester.pumpAndSettle();
    expect(await future, 'done');
    expect(find.byType(AlertDialog), findsNothing);

    final failing = AppProgressDialog.runLoading<void>(
      pageContext,
      label: '正在清理缓存',
      action: () async {
        throw StateError('清理失败');
      },
    );
    final expectation = expectLater(failing, throwsA(isA<StateError>()));
    await tester.pump();
    await tester.pumpAndSettle();
    await expectation;
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('列表页'), findsOneWidget);
  });
}
