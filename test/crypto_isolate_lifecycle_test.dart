// test/crypto_isolate_lifecycle_test.dart — CryptoIsolateRunner 生命周期测试（握手/spawn 失败、超时、Worker 死亡、重复终态、清理回收）

import 'dart:async';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/services/crypto_isolate_runner.dart';

// ═══════════════════════════════════════════════════════════
// 测试用 Worker 入口（必须是顶层函数）
// ═══════════════════════════════════════════════════════════

/// 存活但不回传握手 SendPort（模拟握手卡住）
void _handshakeSilentWorker(SendPort handshakePort) {
  final keepAlive = ReceivePort();
  keepAlive.listen((_) {});
}

/// 回传非 SendPort 消息导致握手失败，随后保持存活等待被回收
void _badHandshakeWorker(SendPort handshakePort) {
  final keepAlive = ReceivePort();
  keepAlive.listen((_) {});
  handshakePort.send('not-a-send-port');
}

/// 启动即抛出未捕获异常（onError 端口收到错误）
void _throwingSetupWorker(SendPort handshakePort) {
  throw StateError('setup boom');
}

/// 握手后静默退出，不发任何终态消息（模拟执行中 Worker 死亡）
void _dyingAfterCommandWorker(SendPort handshakePort) {
  final receivePort = ReceivePort();
  handshakePort.send(receivePort.sendPort);
  receivePort.listen((_) {
    receivePort.close();
  });
}

/// 握手后收到命令即抛出未捕获异常（模拟执行中 Worker 崩溃）
void _crashAfterCommandWorker(SendPort handshakePort) {
  final receivePort = ReceivePort();
  handshakePort.send(receivePort.sendPort);
  receivePort.listen((_) {
    throw StateError('command boom');
  });
}

/// 握手后发送两个进度、两次 done 与一个迟到 error，并保持存活
void _duplicateDoneWorker(SendPort handshakePort) {
  final receivePort = ReceivePort();
  handshakePort.send(receivePort.sendPort);
  receivePort.listen((message) {
    final progressPort = (message as Map)['progressPort'] as SendPort?;
    progressPort?.send({'type': 'progress', 'value': 0.25});
    progressPort?.send({'type': 'progress', 'value': 0.5});
    progressPort?.send({'type': 'done'});
    progressPort?.send({'type': 'done'});
    progressPort?.send({'type': 'error', 'message': 'late error'});
  });
}

/// 握手后先回 error 再回 done（终态只允许生效一次），并保持存活
void _errorThenDoneWorker(SendPort handshakePort) {
  final receivePort = ReceivePort();
  handshakePort.send(receivePort.sendPort);
  receivePort.listen((message) {
    final progressPort = (message as Map)['progressPort'] as SendPort?;
    progressPort?.send({'type': 'error', 'message': 'boom'});
    progressPort?.send({'type': 'done'});
  });
}

/// 握手后回 done 并立即自然退出（done 与 exit 事件竞争）
void _doneThenExitWorker(SendPort handshakePort) {
  final receivePort = ReceivePort();
  handshakePort.send(receivePort.sendPort);
  receivePort.listen((message) {
    final progressPort = (message as Map)['progressPort'] as SendPort?;
    progressPort?.send({'type': 'done'});
    receivePort.close();
  });
}

/// 握手后一直存活、对命令不做任何响应（模拟执行卡住直到超时）
void _hangAfterCommandWorker(SendPort handshakePort) {
  final receivePort = ReceivePort();
  handshakePort.send(receivePort.sendPort);
  receivePort.listen((_) {});
}

/// 启动后立即返回退出，未进行握手（模拟 Worker 启动阶段静默死亡）
void _silentExitWorker(SendPort handshakePort) {}

// ═══════════════════════════════════════════════════════════
// 测试辅助
// ═══════════════════════════════════════════════════════════

/// 监听被 runner 实际 spawn 的 Isolate 的退出事件（验证 kill/reap）
class _ExitProbe {
  final ReceivePort _port = ReceivePort();
  final Completer<void> exited = Completer<void>();

  _ExitProbe() {
    _port.listen((_) {
      if (!exited.isCompleted) {
        exited.complete();
      }
    });
  }

  void onSpawned(Isolate isolate) {
    isolate.addOnExitListener(_port.sendPort);
  }

  void close() {
    _port.close();
  }
}

Matcher _throwsTimeout(String message) {
  return throwsA(
    isA<TimeoutException>().having((e) => e.message, 'message', message),
  );
}

Matcher _throwsExceptionContaining(String text) {
  return throwsA(
    isA<Exception>().having((e) => e.toString(), 'toString()', contains(text)),
  );
}

