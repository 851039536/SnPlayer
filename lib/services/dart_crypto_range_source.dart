// lib/services/dart_crypto_range_source.dart — 流式播放的 Dart 兜底区间读取（长驻 Isolate，按请求逐块回复）

import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import '../config/crypto.dart';
import '../utils/crypto_utils.dart';
import 'crypto_accelerator.dart';

/// 用 PointyCastle 在长驻 Isolate 中按明文偏移解密一段数据
///
/// 仅在原生 AES-CTR 不可用时使用：主线程拉一块、worker 解一块，无 ack 窗口、
/// 无块缓存；请求在 worker 内串行处理，靠调用方不继续拉取实现背压。
class DartCryptoRangeSource implements CryptoRangeSource {
  SendPort? _workerPort;
  ReceivePort? _replyPort;
  Future<void>? _starting;
  Isolate? _isolate;
  int _nextId = 0;
  bool _disposed = false;
  final Map<int, Completer<Uint8List>> _pending =
      <int, Completer<Uint8List>>{};

  static const Duration _requestTimeout = Duration(seconds: 30);

  @override
  Future<Uint8List> readRange({
    required String encPath,
    required Uint8List key,
    required Uint8List iv,
    required int plaintextOffset,
    required int length,
  }) async {
    if (_disposed) {
      throw StateError('DartCryptoRangeSource 已释放');
    }
    if (plaintextOffset < 0 || length < 0) {
      throw ArgumentError('明文偏移与长度必须为非负数');
    }
    if (length == 0) {
      return Uint8List(0);
    }
    await _ensureStarted();
    final workerPort = _workerPort;
    if (workerPort == null) {
      throw StateError('Dart 区间解密 worker 未启动');
    }
    final id = ++_nextId;
    final completer = Completer<Uint8List>();
    _pending[id] = completer;
    workerPort.send(<String, dynamic>{
      'id': id,
      'encPath': encPath,
      'key': key,
      'iv': iv,
      'plaintextOffset': plaintextOffset,
      'length': length,
    });
    try {
      return await completer.future.timeout(_requestTimeout);
    } on TimeoutException {
      _pending.remove(id);
      throw TimeoutException('Dart 区间解密超时');
    }
  }

  Future<void> _ensureStarted() {
    if (_workerPort != null) {
      return Future<void>.value();
    }
    return _starting ??= _start().whenComplete(() => _starting = null);
  }

  Future<void> _start() async {
    final bootPort = ReceivePort();
    Isolate? isolate;
    try {
      isolate = await Isolate.spawn<SendPort>(
        dartRangeWorkerEntry,
        bootPort.sendPort,
        debugName: 'SnPlayerDartRangeWorker',
      );
      final workerPort = await bootPort.first as SendPort;
      final replyPort = ReceivePort();
      replyPort.listen(_onReply);
      workerPort.send(<String, dynamic>{
        'type': 'init',
        'replyPort': replyPort.sendPort,
      });
      _isolate = isolate;
      _workerPort = workerPort;
      _replyPort = replyPort;
    } catch (e) {
      isolate?.kill(priority: Isolate.immediate);
      rethrow;
    } finally {
      bootPort.close();
    }
  }

  void _onReply(dynamic message) {
    if (message is! Map) {
      return;
    }
    final id = message['id'];
    if (id is! int) {
      return;
    }
    final completer = _pending.remove(id);
    if (completer == null || completer.isCompleted) {
      return;
    }
    final error = message['error'];
    if (error is String) {
      completer.completeError(StateError(error));
      return;
    }
    final data = message['data'];
    if (data is Uint8List) {
      completer.complete(data);
    } else if (data is List<int>) {
      completer.complete(Uint8List.fromList(data));
    } else {
      completer.completeError(StateError('区间解密返回无效数据'));
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _workerPort = null;
    _replyPort?.close();
    _replyPort = null;
    final error = StateError('DartCryptoRangeSource 已释放');
    for (final completer in _pending.values) {
      if (!completer.isCompleted) {
        completer.completeError(error);
      }
    }
    _pending.clear();
  }
}

/// 长驻 worker 入口：串行处理请求，每个请求独立定位、解密并回复
void dartRangeWorkerEntry(SendPort bootPort) {
  final commandPort = ReceivePort();
  bootPort.send(commandPort.sendPort);
  SendPort? replyPort;
  var busy = Future<void>.value();
  commandPort.listen((message) {
    if (message is! Map) {
      return;
    }
    if (message['type'] == 'init') {
      final port = message['replyPort'];
      if (port is SendPort) {
        replyPort = port;
      }
      return;
    }
    final reply = replyPort;
    if (reply == null) {
      return;
    }
    final event = message.cast<String, dynamic>();
    busy = busy.then((_) => _handleRangeRequest(event, reply));
  });
}

Future<void> _handleRangeRequest(Map<String, dynamic> message, SendPort reply) async {
  final id = message['id'];
  try {
    final encPath = message['encPath'] as String;
    final key = message['key'] as Uint8List;
    final iv = message['iv'] as Uint8List;
    final plaintextOffset = message['plaintextOffset'] as int;
    final length = message['length'] as int;
    final aligned = CryptoUtils.alignDown(plaintextOffset);
    final skip = plaintextOffset - aligned;
    final total = skip + length;
    final raw = ByteData(total);
    final bytes = raw.buffer.asUint8List();
    final raf = await File(encPath).open(mode: FileMode.read);
    try {
      await raf.setPosition(headerSize + aligned);
      final read = await raf.readInto(bytes, 0, total);
      if (read != total) {
        throw StateError('区间解密读取不足：期望 $total 字节，实际 $read 字节');
      }
    } finally {
      await raf.close();
    }
    final counter = CryptoUtils.incrementCounter(iv, aligned ~/ aesBlockSize);
    final cipher = CryptoUtils.createCtrCipher(key, counter);
    final plain = Uint8List(total);
    cipher.processBytes(bytes, 0, total, plain, 0);
    final output = skip == 0 ? plain : Uint8List.sublistView(plain, skip);
    reply.send(<String, dynamic>{'id': id, 'data': output});
  } catch (e) {
    reply.send(<String, dynamic>{'id': id, 'error': e.toString()});
  }
}
