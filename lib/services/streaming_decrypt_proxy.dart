// lib/services/streaming_decrypt_proxy.dart — 本地 HTTP 流式解密代理（按 Range 拉取区间解密，逐块写响应）

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../config/playback.dart';
import 'crypto_accelerator.dart';
import 'crypto_accelerator_resolver.dart';
import 'crypto_service.dart';
import 'dart_crypto_range_source.dart';
import 'streaming/proxy_protocol.dart';

/// 本地 HTTP 代理服务器，实现按需流式解密播放。
///
/// 每个 Range 请求独立按“首块 64KB、后续 256KB”向解密来源拉取明文：
/// 拉一块 → 写一块并 flush → 再拉下一块，靠拉取形成背压；没有 Worker 推块、
/// ack 窗口、请求 ID 或内存块缓存。客户端断开或 seek 后，下一次写入失败即停止
/// 拉取，并用 TCP RST 明确通知播放器重新发起 Range 请求。
class StreamingDecryptProxy {
  StreamingDecryptProxy({CryptoRangeSource? rangeSource})
      : _injectedSource = rangeSource;

  final CryptoRangeSource? _injectedSource;

  HttpServer? _server;
  CryptoRangeSource? _source;
  late int _decryptedSize;
  late String _contentType;
  late String _encPath;
  late Uint8List _key;
  late Uint8List _iv;

  int? _port;
  bool _stopped = false;
  Future<void>? _stopFuture;

  /// 实际监听端口（启动后非空）
  @visibleForTesting
  int? get port => _port;

  /// 启动代理服务器（端口通过 [proxyUrl] 获取）
  Future<void> start(String encPath) async {
    final fileInfo = await CryptoService.getEncryptedFileInfo(encPath);
    await startFromInfo(fileInfo, sourceId: encPath);
  }

  /// 用已解析的加密信息启动代理（远端播放无需本地文件）
  ///
  /// [sourceId] 会原样传给 [CryptoRangeSource.readRange]；远端来源忽略该值。
  Future<void> startFromInfo(
    EncryptedFileInfo fileInfo, {
    required String sourceId,
  }) async {
    final source = _injectedSource ??
        await CryptoAcceleratorResolver.resolve() ??
        DartCryptoRangeSource();
    await _startWithSource(
      source: source,
      size: fileInfo.decryptedSize,
      mediaExtension: fileInfo.mediaExtension,
      sourceId: sourceId,
      key: fileInfo.key,
      iv: fileInfo.iv,
    );
  }

  /// 用普通（未加密）视频的明文区间来源启动代理
  ///
  /// 要求通过构造参数注入 [CryptoRangeSource]（如远端普通视频区间源）；
  /// 明文无需密钥，内部 key/iv 为空字节。
  Future<void> startPlain({
    required int size,
    required String mediaExtension,
    required String sourceId,
  }) async {
    final source = _injectedSource;
    if (source == null) {
      throw StateError('普通视频流式代理必须注入明文区间来源');
    }
    await _startWithSource(
      source: source,
      size: size,
      mediaExtension: mediaExtension,
      sourceId: sourceId,
      key: Uint8List(0),
      iv: Uint8List(0),
    );
  }

  Future<void> _startWithSource({
    required CryptoRangeSource source,
    required int size,
    required String mediaExtension,
    required String sourceId,
    required Uint8List key,
    required Uint8List iv,
  }) async {
    final HttpServer server;
    try {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    } catch (_) {
      await source.dispose();
      rethrow;
    }
    server.autoCompress = false;

    _decryptedSize = size;
    _contentType = contentTypeForMediaExtension(mediaExtension);
    _encPath = sourceId;
    _key = key;
    _iv = iv;
    _source = source;
    _server = server;
    _port = server.port;
    _stopped = false;
    _stopFuture = null;

    debugPrint('[SnPlayer] StreamingDecryptProxy: 启动于 '
        'http://127.0.0.1:$_port, 解密大小=${_decryptedSize}B '
        '(${(_decryptedSize / 1024 / 1024).toStringAsFixed(1)}MB), '
        'Content-Type=$_contentType');

    _serveRequests();
  }

  /// 获取代理 URL（供 VideoPlayerController.networkUrl 使用）
  String get proxyUrl => 'http://127.0.0.1:$_port$streamingProxyPath';

  /// 停止代理，释放所有资源
  ///
  /// 幂等：重复调用共享同一次停止过程；即使服务器关闭异常也必定释放解密来源。
  Future<void> stop() {
    final existing = _stopFuture;
    if (existing != null) {
      return existing;
    }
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
      final source = _source;
      _source = null;
      try {
        await source?.dispose();
      } catch (_) {
        // 释放失败不覆盖停止结果
      }
    }
    debugPrint('[SnPlayer] StreamingDecryptProxy: 已停止');
  }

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
    if (_stopped || _source == null) {
      request.response.statusCode = HttpStatus.serviceUnavailable;
      await closeResponseQuietly(request.response);
      return;
    }

    if (request.uri.path != streamingProxyPath) {
      request.response.statusCode = HttpStatus.notFound;
      await closeResponseQuietly(request.response);
      return;
    }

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
    writeCommonProxyHeaders(request.response, _contentType);
    request.response.headers.contentLength = contentLength;

    if (hasValidRange) {
      request.response.statusCode = HttpStatus.partialContent;
      request.response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $rangeStart-$rangeEnd/$_decryptedSize',
      );
    } else {
      request.response.statusCode = HttpStatus.ok;
    }

    // 每块立即发送，避免缓冲等待拖慢起播/seek
    request.response.bufferOutput = false;

    try {
      final fullyWritten =
          await _streamRange(request.response, rangeStart, contentLength);
      if (fullyWritten) {
        await request.response.close();
      } else {
        // 提前终止：contentLength 头已发送但实际写入不足，close() 会抛异常。
        // 用 detachSocket + destroy 重置 TCP，让播放器立刻发起新 Range 请求。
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

  /// 拉取并写出 [contentLength] 字节；完整写完返回 true，取消/失败返回 false
  Future<bool> _streamRange(
    HttpResponse response,
    int rangeStart,
    int contentLength,
  ) async {
    var position = rangeStart;
    var remaining = contentLength;
    var firstChunk = true;

    while (remaining > 0 && !_stopped) {
      final source = _source;
      if (source == null) {
        return false;
      }
      final chunkLimit =
          firstChunk ? streamingFirstChunkBytes : streamingReadChunkBytes;
      final chunkLength = math.min(remaining, chunkLimit);
      final Uint8List data;
      try {
        data = await source.readRange(
          encPath: _encPath,
          key: _key,
          iv: _iv,
          plaintextOffset: position,
          length: chunkLength,
        );
      } catch (e) {
        debugPrint('[SnPlayer] StreamingDecryptProxy: 区间解密失败: $e');
        return false;
      }
      if (_stopped) {
        return false;
      }
      if (data.length != chunkLength) {
        debugPrint('[SnPlayer] StreamingDecryptProxy: 区间长度不符：'
            '期望 $chunkLength，实际 ${data.length}');
        return false;
      }
      try {
        response.add(data);
        await response.flush();
      } catch (_) {
        // 连接已断开（seek/stop），停止拉取
        return false;
      }
      position += chunkLength;
      remaining -= chunkLength;
      firstChunk = false;
    }
    return remaining == 0;
  }
}
