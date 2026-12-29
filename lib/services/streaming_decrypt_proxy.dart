// lib/services/streaming_decrypt_proxy.dart — 本地 HTTP 流式解密代理（Range 按需解密，worker 会话与协议工具见 streaming/ 子目录）

import 'dart:io';

import 'package:flutter/foundation.dart';

import '../config/playback.dart';
import 'crypto_service.dart';
import 'streaming/proxy_protocol.dart';
import 'streaming/streaming_worker_session.dart';

/// 本地 HTTP 代理服务器，实现按需流式解密播放。
///
/// 利用 AES-256-CTR 的随机访问特性和原生播放器的 HTTP Range 请求支持，
/// 替代传统的"全量解密→文件播放"模式，实现秒级起播。
///
/// 工作原理：
/// 1. 读取 .enc 文件头获取 IV/Salt，派生密钥
/// 2. 启动 HttpServer 监听 127.0.0.1:{随机端口}
/// 3. 播放器发送 Range 请求 → 协议工具解析区间，worker 会话解密返回
/// 4. 仅解密请求区间的数据，512KB 块流式返回
/// 5. 内存 LRU 块缓存加速 seek 回退和重复请求（见 [StreamingWorkerSession]）
///
/// 并发安全：每个请求独立打开加密文件句柄。
class StreamingDecryptProxy {
  HttpServer? _server;

  late int _decryptedSize;
  late String _contentType;

  int? _port;
  bool _stopped = false;
  Future<void>? _stopFuture;

  /// 长驻解密 worker 会话（Isolate 生命周期 + 流控 + LRU 块缓存）
  final StreamingWorkerSession _session = StreamingWorkerSession();

  /// 供测试检查 worker 会话（块缓存 / ack 计数）
  @visibleForTesting
  StreamingWorkerSession get workerSession => _session;

  /// 实际监听端口（启动后非空）
  @visibleForTesting
  int? get port => _port;

  /// 启动代理服务器（端口通过 [proxyUrl] 获取）。
  Future<void> start(String encPath) async {
    // 1. 读取加密文件元信息
    final fileInfo = await CryptoService.getEncryptedFileInfo(encPath);
    _decryptedSize = fileInfo.decryptedSize;

    // 2. 读取 v3 文件头记录的媒体扩展名来决定 Content-Type（不从磁盘名推断）
    _contentType = contentTypeForMediaExtension(fileInfo.mediaExtension);

    // 3. 启动 HTTP 服务器
    final server = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0, // 系统分配端口
    );
    server.autoCompress = false; // 本地回环不需要压缩，减少 CPU 开销

    // 4. spawn 长驻解密 worker Isolate 并初始化（key/iv/encPath 只传一次）
    //    失败时关闭服务器并释放会话，不留半启动代理
    try {
      await _session.start(
        key: fileInfo.key,
        iv: fileInfo.iv,
        encPath: encPath,
      );
    } catch (e) {
      _session.release();
      try {
        await server.close(force: true);
      } catch (_) {
        // 服务器可能绑定后立即失败，忽略关闭异常
      }
      rethrow;
    }
    _server = server;
    _port = server.port;
    _stopped = false;
    _stopFuture = null;

    debugPrint('[SnPlayer] StreamingDecryptProxy: 启动于 '
        'http://127.0.0.1:$_port, 解密大小=${_decryptedSize}B '
        '(${(_decryptedSize / 1024 / 1024).toStringAsFixed(1)}MB), '
        'Content-Type=$_contentType');

    debugPrint('[SnPlayer] StreamingDecryptProxy: 解密 worker Isolate 已启动');

