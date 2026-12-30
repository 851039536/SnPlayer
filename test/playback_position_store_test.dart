// test/playback_position_store_test.dart — 续播位置规则（isResumable）与临时目录真实 JSON 持久化测试

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sn_player/config/storage.dart';
import 'package:sn_player/services/playback_position_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory supportDir;

  setUpAll(() async {
    supportDir = await Directory.systemTemp.createTemp('sn_positions_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (call) async {
      if (call.method == 'getApplicationSupportDirectory') {
        return supportDir.path;
      }
      return null;
    });
  });

  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
    try {
      await supportDir.delete(recursive: true);
    } catch (_) {
      // 忽略清理失败
    }
  });

  group('PlaybackPositionStore.isResumable', () {
    const duration = Duration(minutes: 10);

    test('时长不足 20 秒不续播', () {
      expect(
        PlaybackPositionStore.isResumable(
          const Duration(seconds: 10),
          const Duration(seconds: 19),
        ),
        isFalse,
      );
    });

    test('时长恰好 20 秒且位置在 10 秒边界可续播', () {
      expect(
        PlaybackPositionStore.isResumable(
          const Duration(seconds: 10),
          const Duration(seconds: 20),
        ),
        isTrue,
      );
    });

    test('开头 10 秒内不续播', () {
      expect(
        PlaybackPositionStore.isResumable(
          const Duration(seconds: 9),
          duration,
        ),
        isFalse,
      );
      expect(
        PlaybackPositionStore.isResumable(
          const Duration(seconds: 10),
          duration,
        ),
        isTrue,
      );
    });

    test('中段位置可续播', () {
      expect(
        PlaybackPositionStore.isResumable(const Duration(minutes: 5), duration),
        isTrue,
      );
    });

    test('距结尾不足 10 秒视为已看完', () {
      expect(
        PlaybackPositionStore.isResumable(
          duration - const Duration(seconds: 9),
          duration,
        ),
        isFalse,
      );
    });

    test('距结尾恰好 10 秒仍可续播', () {
      expect(
        PlaybackPositionStore.isResumable(
          duration - const Duration(seconds: 10),
          duration,
        ),
        isTrue,
      );
    });

    test('时长未知（0）不续播', () {
      expect(
        PlaybackPositionStore.isResumable(
          const Duration(minutes: 30),
          Duration.zero,
        ),
        isFalse,
      );
    });
  });

  group('PlaybackPositionStore 持久化（临时支持目录）', () {
    test('save/load/remove 写入真实 playback_positions.json；不可续播位置移除条目', () async {
      const id = 'video-persist-1';
      const duration = Duration(minutes: 10);
      const position = Duration(minutes: 5);
      final file = File(p.join(supportDir.path, playbackPositionsJsonFileName));

      await PlaybackPositionStore.save(id, position, duration);
      expect(await file.exists(), isTrue);
      var raw = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      expect(raw[id], isA<Map>());
      expect((raw[id] as Map)['p'], position.inMilliseconds);
      expect((raw[id] as Map)['d'], duration.inMilliseconds);
      expect(await PlaybackPositionStore.load(id), position);

      // 不可续播位置（开头 10 秒内）→ 移除条目并落盘
      await PlaybackPositionStore.save(
        id,
        const Duration(seconds: 5),
        duration,
      );
      expect(await PlaybackPositionStore.load(id), isNull);
      raw = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      expect(raw.containsKey(id), isFalse);

      // 重新保存后 remove 清除记录
      await PlaybackPositionStore.save(id, position, duration);
      expect(await PlaybackPositionStore.load(id), position);
      await PlaybackPositionStore.remove(id);
      expect(await PlaybackPositionStore.load(id), isNull);
      raw = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      expect(raw.containsKey(id), isFalse);
    });

    test('removeAll 批量移除指定续播记录并保留其余', () async {
      const duration = Duration(minutes: 10);
      const position = Duration(minutes: 5);
      await PlaybackPositionStore.save('remote:b/a.mp4', position, duration);
      await PlaybackPositionStore.save('remote:b/b.mp4', position, duration);
      await PlaybackPositionStore.save('keep', position, duration);
      await PlaybackPositionStore.removeAll(<String>[
        'remote:b/a.mp4',
        'remote:b/b.mp4',
        'missing',
      ]);
      expect(await PlaybackPositionStore.load('remote:b/a.mp4'), isNull);
      expect(await PlaybackPositionStore.load('remote:b/b.mp4'), isNull);
      expect(await PlaybackPositionStore.load('keep'), position);
    });
  });
}
