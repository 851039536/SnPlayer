// lib/services/streaming/streaming_block_cache.dart — 流式解密内存块 LRU 缓存（仅缓存 512KB 对齐整块）

import 'dart:typed_data';

import '../../config/playback.dart';

/// 流式解密内存块缓存（LRU）
///
/// 上限 [streamingMaxCacheBlocks] 块 = 64MB；仅缓存整块，避免索引错位导致
/// 解码器拿到错位数据。命中时把条目移到末尾，满时淘汰最久未访问的块。
class StreamingBlockCache {
  final Map<int, Uint8List> _cache = {};

  /// 当前缓存的块数量
  int get length => _cache.length;

  /// 是否缓存了指定块索引（不刷新 LRU 顺序）
  bool containsKey(int blockIndex) => _cache.containsKey(blockIndex);

  /// 读取指定块；命中会刷新最近使用顺序
  Uint8List? get(int blockIndex) {
    final data = _cache.remove(blockIndex);
    if (data != null) {
      _cache[blockIndex] = data; // 重新插入到末尾（LRU）
    }
    return data;
  }

  /// 写入整块数据；超上限时淘汰最久未访问的块
  ///
  /// 覆盖已存在的块索引时只更新该条目并移到末尾，不会误淘汰其他块。
  void put(int blockIndex, Uint8List data) {
    if (_cache.containsKey(blockIndex)) {
      _cache.remove(blockIndex);
    } else if (_cache.length >= streamingMaxCacheBlocks) {
      _cache.remove(_cache.keys.first);
    }
    _cache[blockIndex] = data;
  }

  /// 清空全部缓存块
  void clear() {
    _cache.clear();
  }
}
