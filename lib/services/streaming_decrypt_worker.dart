// lib/services/streaming_decrypt_worker.dart — 流式解密长驻 Worker Isolate（按需 Range 解密、精确 ack 窗口信用、有界取消墓碑、对齐整块标记）

import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:pointycastle/api.dart';

import '../config/crypto.dart';
import '../config/playback.dart';
import '../utils/crypto_utils.dart';
import 'streaming/isolate_protocol.dart';

// 解密在独立 Isolate 执行，主线程事件循环零同步阻塞。
// 主线程通过 SendPort 发送命令，worker 通过 replyPort 回传解密数据块。
//
// 命令：
// - 'init': 初始化 key/iv/encPath（只调一次）
// - 'decrypt_range': 解密指定范围，连续回传数据块
// - 'cancel': 取消指定 requestId 的解密任务（seek/连接断开时调用）
//
// 注：无 'stop' 命令——代理停止时直接 kill(immediate)，消息不会被处理。
//
// ack 信用契约（精确、有界）：
// - worker 每发 [streamingAckWindowSize] 块后等待主线程恰好一次 `ack`；
//   初始信用即一个窗口，因此 worker 在途未确认块数恒 ≤ streamingAckWindowSize。
// - 主线程仅在「整个窗口的全部块都已写入并 flush 完成」后发送一次 `ack`，
//   绝不逐块 ack（避免 ack 信用累积导致窗口失效）。
// - 取消唤醒使用独立消息值 `cancel-ack`（仅 worker 的取消处理发送），与 ack 信用
//   严格区分：主线程取消时只发 `cancel`，不再补发 `ack`。
// - 迟到/未知请求的取消记入有界墓碑（FIFO 淘汰），避免 Set 无限增长。
//
// 缓存契约（与主线程 LRU 块缓存配合）：
// - seek 后首块最多 64KB，快速返回且不跨 512KB 块边界；首块及其后补到下一个
//   512KB 边界的字节均标记为非整块（uncached）；之后对齐的完整 512KB 块
//   （isFullBlock=true）才可进入主线程 LRU 块缓存。
// - 读取以实际写入字节数为准；短读/截断一律上报 error，绝不以零填充假装完整；
//   EOF 时仍有未解密字节同样上报 error。

/// 首块快速返回大小（64KB，不进入 LRU 块缓存）
const int streamingFirstChunkSize = 64 * 1024;

/// worker 端迟到取消墓碑上限（有界，FIFO 淘汰最旧）
const int streamingCancelTombstoneLimit = 64;

/// 有界取消墓碑表：记录「尚未匹配到活跃请求」的取消 requestId
///
/// - 活跃请求的取消直接进活跃取消集合并唤醒其 ack 等待；
/// - 尚未启动（或已结束）的请求取消记入此表，限定 [limit] 条，超出淘汰最旧；
/// - 请求启动时 [consume] 墓碑：命中则立即回 cancelled，不再打开文件。
class StreamingCancelTombstones {
  StreamingCancelTombstones({this.limit = streamingCancelTombstoneLimit})
      : assert(limit > 0);

  final int limit;
  final Set<int> _ids = <int>{};
  final List<int> _order = <int>[];

  /// 当前墓碑数量
  int get length => _ids.length;

  /// 是否记录了该取消 id
  bool contains(int requestId) => _ids.contains(requestId);

  /// 记录一次取消；满员时淘汰最旧的墓碑
  void add(int requestId) {
    if (!_ids.add(requestId)) {
      return;
    }
    _order.add(requestId);
    while (_order.length > limit) {
      _ids.remove(_order.removeAt(0));
    }
  }

  /// 请求启动时消费墓碑；返回 true 表示该请求在启动前已被取消
  bool consume(int requestId) {
    if (!_ids.remove(requestId)) {
      return false;
    }
    _order.remove(requestId);
    return true;
  }

  /// 移除指定 id（活跃请求结束清理用）
  void remove(int requestId) {
    if (_ids.remove(requestId)) {
      _order.remove(requestId);
    }
  }

  /// 清空全部墓碑
  void clear() {
    _ids.clear();
    _order.clear();
  }
}