    // 5. 开始监听请求
    _serveRequests();
  }

  /// 获取代理 URL（供 VideoPlayerController.networkUrl 使用）
  String get proxyUrl => 'http://127.0.0.1:$_port$streamingProxyPath';

  /// 停止代理，释放所有资源
  ///
  /// 幂等：重复调用共享同一次停止过程；即使服务器关闭异常也必定释放 worker。
  Future<void> stop() {
    final existing = _stopFuture;
    if (existing != null) {
      return existing;
    }
    _session.markStopped();
    final future = _doStop();
    _stopFuture = future;
    return future;
  }

  Future<void> _doStop() async {
    _stopped = true;
    debugPrint('[SnPlayer] StreamingDecryptProxy: 停止中...');
    try {
      await _server?.close(force: true);
    } catch (e) {
      debugPrint('[SnPlayer] StreamingDecryptProxy: 关闭服务器异常: $e');
    } finally {
      _server = null;
      _session.release();
    }
    debugPrint('[SnPlayer] StreamingDecryptProxy: 已停止');
  }

  // ═══════════════════════════════════════════════════════════
  // 请求处理
  // ═══════════════════════════════════════════════════════════

  void _serveRequests() {
    final server = _server;
    if (server == null) {
      return;
    }
    server.listen((request) {
      _handleRequest(request).catchError((e) async {
        debugPrint('[SnPlayer] StreamingDecryptProxy: 请求处理异常: $e');
        try {
          request.response.statusCode = HttpStatus.internalServerError;
        } catch (_) {}
        await closeResponseQuietly(request.response);
      });
    });
  }

  Future<void> _handleRequest(HttpRequest request) async {
    if (_stopped || _session.isStopped) {
      request.response.statusCode = HttpStatus.serviceUnavailable;
      await closeResponseQuietly(request.response);
      return;
    }

    if (request.uri.path != streamingProxyPath) {
      request.response.statusCode = HttpStatus.notFound;
      await closeResponseQuietly(request.response);
      return;
    }

    // 处理 HEAD 请求（播放器探测）
    if (request.method == 'HEAD') {
      writeCommonProxyHeaders(request.response, _contentType);
      request.response.headers.contentLength = _decryptedSize;
      request.response.statusCode = HttpStatus.ok;
      await closeResponseQuietly(request.response);
      return;
    }

    if (request.method != 'GET') {
      request.response.statusCode = HttpStatus.methodNotAllowed;
      await closeResponseQuietly(request.response);
      return;
    }

    // 解析 Range 请求
    final rangeHeader = request.headers.value('range');
    int rangeStart = 0;
    int rangeEnd = _decryptedSize - 1;
    bool hasValidRange = false;

    if (rangeHeader != null) {
      final parsed = parseProxyRange(rangeHeader, _decryptedSize);
      if (parsed != null) {
        rangeStart = parsed.start;
        rangeEnd = parsed.end;
        hasValidRange = true;
      }
    }

    final contentLength = rangeEnd - rangeStart + 1;
    final isPartial = hasValidRange;

    writeCommonProxyHeaders(request.response, _contentType);
    request.response.headers.contentLength = contentLength;

    if (isPartial) {
      request.response.statusCode = HttpStatus.partialContent;
      request.response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $rangeStart-$rangeEnd/$_decryptedSize',
      );
    } else {
      request.response.statusCode = HttpStatus.ok;
    }

    // 立即刷新模式：每块数据写入后直接发送，不等待缓冲区满
    // 确保 seek 远距离时数据快速到达播放器解码器
    request.response.bufferOutput = false;

    try {
      final fullyWritten = await _session.decryptAndStream(
        request.response,
        rangeStart,
        contentLength,
      );
      if (fullyWritten) {
        await request.response.close();
      } else {
        // 提前终止（seek/取消/连接断开）：contentLength 头已发送但实际写入不足，
        // close() 会抛 HttpException。用 detachSocket + destroy 重置 TCP 连接，
        // 让播放器明确收到连接中断信号并发起新 Range 请求。
        try {
          final socket = await request.response.detachSocket();
          socket.destroy();
        } catch (_) {
          await closeResponseQuietly(request.response);
        }
      }
    } catch (e) {
      debugPrint('[SnPlayer] StreamingDecryptProxy: 请求处理异常: $e');
      await closeResponseQuietly(request.response);
    }
  }
}
