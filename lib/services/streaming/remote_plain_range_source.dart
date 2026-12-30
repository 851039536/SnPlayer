// lib/services/streaming/remote_plain_range_source.dart — 远端普通视频 S3 Range 拉取 + 对齐块缓存/顺序预读（不落盘）

import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import '../../config/cloud.dart';
import '../crypto_accelerator.dart';

/// 远端普通（未加密）视频的流式区间来源
///
/// - 按块向 S3 拉取明文区间（`GET Range`），按 LRU 缓存
/// - 同一块并发请求单飞；读完一块后顺序预读下一块
/// - 忽略 [readRange] 的 key/iv（明文无需解密）
class RemotePlainRangeSource implements CryptoRangeSource {
  RemotePlainRangeSource({
    required Future<Uint8List> Function(int start, int end) fetchRange,
    required this.totalSize,
    int blockBytes = CloudConfig.remoteRangeBlockBytes,
    int cacheBytes = CloudConfig.remoteRangeCacheBytes,
    int prefetchBlocks = CloudConfig.remoteRangePrefetchBlocks,
  })  : _fetchRange = fetchRange,
        _blockBytes = blockBytes,
        _cacheBytes = cacheBytes,
        _prefetchBlocks = prefetchBlocks < 0 ? 0 : prefetchBlocks {
    if (blockBytes <= 0) {
      throw ArgumentError('块大小必须为正');
    }
    if (totalSize < 0) {
      throw ArgumentError('对象大小必须为非负数');
    }
  }

  final Future<Uint8List> Function(int start, int end) _fetchRange;
  final int totalSize;
  final int _blockBytes;
  final int _cacheBytes;
  final int _prefetchBlocks;

  final LinkedHashMap<int, Uint8List> _cache = LinkedHashMap<int, Uint8List>();
  final Map<int, Future<Uint8List>> _inflight = <int, Future<Uint8List>>{};
  int _cachedBytes = 0;
  bool _disposed = false;

  int get _blockCount => (totalSize + _blockBytes - 1) ~/ _blockBytes;

  @override
  Future<Uint8List> readRange({
    required String encPath,
    required Uint8List key,
    required Uint8List iv,
    required int plaintextOffset,
    required int length,
  }) async {
    if (_disposed) {
      throw StateError('RemotePlainRangeSource 已释放');
    }
    if (plaintextOffset < 0 || length < 0) {
      throw ArgumentError('偏移与长度必须为非负数');
    }
    if (length == 0) {
      return Uint8List(0);
    }
    if (plaintextOffset + length > totalSize) {
      throw RangeError.range(
        plaintextOffset + length,
        0,
        totalSize,
        'plaintextOffset + length',
      );
    }
    final firstBlock = plaintextOffset ~/ _blockBytes;
    final lastBlock = (plaintextOffset + length - 1) ~/ _blockBytes;
    final output = BytesBuilder(copy: false);
    for (var index = firstBlock; index <= lastBlock; index++) {
      final block = await _getBlock(index);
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
    _schedulePrefetch(lastBlock + 1);
    return output.takeBytes();
  }

  Future<Uint8List> _getBlock(int index) {
    if (_disposed) {
      throw StateError('RemotePlainRangeSource 已释放');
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
    final future = _loadBlock(index);
    _inflight[index] = future;
    future.whenComplete(() {
      if (identical(_inflight[index], future)) {
        _inflight.remove(index);
      }
    }).ignore();
    return future;
  }

  Future<Uint8List> _loadBlock(int index) async {
    final blockStart = index * _blockBytes;
    final blockLength =
        (blockStart + _blockBytes <= totalSize) ? _blockBytes : totalSize - blockStart;
    final data = await _fetchRange(blockStart, blockStart + blockLength - 1);
    if (_disposed) {
      throw StateError('RemotePlainRangeSource 已释放');
    }
    if (data.length != blockLength) {
      throw StateError(
        '远端数据块长度不符（块 $index：期望 $blockLength，实际 ${data.length}）',
      );
    }
    _cachePut(index, data);
    return data;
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

  void _schedulePrefetch(int nextIndex) {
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
      _getBlock(index).catchError((Object _) => Uint8List(0)).ignore();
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
  }
}
