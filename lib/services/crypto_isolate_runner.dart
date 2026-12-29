// lib/services/crypto_isolate_runner.dart — 加密 Worker Isolate 公共脚手架（启动/握手/进度协议/超时/销毁）

import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import 'crypto_isolate.dart';

/// 仅测试用钩子：替换 Worker 入口、注入 spawn 行为并观察 Isolate 生命周期
///
/// 生产代码不传该参数：默认入口 [cryptoWorker]、默认 `Isolate.spawn`。
@visibleForTesting
class CryptoIsolateRunnerHooks {
  /// Worker 入口函数
  final void Function(SendPort) entryPoint;

  /// Isolate 创建成功后的回调（测试可挂退出监听验证已回收）
  final void Function(Isolate isolate)? onSpawned;

  /// 替换 spawn（默认调用 `Isolate.spawn`）；测试用于模拟 spawn 失败/卡住
  final Future<Isolate> Function(
    void Function(SendPort) entryPoint,
    SendPort handshakePort,
    SendPort onErrorPort,
  )? spawn;

  const CryptoIsolateRunnerHooks({
    required this.entryPoint,
    this.onSpawned,
    this.spawn,
  });
}

/// 加密 Worker Isolate 生命周期管理
///
/// 统一「一次性命令」场景的 Isolate 启动与通信脚手架：
/// - 整体超时覆盖 spawn / 握手 / 执行 / 进度回调全过程，超时抛 [TimeoutException]
/// - 握手失败、Worker 未捕获异常、Worker 提前退出都会立即失败，不会等到超时
/// - 无论成功/失败/超时，finally 都关闭全部端口、kill 并等待 Isolate 退出回收；
///   优雅 kill 在宽限期内未退出则回退 [Isolate.immediate]
/// - 终态只允许完成一次（重复 done / error-after-done / 退出事件均被守卫）
class CryptoIsolateRunner {
  CryptoIsolateRunner._();

  /// Worker 退出后等待已在途 done/error 消息落地的短暂宽限
  static const Duration _exitDrainGrace = Duration(milliseconds: 100);

  /// 优雅 kill（beforeNextEvent）后等待退出的宽限；超时回退 immediate kill
  static const Duration _gracefulKillGrace = Duration(milliseconds: 150);

  /// immediate kill 后等待退出的上限（已死亡但未观测到退出事件的 Isolate 也受此约束）
  static const Duration _forcedKillWait = Duration(milliseconds: 700);

