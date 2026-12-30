// test/remote_plain_playback_test.dart — 云空间普通视频流式播放（明文区间源 → 本地代理按 Range 直出）

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/models/playback_source.dart';
import 'package:sn_player/models/remote_video.dart';
import 'package:sn_player/services/remote_plain_playback_resolver.dart';
import 'package:sn_player/services/remote_video_service.dart';
import 'package:sn_player/utils/playback_cache_naming.dart';

import 'support/fake_s3_server.dart';

void main() {
  test('普通视频解析为流式代理，按 Range 返回原始字节并释放', () async {
    final server = FakeS3Server();
    await server.start();
    final bytes =
        Uint8List.fromList(List<int>.generate(300 * 1024, (i) => i % 251));
    server.putObjectDirect('cloud/demo.mp4', bytes);
    final service = RemoteVideoService(server.connection(prefix: 'cloud/'));
    final entry = RemoteEntry(
      key: 'cloud/demo.mp4',
      kind: RemoteEntryKind.plainVideo,
      displayName: 'demo.mp4',
      size: bytes.length,
      headerResolved: true,
    );
    final resolver = RemotePlainPlaybackResolver(
      service: service,
      entry: entry,
      blockBytes: 64 * 1024,
      cacheBytes: 256 * 1024,
    );
    try {
      final source = await resolver.resolve(
        entry.key,
        cacheKey: const PlaybackCacheKey(
          videoId: 'remote:bucket/cloud/demo.mp4',
          mediaExtension: 'mp4',
        ),
      );
      expect(source.kind, PlaybackSourceKind.proxy);
      final url = Uri.parse(source.url!);
      final client = HttpClient();
      try {
        final request = await client.getUrl(url);
        request.headers.set('range', 'bytes=100-499');
        final response = await request.close();
        expect(response.statusCode, HttpStatus.partialContent);
        final chunk = await response.fold<List<int>>(
          <int>[],
          (acc, data) => acc..addAll(data),
        );
        expect(chunk, bytes.sublist(100, 500));
      } finally {
        client.close(force: true);
      }
      await resolver.release(source);
    } finally {
      await resolver.dispose();
      service.close();
      await server.close();
    }
  });
}