void main() {
  test('正常协议：进度映射、重复 done 与迟到 error 只完成一次，清理后 Isolate 已回收', () async {
    final probe = _ExitProbe();
    final progress = <double>[];
    final hooks = CryptoIsolateRunnerHooks(
      entryPoint: _duplicateDoneWorker,
      onSpawned: probe.onSpawned,
    );

    await CryptoIsolateRunner.run(
      message: const {'command': 'test'},
      timeout: const Duration(seconds: 5),
      timeoutMessage: 'should not timeout',
      onProgress: progress.add,
      mapProgress: (raw) => raw * 2,
      hooks: hooks,
    );

    expect(progress, [0.5, 1.0]);
    await probe.exited.future.timeout(const Duration(seconds: 2));
    probe.close();
  });

  test('Worker 回传 error 后忽略迟到 done，错误经 mapError 包装', () async {
    final probe = _ExitProbe();
    final hooks = CryptoIsolateRunnerHooks(
      entryPoint: _errorThenDoneWorker,
      onSpawned: probe.onSpawned,
    );

    await expectLater(
      CryptoIsolateRunner.run(
        message: const {'command': 'test'},
        timeout: const Duration(seconds: 5),
        timeoutMessage: 'should not timeout',
        mapError: (message) => 'mapped: $message',
        hooks: hooks,
      ),
      _throwsExceptionContaining('mapped: boom'),
    );
    await probe.exited.future.timeout(const Duration(seconds: 2));
    probe.close();
  });

  test('握手回传消息类型错误：快速失败，不等待超时', () async {
    final probe = _ExitProbe();
    final hooks = CryptoIsolateRunnerHooks(
      entryPoint: _badHandshakeWorker,
      onSpawned: probe.onSpawned,
    );
    final sw = Stopwatch()..start();

    await expectLater(
      CryptoIsolateRunner.run(
        message: const {'command': 'test'},
        timeout: const Duration(seconds: 5),
        timeoutMessage: 'should not timeout',
        hooks: hooks,
      ),
      throwsA(isA<StateError>()),
    );

    expect(sw.elapsed, lessThan(const Duration(seconds: 2)));
    await probe.exited.future.timeout(const Duration(seconds: 2));
    probe.close();
  });

  test('Worker 启动即抛错：经 onError 快速失败，不等待超时', () async {
    const hooks = CryptoIsolateRunnerHooks(entryPoint: _throwingSetupWorker);
    final sw = Stopwatch()..start();

    await expectLater(
      CryptoIsolateRunner.run(
        message: const {'command': 'test'},
        timeout: const Duration(seconds: 5),
        timeoutMessage: 'should not timeout',
        hooks: hooks,
      ),
      _throwsExceptionContaining('worker error'),
    );

    expect(sw.elapsed, lessThan(const Duration(seconds: 2)));
  });

  test('握手阶段超时：抛 TimeoutException，终止并回收 Isolate', () async {
    final probe = _ExitProbe();
    final hooks = CryptoIsolateRunnerHooks(
      entryPoint: _handshakeSilentWorker,
      onSpawned: probe.onSpawned,
    );
    final sw = Stopwatch()..start();

    await expectLater(
      CryptoIsolateRunner.run(
        message: const {'command': 'test'},
        timeout: const Duration(milliseconds: 200),
        timeoutMessage: 'handshake timeout',
        hooks: hooks,
      ),
      _throwsTimeout('handshake timeout'),
    );

    expect(sw.elapsed, lessThan(const Duration(seconds: 2)));
    await probe.exited.future.timeout(const Duration(seconds: 2));
    probe.close();
  });

  test('执行阶段超时：抛 TimeoutException，终止并回收 Isolate', () async {
    final probe = _ExitProbe();
    final hooks = CryptoIsolateRunnerHooks(
      entryPoint: _hangAfterCommandWorker,
      onSpawned: probe.onSpawned,
    );
    final sw = Stopwatch()..start();

    await expectLater(
      CryptoIsolateRunner.run(
        message: const {'command': 'test'},
        timeout: const Duration(milliseconds: 200),
        timeoutMessage: 'operation timeout',
        hooks: hooks,
      ),
      _throwsTimeout('operation timeout'),
    );

    expect(sw.elapsed, lessThan(const Duration(seconds: 2)));
    await probe.exited.future.timeout(const Duration(seconds: 2));
    probe.close();
  });

  test('握手后 Worker 自然退出且未发终态：快速失败，不等到超时', () async {
    final probe = _ExitProbe();
    final hooks = CryptoIsolateRunnerHooks(
      entryPoint: _dyingAfterCommandWorker,
      onSpawned: probe.onSpawned,
    );
    final sw = Stopwatch()..start();

    await expectLater(
      CryptoIsolateRunner.run(
        message: const {'command': 'test'},
        timeout: const Duration(seconds: 5),
        timeoutMessage: 'should not timeout',
        mapError: (message) => 'mapped: $message',
        hooks: hooks,
      ),
      _throwsExceptionContaining('worker exited'),
    );

    expect(sw.elapsed, lessThan(const Duration(seconds: 2)));
    await probe.exited.future.timeout(const Duration(seconds: 2));
    probe.close();
  });

  test('执行中 Worker 未捕获异常：快速失败并回收 Isolate', () async {
    final probe = _ExitProbe();
    final hooks = CryptoIsolateRunnerHooks(
      entryPoint: _crashAfterCommandWorker,
      onSpawned: probe.onSpawned,
    );
    final sw = Stopwatch()..start();

    await expectLater(
      CryptoIsolateRunner.run(
        message: const {'command': 'test'},
        timeout: const Duration(seconds: 5),
        timeoutMessage: 'should not timeout',
        hooks: hooks,
      ),
      _throwsExceptionContaining('command boom'),
    );

    expect(sw.elapsed, lessThan(const Duration(seconds: 2)));
    await probe.exited.future.timeout(const Duration(seconds: 2));
    probe.close();
  });

  test('done 后 Worker 立即自然退出：仍按成功完成', () async {
    final probe = _ExitProbe();
    final hooks = CryptoIsolateRunnerHooks(
      entryPoint: _doneThenExitWorker,
      onSpawned: probe.onSpawned,
    );
    final sw = Stopwatch()..start();

    await CryptoIsolateRunner.run(
      message: const {'command': 'test'},
      timeout: const Duration(seconds: 5),
      timeoutMessage: 'should not timeout',
      hooks: hooks,
    );

    expect(sw.elapsed, lessThan(const Duration(seconds: 2)));
    await probe.exited.future.timeout(const Duration(seconds: 2));
    probe.close();
  });

  test('spawn 失败：立即抛出，不悬挂', () async {
    final hooks = CryptoIsolateRunnerHooks(
      entryPoint: _duplicateDoneWorker,
      spawn: (entry, handshake, errorPort) =>
          Future<Isolate>.error(StateError('spawn failed')),
    );
    final sw = Stopwatch()..start();

    await expectLater(
      CryptoIsolateRunner.run(
        message: const {'command': 'test'},
        timeout: const Duration(seconds: 5),
        timeoutMessage: 'should not timeout',
        hooks: hooks,
      ),
      throwsA(isA<StateError>().having(
        (e) => e.message,
        'message',
        'spawn failed',
      )),
    );
    expect(sw.elapsed, lessThan(const Duration(seconds: 1)));
  });

  test('spawn 卡住：由超时兜底，不无限等待', () async {
    final hang = Completer<Isolate>();
    final hooks = CryptoIsolateRunnerHooks(
      entryPoint: _duplicateDoneWorker,
      spawn: (entry, handshake, errorPort) => hang.future,
    );
    final sw = Stopwatch()..start();

    await expectLater(
      CryptoIsolateRunner.run(
        message: const {'command': 'test'},
        timeout: const Duration(milliseconds: 200),
        timeoutMessage: 'spawn timeout',
        hooks: hooks,
      ),
      _throwsTimeout('spawn timeout'),
    );
    expect(sw.elapsed, lessThan(const Duration(seconds: 2)));
  });

  test('spawn 超时后迟到创建的 Isolate 会被立即回收', () async {
    final spawnCompleter = Completer<Isolate>();
    final hooks = CryptoIsolateRunnerHooks(
      entryPoint: _hangAfterCommandWorker,
      spawn: (entry, handshake, errorPort) => spawnCompleter.future,
    );

    await expectLater(
      CryptoIsolateRunner.run(
        message: const {'command': 'late spawn'},
        timeout: const Duration(milliseconds: 200),
        timeoutMessage: 'spawn timeout',
        hooks: hooks,
      ),
      _throwsTimeout('spawn timeout'),
    );

    // 超时返回后才真正创建 Isolate；runner 应识别为迟到结果并 kill
    final exitPort = ReceivePort();
    final exited = Completer<void>();
    final unusedHandshake = ReceivePort();
    exitPort.listen((_) {
      if (!exited.isCompleted) {
        exited.complete();
      }
    });
    Isolate? lateIsolate;
    addTearDown(() {
      lateIsolate?.kill(priority: Isolate.immediate);
      exitPort.close();
    });

    lateIsolate = await Isolate.spawn<SendPort>(
      _hangAfterCommandWorker,
      unusedHandshake.sendPort,
      onError: exitPort.sendPort,
      errorsAreFatal: true,
    );
    unusedHandshake.close();
    lateIsolate.addOnExitListener(exitPort.sendPort);
    spawnCompleter.complete(lateIsolate);

    await exited.future.timeout(const Duration(seconds: 2));
  });

  test('Worker 在握手前静默退出：由超时兜底，清理耗时有界', () async {
    const hooks = CryptoIsolateRunnerHooks(entryPoint: _silentExitWorker);
    final sw = Stopwatch()..start();

    await expectLater(
      CryptoIsolateRunner.run(
        message: const {'command': 'test'},
        timeout: const Duration(milliseconds: 200),
        timeoutMessage: 'setup timeout',
        hooks: hooks,
      ),
      _throwsTimeout('setup timeout'),
    );
    expect(sw.elapsed, lessThan(const Duration(seconds: 3)));
  });
}
