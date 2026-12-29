// lib/services/streaming/streaming_worker_session.dart — 流式解密 worker 会话（长驻 Isolate 生命周期 + 精确 ack 窗口信用 / LRU 块缓存 / 精确取消）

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
///   每个请求分配唯一 requestId 支持并发 Range 独立取消；
///   **精确 ack 信用**：仅在当前窗口（[streamingAckWindowSize] 块）全部写入并
///   flush 完成后发送一次 ack，保证 worker 在途未确认块数 ≤ 窗口大小；
///   连接断开/取消时只发 `cancel`，由 worker 通过独立 `cancel-ack` 唤醒等待；
///   返回 false 时代理据 RST 重置连接。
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

  /// 已发送的窗口 ack 数量（测试观察精确信用用）
  int _ackSentCount = 0;

  /// 是否已标记停止（停止后拒绝新数据写入）
  bool get isStopped => _stopped;

  /// 内存块缓存（测试可直接检查哪些对齐整块已缓存）
  @visibleForTesting
  StreamingBlockCache get blockCache => _blockCache;

  /// 已发送的窗口 ack 计数（测试观察「一窗口一次 ack」）
  @visibleForTesting
  int get ackSentCount => _ackSentCount;

  /// 已分配的请求 ID 数（测试观察）
  @visibleForTesting
  int get nextRequestId => _nextRequestId;

  /// worker 是否存活
  @visibleForTesting
  bool get hasWorker => _worker != null;

  /// 启动长驻解密 worker 并初始化（key/iv/encPath 只传一次）
  ///
  /// spawn/握手失败时杀掉已创建的 isolate 并关闭握手端口，不遗留资源。
  Future<void> start({
    required Uint8List key,
    required Uint8List iv,
    required String encPath,
  }) async {
    if (_worker != null) {
      release();
    }
    _stopped = false;
    final workerReceivePort = ReceivePort();
    Isolate? spawned;
    try {
      spawned = await Isolate.spawn(
        decryptWorkerEntry,
        workerReceivePort.sendPort,
      );
      final sendPort = await workerReceivePort.first as SendPort;
      _worker = spawned;
      _workerSendPort = sendPort;
      sendPort.send({
        IsolateProtocol.type: IsolateProtocol.init,
        IsolateProtocol.key: key,
        IsolateProtocol.iv: iv,
        IsolateProtocol.encPath: encPath,
      });
    } catch (e) {
      spawned?.kill(priority: Isolate.immediate);
      _worker = null;
      _workerSendPort = null;
      rethrow;
    } finally {
      workerReceivePort.close();
    }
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
  /// 精确 ack 窗口流控限制超前解密量；seek 时旧连接断开，发 cancel 唤醒 worker 退出。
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

    // 当前窗口内已写入并 flush 的块数；每满一个窗口只发一次 ack 信用
    int blocksInWindow = 0;

    try {
      await for (final event in replyPort) {
        if (_stopped) {
          _cancelWorkerRequest(requestId);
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

          // 更新内存块缓存：仅缓存 512KB 对齐的完整整块
          if (event[IsolateProtocol.isFullBlock] == true &&
              data.length == streamingDecryptBlockSize) {
            final blockIndex = event[IsolateProtocol.blockIndex] as int;
            _blockCache.put(blockIndex, data);
          }

          try {
            response.add(data);
            await response.flush();
          } catch (e) {
            // 连接已断开（播放器 seek/stop），取消此 requestId 对应的 worker 任务
            _cancelWorkerRequest(requestId);
            return false;
          }

          if (_stopped) {
            _cancelWorkerRequest(requestId);
            return false;
          }

          blocksInWindow++;
          // 精确信用：整个窗口的块全部 flush 完成后才回一次 ack
          if (blocksInWindow >= streamingAckWindowSize) {
            if (ackPort == null) {
              // 协议异常：首块应附带 ackPort；无端口可 ack 时主动取消避免 worker 卡死
              _cancelWorkerRequest(requestId);
              return false;
            }
            ackPort.send(IsolateProtocol.ack);
            _ackSentCount++;
            blocksInWindow = 0;
          }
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

  /// 取消指定请求：只发送 cancel 命令，由 worker 通过独立 `cancel-ack` 唤醒
  /// 等待 ack 的任务（不再以 ack 信用冒充取消唤醒，避免窗口信用错乱）。
  void _cancelWorkerRequest(int requestId) {
    _workerSendPort?.send({
      IsolateProtocol.type: IsolateProtocol.cancel,
      IsolateProtocol.requestId: requestId,
    });
  }
}
