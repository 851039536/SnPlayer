// lib/services/streaming/ctr_decrypt_worker.dart — 长驻 Isolate AES-CTR 区间解密器（本地/远端流式来源共用）

import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import '../../config/crypto.dart';
import '../../utils/crypto_utils.dart';

/// 长驻 Isolate 区间解密器
///
/// 调用方传入从对齐偏移开始的密文字节，worker 解密并返回从 [plaintextOffset]
/// 开始的明文字节。请求在 worker 内串行执行，避免并发修改计数器状态。
class CtrDecryptWorker {
  SendPort? _workerPort;
  ReceivePort? _replyPort;
  Future<void>? _starting;
  Isolate? _isolate;
  int _nextId = 0;
  bool _disposed = false;
  final Map<int, Completer<Uint8List>> _pending = <int, Completer<Uint8List>>{};

  static const Duration _requestTimeout = Duration(seconds: 30);

  /// 解密一段密文
  ///
  /// [ciphertext] 必须从 `alignDown(plaintextOffset)` 对应的密文位置开始；
  /// 返回结果从 [plaintextOffset] 开始，长度 = `ciphertext.length - skip`。
  Future<Uint8List> decrypt({
    required Uint8List ciphertext,
    required Uint8List key,
    required Uint8List iv,
    required int plaintextOffset,
  }) async {
    if (_disposed) {
      throw StateError('CTR 解密 worker 已释放');
    }
    if (plaintextOffset < 0) {
      throw ArgumentError('明文偏移必须为非负数');
    }
    if (ciphertext.isEmpty) {
      return Uint8List(0);
    }
    await _ensureStarted();
    final workerPort = _workerPort;
    if (workerPort == null) {
      throw StateError('CTR 解密 worker 未启动');
    }
    final id = ++_nextId;
    final completer = Completer<Uint8List>();
    _pending[id] = completer;
    workerPort.send(<String, dynamic>{
      'id': id,
      'ciphertext': ciphertext,
      'key': key,
      'iv': iv,
      'plaintextOffset': plaintextOffset,
    });
    try {
      return await completer.future.timeout(_requestTimeout);
    } on TimeoutException {
      _pending.remove(id);
      throw TimeoutException('CTR 区间解密超时');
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
        ctrDecryptWorkerEntry,
        bootPort.sendPort,
        debugName: 'SnPlayerCtrDecryptWorker',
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
    } catch (_) {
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
      completer.completeError(StateError('CTR 区间解密返回无效数据'));
    }
  }

  /// 释放 worker 与所有待回复请求
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _workerPort = null;
    _replyPort?.close();
    _replyPort = null;
    final error = StateError('CTR 解密 worker 已释放');
    for (final completer in _pending.values) {
      if (!completer.isCompleted) {
        completer.completeError(error);
      }
    }
    _pending.clear();
  }
}

/// worker 入口：串行处理解密请求
void ctrDecryptWorkerEntry(SendPort bootPort) {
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
    busy = busy.then((_) => _handleDecrypt(event, reply));
  });
}

Future<void> _handleDecrypt(
  Map<String, dynamic> message,
  SendPort reply,
) async {
  final id = message['id'];
  try {
    final ciphertext = message['ciphertext'] as Uint8List;
    final key = message['key'] as Uint8List;
    final iv = message['iv'] as Uint8List;
    final plaintextOffset = message['plaintextOffset'] as int;
    final aligned = CryptoUtils.alignDown(plaintextOffset);
    final skip = plaintextOffset - aligned;
    if (skip > ciphertext.length) {
      throw StateError('密文长度不足（skip=$skip, ciphertext=${ciphertext.length}）');
    }
    final counter = CryptoUtils.incrementCounter(iv, aligned ~/ aesBlockSize);
    final cipher = CryptoUtils.createCtrCipher(key, counter);
    final plain = Uint8List(ciphertext.length);
    cipher.processBytes(ciphertext, 0, ciphertext.length, plain, 0);
    final output = skip == 0 ? plain : Uint8List.sublistView(plain, skip);
    reply.send(<String, dynamic>{'id': id, 'data': output});
  } catch (e) {
    reply.send(<String, dynamic>{'id': id, 'error': e.toString()});
  }
}