/// worker 入口函数（顶层函数，Isolate.spawn 要求）
void decryptWorkerEntry(SendPort mainPort) {
  final receivePort = ReceivePort();
  mainPort.send(receivePort.sendPort);

  Uint8List? key;
  Uint8List? iv;
  String? encPath;

  // 活跃请求的取消集合（请求结束即移除，不参与墓碑淘汰）
  final activeCancelled = <int>{};
  // 尚未启动/已结束请求的迟到取消（有界，防 Set 无限增长）
  final tombstones = StreamingCancelTombstones();

  // 每个活跃请求的 ackReceivePort.sendPort（取消时用于发送独立唤醒信号）
  final requestAckPorts = <int, SendPort>{};

  receivePort.listen((message) async {
    if (message is! Map) {
      return;
    }
    final type = message[IsolateProtocol.type] as String?;

    if (type == IsolateProtocol.init) {
      key = message[IsolateProtocol.key] as Uint8List;
      iv = message[IsolateProtocol.iv] as Uint8List;
      encPath = message[IsolateProtocol.encPath] as String;
      return;
    }

    if (type == IsolateProtocol.cancel) {
      final rid = message[IsolateProtocol.requestId] as int;
      final ackPort = requestAckPorts[rid];
      if (ackPort != null) {
        if (activeCancelled.add(rid)) {
          // 与 ack 信用严格区分：独立取消唤醒，唤醒卡在等待窗口 ack 的任务
          ackPort.send(IsolateProtocol.cancelAck);
        }
      } else {
        // 请求尚未启动（或已结束）：记录为有界墓碑，启动时立即拒绝
        tombstones.add(rid);
      }
      return;
    }

    if (type == IsolateProtocol.decryptRange) {
      final replyPort = message[IsolateProtocol.replyPort] as SendPort;
      final requestId = message[IsolateProtocol.requestId] as int;
      if (key == null || iv == null || encPath == null) {
        replyPort.send({
          IsolateProtocol.type: IsolateProtocol.error,
          IsolateProtocol.message: 'worker not initialized',
        });
        return;
      }
      if (tombstones.consume(requestId)) {
        replyPort.send({IsolateProtocol.type: IsolateProtocol.cancelled});
        return;
      }
      try {
        await _decryptRangeInWorker(
          message[IsolateProtocol.rangeStart] as int,
          message[IsolateProtocol.contentLength] as int,
          replyPort,
          key!,
          iv!,
          encPath!,
          () => activeCancelled.contains(requestId),
          requestId,
          requestAckPorts,
        );
      } catch (e) {
        replyPort.send({
          IsolateProtocol.type: IsolateProtocol.error,
          IsolateProtocol.message: e.toString(),
        });
      } finally {
        // 清理：移除 ackPort、活跃取消标记；墓碑理论上已消费，兜底移除
        requestAckPorts.remove(requestId);
        activeCancelled.remove(requestId);
        tombstones.remove(requestId);
      }
    }
  });
}

