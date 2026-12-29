// lib/services/streaming/remote_crypto_range_source.dart — 远端 S3 Range 拉密文 + 对齐块缓存/顺序预读 + Isolate CTR 解密

import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import '../../config/cloud.dart';
import '../../config/crypto.dart';
import '../crypto_accelerator.dart';
import 'ctr_decrypt_worker.dart';

/// 远端加密视频的流式解密来源
///
/// - 按 1MB 明文对齐块向 S3 拉取密文（`GET Range`），块内解密后按 LRU 缓存
/// - 同一块并发请求单飞；读完一块后顺序预读下一块，降低代理小块读取的网络次数
/// - AES-CTR 解密在常驻 Isolate 中执行，避免阻塞 UI
class RemoteCryptoRangeSource implements CryptoRangeSource {
  RemoteCryptoRangeSource({
    required Future<Uint8List> Function(int start, int end) fetchCipherRange,
    required this.encryptedFileSize,
    required this.plaintextSize,
    int blockBytes = CloudConfig.remoteRangeBlockBytes,
    int cacheBytes = CloudConfig.remoteRangeCacheBytes,
    int prefetchBlocks = CloudConfig.remoteRangePrefetchBlocks,
    CtrDecryptWorker? worker,
  })  : _fetchCipherRange = fetchCipherRange,
        _blockBytes = blockBytes,
        _cacheBytes = cacheBytes,
        _prefetchBlocks = prefetchBlocks < 0 ? 0 : prefetchBlocks,
        _worker = worker ?? CtrDecryptWorker(),
        _ownsWorker = worker == null {
    if (blockBytes <= 0 || blockBytes % aesBlockSize != 0) {
      throw ArgumentError('块大小必须为正且 16 字节对齐');
    }
    if (encryptedFileSize < headerSize ||
        encryptedFileSize != headerSize + plaintextSize) {
      throw ArgumentError('加密文件大小与明文大小不匹配');
    }
  }

  final Future<Uint8List> Function(int start, int end) _fetchCipherRange;
  final int encryptedFileSize;
  final int plaintextSize;
  final int _blockBytes;
  final int _cacheBytes;
  final int _prefetchBlocks;
  final CtrDecryptWorker _worker;
  final bool _ownsWorker;

  final LinkedHashMap<int, Uint8List> _cache = LinkedHashMap<int, Uint8List>();
  final Map<int, Future<Uint8List>> _inflight = <int, Future<Uint8List>>{};
  int _cachedBytes = 0;
  bool _disposed = false;

  int get _blockCount => (plaintextSize + _blockBytes - 1) ~/ _blockBytes;

  @override
  Future<Uint8List> readRange({
    required String encPath,
    required Uint8List key,
    required Uint8List iv,
    required int plaintextOffset,
    required int length,
  }) async {
    if (_disposed) {
      throw StateError('RemoteCryptoRangeSource 已释放');
    }
    if (plaintextOffset < 0 || length < 0) {
      throw ArgumentError('明文偏移与长度必须为非负数');
    }
    if (length == 0) {
      return Uint8List(0);
    }
    if (plaintextOffset + length > plaintextSize) {
      throw RangeError.range(
        plaintextOffset + length,
        0,
        plaintextSize,
        'plaintextOffset + length',
      );
    }
    final firstBlock = plaintextOffset ~/ _blockBytes;
    final lastBlock = (plaintextOffset + length - 1) ~/ _blockBytes;
    final output = BytesBuilder(copy: false);
    for (var index = firstBlock; index <= lastBlock; index++) {
      final block = await _getBlock(index, key, iv);
      final blockStart = index * _blockBytes;
      final from =
          (plaintextOffset > blockStart ? plaintextOffset : blockStart) -
              blockStart;
      final to = ((plaintextOffset + length) < blockStart + block.length
              ? (plaintextOffset + length)
              : blockStart + block.length) -
          blockStart;
      output.add(Uint8List.sublistView(block, from, to));
    }
    _schedulePrefetch(lastBlock + 1, key, iv);
    return output.takeBytes();
  }

  Future<Uint8List> _getBlock(int index, Uint8List key, Uint8List iv) {
    if (_disposed) {
      throw StateError('RemoteCryptoRangeSource 已释放');
    }
    if (index < 0 || index >= _blockCount) {
      throw RangeError.range(index, 0, _blockCount - 1, 'blockIndex');
    }
    final cached = _cache.remove(index);
    if (cached != null) {
      _cache[index] = cached;
      return Future<Uint8List>.value(cached);
    }
    final existing = _inflight[index];
    if (existing != null) {
      return existing;
    }
    final future = _loadBlock(index, key, iv);
    _inflight[index] = future;
    future.whenComplete(() {
      if (identical(_inflight[index], future)) {
        _inflight.remove(index);
      }
    }).ignore();
    return future;
  }

  Future<Uint8List> _loadBlock(int index, Uint8List key, Uint8List iv) async {
    final blockStart = index * _blockBytes;
    final blockLength = (blockStart + _blockBytes <= plaintextSize)
        ? _blockBytes
        : plaintextSize - blockStart;
    final cipherStart = headerSize + blockStart;
    final cipherEnd = cipherStart + blockLength - 1;
    final ciphertext = await _fetchCipherRange(cipherStart, cipherEnd);
    if (_disposed) {
      throw StateError('RemoteCryptoRangeSource 已释放');
    }
    if (ciphertext.length != blockLength) {
      throw StateError(
        '远端密文块长度不符（块 $index：期望 $blockLength，实际 ${ciphertext.length}）',
      );
    }
    final plaintext = await _worker.decrypt(
      ciphertext: ciphertext,
      key: key,
      iv: iv,
      plaintextOffset: blockStart,
    );
    if (_disposed) {
      throw StateError('RemoteCryptoRangeSource 已释放');
    }
    if (plaintext.length != blockLength) {
      throw StateError(
        '远端解密块长度不符（块 $index：期望 $blockLength，实际 ${plaintext.length}）',
      );
    }
    _cachePut(index, plaintext);
    return plaintext;
  }

  void _cachePut(int index, Uint8List block) {
    if (_cacheBytes <= 0) {
      return;
    }
    final old = _cache.remove(index);
    if (old != null) {
      _cachedBytes -= old.length;
    }
    _cache[index] = block;
    _cachedBytes += block.length;
    while (_cachedBytes > _cacheBytes && _cache.length > 1) {
      final keys = _cache.keys.toList(growable: false);
      final victim = keys.firstWhere(
        (key) => key != index,
        orElse: () => keys.first,
      );
      final removed = _cache.remove(victim);
      if (removed != null) {
        _cachedBytes -= removed.length;
      }
    }
  }

  void _schedulePrefetch(int nextIndex, Uint8List key, Uint8List iv) {
    if (_disposed || _prefetchBlocks <= 0) {
      return;
    }
    for (var offset = 0; offset < _prefetchBlocks; offset++) {
      final index = nextIndex + offset;
      if (index >= _blockCount) {
        break;
      }
      if (_cache.containsKey(index) || _inflight.containsKey(index)) {
        continue;
      }
      // 预读失败不影响当前读取，稍后真正请求该块时会重新加载
      _getBlock(index, key, iv).catchError((Object _) => Uint8List(0)).ignore();
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _cache.clear();
    _cachedBytes = 0;
    _inflight.clear();
    if (_ownsWorker) {
      _worker.dispose();
    }
  }
}
