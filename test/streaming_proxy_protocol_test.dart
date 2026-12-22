// test/streaming_proxy_protocol_test.dart — 流式解密代理协议单测（v3 头扩展名 MIME / Range 解析 / 块缓存 LRU 上限）

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/config/playback.dart';
import 'package:sn_player/services/streaming/proxy_protocol.dart';
import 'package:sn_player/services/streaming/streaming_block_cache.dart';

void main() {
  group('contentTypeForMediaExtension', () {
    test('按 v3 文件头记录的扩展名推断 MIME（不从文件名推断）', () {
      expect(contentTypeForMediaExtension('mp4'), 'video/mp4');
      expect(contentTypeForMediaExtension('MKV'), 'video/x-matroska');
      expect(contentTypeForMediaExtension('mov'), 'video/quicktime');
      expect(contentTypeForMediaExtension('webm'), 'video/webm');
      expect(
          contentTypeForMediaExtension('unknown'), 'application/octet-stream');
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
      expect(cache.get(0), a);
      cache.put(2, Uint8List.fromList([3]));
      expect(cache.get(1), b);
      expect(cache.get(0), a);
      expect(cache.get(2), isNotNull);
    });

    test('超过上限时淘汰最久未访问块，clear 清空', () {
      final cache = StreamingBlockCache();
      for (int i = 0; i < streamingMaxCacheBlocks; i++) {
        cache.put(i, Uint8List.fromList([i % 256]));
      }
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
