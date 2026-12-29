// lib/services/streaming/streaming_worker_session.dart — 流式解密 worker 会话（长驻 Isolate 生命周期 + Range 请求流控 / LRU 块缓存 / 精确取消）

import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import '../../config/playback.dart';
import '../streaming_decrypt_worker.dart';
import 'isolate_protocol.dart';
import 'streaming_block_cache.dart';

/// 流式解密 worker 会话
///
/// 持有长驻解密 Isolate 与请求级流控状态：
/// - 启动/初始化/销毁 worker（[start] / [markStopped] / [release]）
/// - [decryptAndStream] 先处理内存 LRU 块缓存命中部分，未命中部分交给 worker：
///   每个请求分配唯一 requestId 支持并发 Range 独立取消；ack 窗口流控；
///   连接断开时发 cancel + ack 并返回 false（代理据此 RST 重置连接）。
class StreamingWorkerSession {
  Isolate? _worker;
  SendPort? _workerSendPort;

  /// 内存块缓存（LRU），key 为块索引
  final StreamingBlockCache _blockCache = StreamingBlockCache();

  /// 递增的请求 ID，用于 worker 精确取消单个 decrypt_range 请求
  ///
  /// 解决并发 Range 请求（视频轨+音频轨）时全局 cancelled 标志互相干扰的问题：
  /// 每个 decrypt_range 分配唯一 ID，cancel 携带目标 ID，worker 仅取消匹配请求。
  int _nextRequestId = 0;

  /// 活跃请求的 replyPort 集合
  ///
  /// stop() 时逐个 close：worker 被 kill 后不再回消息，
  /// 卡在 `await for (replyPort)` 的请求 Future 会永久挂起并泄漏端口。
  final Set<ReceivePort> _activeReplyPorts = {};

  bool _stopped = false;

  /// 是否已标记停止（停止后拒绝新数据写入）
  bool get isStopped => _stopped;

  /// 启动长驻解密 worker 并初始化（key/iv/encPath 只传一次）
  Future<void> start({
    required Uint8List key,
    required Uint8List iv,
    required String encPath,
  }) async {
    final workerReceivePort = ReceivePort();
    _worker = await Isolate.spawn(decryptWorkerEntry, workerReceivePort.sendPort);
    _workerSendPort = await workerReceivePort.first as SendPort;

    _workerSendPort!.send({
      IsolateProtocol.type: IsolateProtocol.init,
      IsolateProtocol.key: key,
      IsolateProtocol.iv: iv,
      IsolateProtocol.encPath: encPath,
    });
  }

  /// 标记停止（同步生效，阻止后续块写入）
  void markStopped() {
    _stopped = true;
  }

  /// 释放 worker 与所有在途请求端口、清空块缓存
  void release() {
    // 关闭活跃请求的 replyPort：worker 被 kill 后不再回消息，
    // 不关闭会让 decryptAndStream 的 await for 永久挂起
    for (final port in _activeReplyPorts.toList()) {
      port.close();
    }
    _activeReplyPorts.clear();

    // kill(immediate) 会立即终止 Isolate，无需先发消息（消息不会被处理）
    _worker?.kill(priority: Isolate.immediate);
    _worker = null;
    _workerSendPort = null;

    _blockCache.clear();
  }

