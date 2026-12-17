// lib/services/crypto_isolate_runner.dart — 加密 Worker Isolate 公共脚手架（启动/握手/进度协议/超时/销毁）

import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import 'crypto_isolate.dart';

/// 加密 Worker Isolate 生命周期管理
///
/// 统一「一次性命令」场景的 Isolate 启动与通信脚手架：
/// - `Isolate.spawn(cryptoWorker)` 并等待 worker 回传 SendPort
/// - 创建进度端口监听 `progress / done / error` 协议
/// - 注入 `progressPort` 并发送命令消息
/// - 超时抛 [TimeoutException]
/// - finally 关闭端口并优雅 kill（beforeNextEvent，失败回退 immediate）
class CryptoIsolateRunner {
  CryptoIsolateRunner._();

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
  }) async {
    final completer = Completer<void>();

    // 启动 worker
    final receivePort = ReceivePort();
    final isolate = await Isolate.spawn(cryptoWorker, receivePort.sendPort);

    // 等待 worker 回传它的 SendPort
    final workerSendPort = await receivePort.first as SendPort;

    // 创建进度监听端口
    final progressPort = ReceivePort();
    progressPort.listen((event) {
      if (event is! Map) {
        return;
      }
      final type = event['type'] as String?;
      if (type == 'progress') {
        final raw = (event['value'] as num?)?.toDouble();
        if (raw != null) {
          onProgress?.call(mapProgress != null ? mapProgress(raw) : raw);
        }
      } else if (type == 'done') {
        if (!completer.isCompleted) {
          completer.complete();
        }
      } else if (type == 'error') {
        final msg = event['message'] as String? ?? 'Unknown error';
        if (!completer.isCompleted) {
          completer.completeError(
            Exception(mapError != null ? mapError(msg) : msg),
          );
        }
      }
    });

    try {
      final payload = <String, dynamic>{
        ...message,
        'progressPort': progressPort.sendPort,
      };
      workerSendPort.send(payload);

      await completer.future.timeout(timeout, onTimeout: () {
        throw TimeoutException(timeoutMessage);
      });
    } catch (e) {
      debugPrint('[SnPlayer] CryptoIsolateRunner: $e');
      rethrow;
    } finally {
      progressPort.close();
      receivePort.close();
      // 优雅关闭：先尝试 beforeNextEvent，失败后再 immediate
      try {
        isolate.kill(priority: Isolate.beforeNextEvent);
      } catch (e) {
        debugPrint('[SnPlayer] CryptoIsolateRunner: Isolate.kill failed $e');
        isolate.kill(priority: Isolate.immediate);
      }
    }
  }
}