  /// 启动 worker 执行 [message] 描述的命令并等待完成
  ///
  /// [message] 无需包含 `progressPort`（由本方法注入）。
  /// [onProgress] 接收（经 [mapProgress] 映射后的）进度值。
  /// [mapError] 可把 worker 原始错误文本包装为调用方语境（默认原样）。
  static Future<void> run({
    required Map<String, dynamic> message,
    required Duration timeout,
    required String timeoutMessage,
    void Function(double value)? onProgress,
    double Function(double raw)? mapProgress,
    String Function(String message)? mapError,
    @visibleForTesting CryptoIsolateRunnerHooks? hooks,
  }) async {
    final handshakePort = ReceivePort();
    final progressPort = ReceivePort();
    final lifecyclePort = ReceivePort();
    final handshake = Completer<SendPort?>();
    final result = Completer<void>();
    final exited = Completer<void>();
    Isolate? isolate;
    bool commandSent = false;
    bool terminalReceived = false;
    bool shuttingDown = false;
    bool exitListenerAttached = false;
    Object? setupFailure;
    StackTrace? setupFailureStack;
    Timer? timeoutTimer;
    Timer? exitDrainTimer;
    StreamSubscription<dynamic>? handshakeSub;
    StreamSubscription<dynamic>? progressSub;
    StreamSubscription<dynamic>? lifecycleSub;

    Exception workerError(String detail) =>
        Exception(mapError != null ? mapError(detail) : detail);

    // 握手/执行阶段区分：握手期失败只唤醒握手等待，不提前把未监听的 result 置错
    void failSetup(Object error, [StackTrace? stackTrace]) {
      if (setupFailure == null) {
        setupFailure = error;
        setupFailureStack = stackTrace;
      }
      if (!handshake.isCompleted) {
        handshake.complete(null);
      }
    }

    void failOperation(Object error, [StackTrace? stackTrace]) {
      if (!result.isCompleted) {
        result.completeError(error, stackTrace);
      }
    }

    void handleFailure(Object error, [StackTrace? stackTrace]) {
      if (commandSent) {
        failOperation(error, stackTrace);
      } else {
        failSetup(error, stackTrace);
      }
    }

    try {
      timeoutTimer = Timer(timeout, () {
        final error = TimeoutException(timeoutMessage);
        if (commandSent) {
          failOperation(error);
        } else {
          failSetup(error);
        }
      });

      handshakeSub = handshakePort.listen((event) {
        if (handshake.isCompleted) {
          return;
        }
        if (event is SendPort) {
          handshake.complete(event);
        } else {
          failSetup(
            StateError(
              'Crypto worker handshake returned unexpected message: $event',
            ),
          );
        }
      });

      progressSub = progressPort.listen((event) {
        if (event is! Map) {
          return;
        }
        final rawType = event['type'];
        if (rawType is! String) {
          return;
        }
        final type = rawType;
        if (type == 'progress') {
          if (result.isCompleted) {
            return;
          }
          final rawValue = event['value'];
          final raw = rawValue is num ? rawValue.toDouble() : null;
          if (raw != null) {
            try {
              final value = mapProgress != null ? mapProgress(raw) : raw;
              onProgress?.call(value);
            } catch (e, stackTrace) {
              handleFailure(e, stackTrace);
            }
          }
        } else if (type == 'done') {
          terminalReceived = true;
          if (!result.isCompleted) {
            result.complete();
          }
        } else if (type == 'error') {
          terminalReceived = true;
          final rawMessage = event['message'];
          final messageText =
              rawMessage is String ? rawMessage : 'Unknown error';
          if (!result.isCompleted) {
            result.completeError(workerError(messageText));
          }
        }
      }, onError: (Object e, StackTrace stackTrace) {
        if (!shuttingDown) {
          handleFailure(workerError('progress port error: $e'), stackTrace);
        }
      });

      lifecycleSub = lifecyclePort.listen((event) {
        if (event is List && event.isNotEmpty) {
          // onError 端口：Worker 未捕获异常 [error, stackTrace]
          if (shuttingDown || terminalReceived || result.isCompleted) {
            return;
          }
          final detail = event.first?.toString() ?? 'unknown error';
          handleFailure(workerError('worker error: $detail'));
          return;
        }
        if (event != 'exit') {
          return;
        }
        if (!exited.isCompleted) {
          exited.complete();
        }
        if (shuttingDown || terminalReceived || result.isCompleted) {
          return;
        }
        // Worker 已退出：先给已在途的 done/error 协议消息一个落地窗口，再判定异常退出
        exitDrainTimer ??= Timer(_exitDrainGrace, () {
          if (shuttingDown || terminalReceived || result.isCompleted) {
            return;
          }
          handleFailure(
            workerError('worker exited before completing the operation'),
          );
        });
      }, onError: (Object e, StackTrace stackTrace) {
        if (!shuttingDown) {
          handleFailure(workerError('lifecycle port error: $e'), stackTrace);
        }
      });

      final entryPoint = hooks?.entryPoint ?? cryptoWorker;
      final spawn = hooks?.spawn ??
          (void Function(SendPort) entry, SendPort handshake,
              SendPort errorPort) {
            return Isolate.spawn<SendPort>(
              entry,
              handshake,
              onError: errorPort,
              errorsAreFatal: true,
              debugName: 'SnPlayerCryptoWorker',
            );
          };
      // spawn 超时后若 Isolate 迟到创建，立即回收，避免遗留孤儿 worker
      final spawnCompleter = Completer<Isolate>();
      var spawnAbandoned = false;
      spawn(entryPoint, handshakePort.sendPort, lifecyclePort.sendPort)
          .then<void>(
        (value) {
          if (spawnAbandoned) {
            _killQuietly(value, Isolate.immediate);
          } else if (!spawnCompleter.isCompleted) {
            spawnCompleter.complete(value);
          }
        },
        onError: (Object error, StackTrace stackTrace) {
          if (!spawnCompleter.isCompleted) {
            spawnCompleter.completeError(error, stackTrace);
          }
        },
      );
      isolate = await spawnCompleter.future.timeout(
        timeout,
        onTimeout: () {
          spawnAbandoned = true;
          throw TimeoutException(timeoutMessage);
        },
      );
      final spawned = isolate;
      try {
        spawned.addOnExitListener(lifecyclePort.sendPort, response: 'exit');
        exitListenerAttached = true;
      } catch (e) {
        debugPrint('[SnPlayer] CryptoIsolateRunner: addOnExitListener: $e');
      }
      hooks?.onSpawned?.call(spawned);

      final workerSendPort = await handshake.future;
      final failure = setupFailure;
      if (failure != null) {
        Error.throwWithStackTrace(
          failure,
          setupFailureStack ?? StackTrace.current,
        );
      }
      if (workerSendPort == null) {
        throw StateError('Crypto worker handshake did not provide a SendPort');
      }

      commandSent = true;
      workerSendPort.send(<String, dynamic>{
        ...message,
        'progressPort': progressPort.sendPort,
      });
      await result.future;
    } catch (e) {
      debugPrint('[SnPlayer] CryptoIsolateRunner: $e');
      rethrow;
    } finally {
      shuttingDown = true;
      timeoutTimer?.cancel();
      exitDrainTimer?.cancel();
      await handshakeSub?.cancel();
      await progressSub?.cancel();
      // 退出监听仍在工作：先 kill/reap（等待退出事件），再关闭生命周期端口
      final spawned = isolate;
      if (spawned != null) {
        await _shutdownIsolate(
          spawned,
          exited,
          waitForExit: exitListenerAttached,
        );
      }
      await lifecycleSub?.cancel();
      handshakePort.close();
      progressPort.close();
      lifecyclePort.close();
    }
  }