  /// 解密并流式输出指定范围的数据
  ///
  /// 解密在长驻 worker Isolate 中执行（streaming_decrypt_worker.dart），
  /// 主线程仅负责 HTTP 响应写入；LRU 块缓存命中时不经过 worker；
  /// ack 窗口流控限制超前解密量；seek 时旧连接断开，发 cancel + ack 唤醒 worker 退出。
  ///
  /// 返回 true 表示完整写入了 contentLength 字节；
  /// 返回 false 表示提前终止（seek/取消/连接断开/worker 错误）。
  Future<bool> decryptAndStream(
    HttpResponse response,
    int rangeStart,
    int contentLength,
  ) async {
    int remaining = contentLength;
    int currentPos = rangeStart;

    // 阶段 1：处理连续的缓存命中块（主线程直接返回，不经过 worker）
    while (remaining > 0 && !_stopped) {
      final blockIndex = currentPos ~/ streamingDecryptBlockSize;
      final blockOffset = currentPos % streamingDecryptBlockSize;
      final cachedBlock = _blockCache.get(blockIndex);

      if (cachedBlock == null) {
        break;
      }

      final chunkLen = remaining < streamingDecryptBlockSize
          ? remaining
          : streamingDecryptBlockSize;
      final srcEnd = blockOffset + chunkLen;
      final actualEnd = srcEnd > cachedBlock.length ? cachedBlock.length : srcEnd;
      final actualCopyLen = actualEnd - blockOffset;

      if (actualCopyLen <= 0) {
        break;
      }

      try {
        response.add(cachedBlock.sublist(blockOffset, actualEnd));
        await response.flush();
      } catch (e) {
        // 连接已断开（seek/stop），提前终止
        return false;
      }
      remaining -= actualCopyLen;
      currentPos += actualCopyLen;
    }

    if (remaining <= 0) {
      return true;
    }
    if (_stopped) {
      return false;
    }

    // 阶段 2：缓存未命中部分交给 worker Isolate 解密
    if (_workerSendPort == null) {
      debugPrint('[SnPlayer] StreamingWorkerSession: worker 不可用，跳过');
      return false;
    }

    final replyPort = ReceivePort();
    _activeReplyPorts.add(replyPort);
    SendPort? ackPort;

    // 分配唯一 requestId，用于精确取消此请求（不影响并发的其他 decrypt_range）
    final requestId = _nextRequestId++;

    _workerSendPort!.send({
      IsolateProtocol.type: IsolateProtocol.decryptRange,
      IsolateProtocol.requestId: requestId,
      IsolateProtocol.rangeStart: currentPos,
      IsolateProtocol.contentLength: remaining,
      IsolateProtocol.replyPort: replyPort.sendPort,
    });

    try {
      await for (final event in replyPort) {
        if (_stopped) {
          _cancelWorkerRequest(requestId, ackPort);
          return false;
        }

        if (event is! Map) {
          continue;
        }
        final type = event[IsolateProtocol.type] as String?;

        if (type == IsolateProtocol.block) {
          final data = event[IsolateProtocol.data] as Uint8List;

          // 缓存 ackPort（第一块附带）
          if (event[IsolateProtocol.ackPort] != null) {
            ackPort = event[IsolateProtocol.ackPort] as SendPort;
          }

          // 更新内存块缓存（仅整块）
          if (event[IsolateProtocol.isFullBlock] == true) {
            final blockIndex = event[IsolateProtocol.blockIndex] as int;
            _blockCache.put(blockIndex, data);
          }

          try {
            response.add(data);
            await response.flush();
          } catch (e) {
            // 连接已断开（播放器 seek/stop），取消此 requestId 对应的 worker 任务
            _cancelWorkerRequest(requestId, ackPort);
            return false;
          }

          // 发 ack，让 worker 继续下一块
          ackPort?.send(IsolateProtocol.ack);
        } else if (type == IsolateProtocol.done) {
          return true;
        } else if (type == IsolateProtocol.cancelled) {
          return false;
        } else if (type == IsolateProtocol.error) {
          debugPrint(
              '[SnPlayer] StreamingWorkerSession: worker 错误: ${event[IsolateProtocol.message]}');
          return false;
        }
      }
    } finally {
      _activeReplyPorts.remove(replyPort);
      replyPort.close();
    }

    return false;
  }

  /// 取消指定请求并唤醒可能在等 ack 的 worker 任务（避免死锁）
  void _cancelWorkerRequest(int requestId, SendPort? ackPort) {
    _workerSendPort?.send({
      IsolateProtocol.type: IsolateProtocol.cancel,
      IsolateProtocol.requestId: requestId,
    });
    ackPort?.send(IsolateProtocol.ack);
  }
}
