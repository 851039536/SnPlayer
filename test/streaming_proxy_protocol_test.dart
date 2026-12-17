// test/streaming_proxy_protocol_test.dart — 流式解密代理协议单测（MIME 推断/Range 解析/块缓存 LRU 上限）

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/config/playback.dart';
import 'package:sn_player/services/streaming/proxy_protocol.dart';
import 'package:sn_player/services/streaming/streaming_block_cache.dart';

void main() {
  group('guessProxyContentType', () {
    test('按原始文件名扩展名推断 MIME', () {
      expect(guessProxyContentType('/x/电影.mp4_20260101.enc'), 'video/mp4');
      expect(guessProxyContentType('/x/clip_20260101.enc'), 'application/octet-stream');
    });

    test('识别常见容器格式（保留原始扩展名）', () {
      expect(guessProxyContentType('/x/a.mkv_20260101.enc'), 'video/x-matroska');
      expect(guessProxyContentType('/x/a.mov_20260101.enc'), 'video/quicktime');
    });
  });

  group('parseProxyRange', () {
    test('bytes=start-end 返回对应闭区间', () {
      final range = parseProxyRange('bytes=0-99', 1000);
      expect(range, isNotNull);
      expect(range!.start, 0);
      expect(range.end, 99);
    });

    test('bytes=start- 结束于末尾', () {
      final range = parseProxyRange('bytes=900-', 1000);
      expect(range!.start, 900);
      expect(range.end, 999);
    });

    test('bytes=-suffix 取末尾 N 字节，超长时从 0 开始', () {
      final tail = parseProxyRange('bytes=-50', 1000)!;
      expect(tail.start, 950);
      expect(tail.end, 999);

      final oversize = parseProxyRange('bytes=-5000', 1000)!;
      expect(oversize.start, 0);
      expect(oversize.end, 999);
    });

    test('结束位置超出总长时截断到末尾', () {
      final range = parseProxyRange('bytes=100-99999', 1000)!;
      expect(range.start, 100);
      expect(range.end, 999);
    });

    test('非法/越界 Range 返回 null（调用方回退整文件响应）', () {
      expect(parseProxyRange('items=0-1', 1000), isNull);
      expect(parseProxyRange('bytes=abc', 1000), isNull);
      expect(parseProxyRange('bytes=1000-', 1000), isNull);
      expect(parseProxyRange('bytes=200-100', 1000), isNull);
      expect(parseProxyRange('bytes=-', 1000), isNull);
    });
  });

  group('StreamingBlockCache', () {
    test('put 后可 get，命中刷新 LRU 顺序', () {
      final cache = StreamingBlockCache();
      final a = Uint8List.fromList([1]);
      final b = Uint8List.fromList([2]);
      cache.put(0, a);
      cache.put(1, b);
      expect(cache.get(0), a); // 0 变为最近使用
      cache.put(2, Uint8List.fromList([3]));
      // 达到上限前不应淘汰
      expect(cache.get(1), b);
      expect(cache.get(0), a);
      expect(cache.get(2), isNotNull);
    });

    test('超过上限时淘汰最久未访问块，clear 清空', () {
      final cache = StreamingBlockCache();
      for (int i = 0; i < streamingMaxCacheBlocks; i++) {
        cache.put(i, Uint8List.fromList([i % 256]));
      }
      // 访问 0 使其成为最近使用，1 成为最旧
      cache.get(0);
      cache.put(9999, Uint8List.fromList([9]));
      expect(cache.get(0), isNotNull);
      expect(cache.get(1), isNull);
      expect(cache.get(9999), isNotNull);

      cache.clear();
      expect(cache.get(0), isNull);
    });
  });
}