  /// 终止并回收 Isolate：先优雅 kill，宽限内未退出则 immediate kill，均等待退出事件
  ///
  /// 若退出事件已到达（含 Worker 自然退出），仅补一次 immediate kill 请求后直接返回。
  static Future<void> _shutdownIsolate(
    Isolate isolate,
    Completer<void> exited, {
    required bool waitForExit,
  }) async {
    if (!waitForExit) {
      _killQuietly(isolate, Isolate.immediate);
      return;
    }
    if (exited.isCompleted) {
      _killQuietly(isolate, Isolate.immediate);
      return;
    }
    if (!_killQuietly(isolate, Isolate.beforeNextEvent)) {
      _killQuietly(isolate, Isolate.immediate);
    }
    if (await _waitForExit(exited, _gracefulKillGrace)) {
      return;
    }
    _killQuietly(isolate, Isolate.immediate);
    await _waitForExit(exited, _forcedKillWait);
  }

  static bool _killQuietly(Isolate isolate, int priority) {
    try {
      isolate.kill(priority: priority);
      return true;
    } catch (e) {
      debugPrint('[SnPlayer] CryptoIsolateRunner: Isolate.kill failed $e');
      return false;
    }
  }

  static Future<bool> _waitForExit(
    Completer<void> exited,
    Duration maxWait,
  ) async {
    if (exited.isCompleted) {
      return true;
    }
    try {
      await exited.future.timeout(maxWait);
      return true;
    } on TimeoutException {
      return false;
    }
  }
}