/// worker 内部：解密指定范围并流式回传
///
/// 使用精确 ack 窗口信用（每窗口 [streamingAckWindowSize] 块等一次 ack，
/// 取消唤醒走独立 `cancel-ack` 信号）；首块 64KB 与补齐到块边界的字节不缓存；
/// 短读/截断/提前 EOF 上报 error，绝不以零填充补齐。
Future<void> _decryptRangeInWorker(
  int rangeStart,
  int contentLength,
  SendPort replyPort,
  Uint8List key,
  Uint8List iv,
  String encPath,
  bool Function() isCancelled,
  int requestId,
  Map<int, SendPort> requestAckPorts,
) async {
  const blockSize = streamingDecryptBlockSize;
  const ackWindowSize = streamingAckWindowSize;

  final ackReceivePort = ReceivePort();
  final ackIterator = StreamIterator(ackReceivePort);
  // 打开文件前先注册 ackPort：取消可随时到达并唤醒等待；打开失败也必须关闭端口
  requestAckPorts[requestId] = ackReceivePort.sendPort;

  final buf = Uint8List(blockSize);
  final procBuf = Uint8List(blockSize);
  RandomAccessFile? encFile;

  try {
    encFile = await File(encPath).open(mode: FileMode.read);

    int currentPos = rangeStart;
    int remaining = contentLength;

    StreamCipher? cipher;
    int cipherPos = -1;
    int lastFilePos = -1;

    int sentSinceLastAck = 0;
    bool isFirstChunk = true;
    bool ackPortSent = false;

    while (remaining > 0) {
      if (isCancelled()) {
        replyPort.send({IsolateProtocol.type: IsolateProtocol.cancelled});
        return;
      }

      // 512KB 缓存块对齐：块内偏移决定补齐到下一块边界的 uncached 字节数
      final blockStart = (currentPos ~/ blockSize) * blockSize;
      final blockOffset = currentPos - blockStart;
      // CTR 密码器按 16 字节对齐；blockStart 为 512KB 倍数，天然 16 字节对齐
      final alignedStart = blockStart;
      final skipBytes = blockOffset;
      // 首块：最多 64KB 且不跨 512KB 块边界（快速起播、不缓存）；
      // 后续非对齐部分：补到当前块边界（uncached）或剩余长度；
      // 对齐后：按整块 512KB 前进（完整块才可缓存）。
      final boundaryRemain = blockSize - blockOffset;
      final chunkLimit = isFirstChunk
          ? (streamingFirstChunkSize < boundaryRemain
              ? streamingFirstChunkSize
              : boundaryRemain)
          : boundaryRemain;
      final chunkLen = remaining < chunkLimit ? remaining : chunkLimit;
      // skipBytes + chunkLen <= blockSize，保证单次读取不超过 512KB 缓冲区
      final readLen = skipBytes + chunkLen;

      // cipher 复用：连续块位置无需重建
      if (cipher == null || cipherPos != alignedStart) {
        final counterOffset = alignedStart ~/ aesBlockSize;
        final adjustedIv = CryptoUtils.incrementCounter(iv, counterOffset);
        cipher = CryptoUtils.createCtrCipher(key, adjustedIv);
      }

      // v3 固定 4096 字节头；明文偏移 N 对应密文文件偏移 4096 + N
      final cipherFileOffset = headerSize + alignedStart;
      if (cipherFileOffset != lastFilePos) {
        await encFile.setPosition(cipherFileOffset);
      }

      // 以实际读到字节数为准；短读/EOF 绝不以零填充补齐
      final bytesRead = await _readIntoExactly(encFile, buf, readLen);
      if (bytesRead < readLen) {
        final detail = bytesRead <= 0
            ? '文件提前结束，剩余 $remaining 字节未解密（文件可能已损坏）'
            : '解密数据不足（文件可能已截断）：期望 $readLen 字节，实际 $bytesRead 字节';
        replyPort.send({
          IsolateProtocol.type: IsolateProtocol.error,
          IsolateProtocol.message: detail,
        });
        return;
      }

      cipher.processBytes(buf, 0, bytesRead, procBuf, 0);
      cipherPos = alignedStart + bytesRead;
      lastFilePos = cipherFileOffset + bytesRead;

      // 输出当前请求位置起的有效明文（跳过对齐用前缀）
      final outputData = procBuf.sublist(skipBytes, skipBytes + chunkLen);
      final blockIndex = blockStart ~/ blockSize;
      // 仅「非首块 + 块对齐 + 完整 512KB 且读到全部字节」才标记整块缓存
      final isFullBlock = !isFirstChunk &&
          blockOffset == 0 &&
          chunkLen == blockSize &&
          bytesRead == blockSize;

      final blockMsg = <String, dynamic>{
        IsolateProtocol.type: IsolateProtocol.block,
        IsolateProtocol.data: outputData,
        IsolateProtocol.blockIndex: blockIndex,
        IsolateProtocol.isFullBlock: isFullBlock,
      };

      // 第一块附带 ackPort，主线程缓存后复用
      if (!ackPortSent) {
        blockMsg[IsolateProtocol.ackPort] = ackReceivePort.sendPort;
        ackPortSent = true;
      }

      replyPort.send(blockMsg);
      sentSinceLastAck++;

      // 精确窗口信用：每窗口块全部发出后等待主线程一次 ack（或取消唤醒）
      if (sentSinceLastAck >= ackWindowSize) {
        final creditGranted = await _awaitWindowCredit(ackIterator);
        if (!creditGranted) {
          replyPort.send({IsolateProtocol.type: IsolateProtocol.cancelled});
          return;
        }
        sentSinceLastAck = 0;
      }

      remaining -= chunkLen;
      currentPos += chunkLen;
      isFirstChunk = false;
    }

    replyPort.send({IsolateProtocol.type: IsolateProtocol.done});
  } catch (e) {
    // 打开失败/读取异常等：上报 error（finally 会关闭 ack 端口）
    replyPort.send({
      IsolateProtocol.type: IsolateProtocol.error,
      IsolateProtocol.message: e.toString(),
    });
  } finally {
    if (encFile != null) {
      try {
        await encFile.close();
      } catch (_) {
        // 关闭失败不覆盖原始错误
      }
    }
    await ackIterator.cancel();
    ackReceivePort.close();
  }
}

/// 读满 [length] 字节（允许底层短读循环补齐）；返回实际读取字节数
///
/// 只在遇到 EOF（readInto 返回 0）时提前返回，由调用方判定为截断并报错。
Future<int> _readIntoExactly(
  RandomAccessFile file,
  Uint8List buffer,
  int length,
) async {
  int total = 0;
  while (total < length) {
    // RandomAccessFile.readInto 的第三参是 end 边界（不是长度），固定读满 [0, length)
    final n = await file.readInto(buffer, total, length);
    if (n <= 0) {
      break;
    }
    total += n;
  }
  return total;
}

/// 等待窗口信用：返回 true 表示收到 ack 信用；false 表示取消唤醒或端口关闭
Future<bool> _awaitWindowCredit(StreamIterator ackIterator) async {
  final hasEvent = await ackIterator.moveNext();
  if (!hasEvent) {
    return false;
  }
  final signal = ackIterator.current;
  // 取消唤醒与 ack 信用是不同消息值；只有 ack 才恢复解密
  if (signal == IsolateProtocol.cancelAck) {
    return false;
  }
  return signal == IsolateProtocol.ack;
}
