// test/playback_cache_lease_test.dart — 缓存活动租约/清理策略测试（显式 pin 保护、用户清空、TTL、LRU、孤儿临时件、写入期无无保护窗口）

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sn_player/services/cache_activity_registry.dart';
import 'package:sn_player/services/crypto_service.dart';
import 'package:sn_player/services/playback_cache_manager.dart';
import 'package:sn_player/services/playback_cache_writer.dart';
import 'package:sn_player/services/temp_file_sweeper.dart';
import 'package:sn_player/utils/playback_cache_naming.dart';

import 'support/streaming_test_fixtures.dart';

Future<void> _waitUntil(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 5),
  String reason = '',
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('等待超时（$reason）');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

bool _bytesEqual(List<int> a, List<int> b) {
  if (a.length != b.length) {
    return false;
  }
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) {
      return false;
    }
  }
  return true;
}

Future<File> _writeFile(String dir, String name, List<int> bytes) async {
  final file = File(p.join(dir, name));
  await file.writeAsBytes(bytes, flush: true);
  return file;
}

void main() {
  setUp(() {
    CacheActivityRegistry.resetForTest();
    ActiveTempRegistry.clear();
    CryptoService.debugWorkerRunner = null;
  });

  tearDown(() {
    CacheActivityRegistry.resetForTest();
    ActiveTempRegistry.clear();
    CryptoService.debugWorkerRunner = null;
  });

  group('CacheActivityRegistry', () {
    test('pin 可重入、release 幂等、touch 只更新最近使用时间', () {
      final path = p.join(Directory.systemTemp.path, 'sn_registry_lease.mp4');
      final t1 = DateTime(2030, 1, 1, 12);
      CacheActivityRegistry.debugSetClock(() => t1);
      final lease1 = CacheActivityRegistry.pin(path, owner: 'test');
      expect(CacheActivityRegistry.isPinned(path), isTrue);
      expect(CacheActivityRegistry.pinCount(path), 1);
      expect(CacheActivityRegistry.lastUsedAt(path), t1);

      final lease2 = CacheActivityRegistry.pin(path, owner: 'test2');
      expect(CacheActivityRegistry.pinCount(path), 2);

      final t2 = t1.add(const Duration(seconds: 5));
      CacheActivityRegistry.debugSetClock(() => t2);
      CacheActivityRegistry.touch(path);
      expect(CacheActivityRegistry.pinCount(path), 2);
      expect(CacheActivityRegistry.isPinned(path), isTrue);
      expect(CacheActivityRegistry.lastUsedAt(path), t2);

      lease1.release();
      expect(CacheActivityRegistry.pinCount(path), 1);
      expect(CacheActivityRegistry.isPinned(path), isTrue);
      // 重复释放幂等，不会多减计数
      lease1.release();
      expect(CacheActivityRegistry.pinCount(path), 1);

      final t3 = t1.add(const Duration(seconds: 10));
      CacheActivityRegistry.debugSetClock(() => t3);
      lease2.release();
      expect(CacheActivityRegistry.pinCount(path), 0);
      expect(CacheActivityRegistry.isPinned(path), isFalse);
      expect(CacheActivityRegistry.lastUsedAt(path), t3,
          reason: '释放时刷新最近使用时间');

      CacheActivityRegistry.forget(path);
      expect(CacheActivityRegistry.lastUsedAt(path), isNull);
      expect(CacheActivityRegistry.pinCount(path), 0);
    });
  });

  group('PlaybackCacheManager 用户清空（显式租约取代 mtime 在途护栏）', () {
    test('最近使用但无租约的缓存/缩略图可清除；租约与原子写在途临时件受保护', () async {
      final root = await Directory.systemTemp.createTemp('sn_cache_user_clear_');
      final playDir = Directory(p.join(root.path, 'play_cache'));
      final thumbDir = Directory(p.join(root.path, 'thumb_cache'));
      await playDir.create(recursive: true);
      await thumbDir.create(recursive: true);
      try {
        // mtime 均为当前时间（旧启发式会跳过）：现在仅凭显式租约保护
        final playA = await _writeFile(playDir.path, 'play_a.mp4', <int>[1, 2, 3]);
        final playB = await _writeFile(playDir.path, 'play_b.mp4', <int>[4, 5, 6]);
        final toolTemp = await _writeFile(
            playDir.path, 'snplayer_tmp_vtool_src_v1.mp4', <int>[7, 8]);
        final atomicTemp = await _writeFile(
            playDir.path, 'snplayer_tmp_decrypt_x.decrypting.tmp', <int>[9]);
        final thumb = await _writeFile(thumbDir.path, 'v1.jpg', <int>[10, 11]);

        final leaseB = CacheActivityRegistry.pin(playB.path, owner: 'playback');
        final leaseTool = CacheActivityRegistry.pin(toolTemp.path, owner: 'vtool');
        ActiveTempRegistry.markActive(atomicTemp.path);

        final first = await PlaybackCacheManager.clearAllUserCache(
          playCacheDir: playDir.path,
          thumbCacheDir: thumbDir.path,
        );
        expect(first.playDeleted, 1, reason: '仅删除无租约且最近使用的 play_a');
        expect(first.thumbDeleted, 1);
        expect(await playA.exists(), isFalse);
        expect(await playB.exists(), isTrue);
        expect(await toolTemp.exists(), isTrue);
        expect(await atomicTemp.exists(), isTrue);
        expect(await thumb.exists(), isFalse);

        leaseB.release();
        leaseTool.release();
        ActiveTempRegistry.unmarkActive(atomicTemp.path);

        final second = await PlaybackCacheManager.clearAllUserCache(
          playCacheDir: playDir.path,
          thumbCacheDir: thumbDir.path,
        );
        expect(second.playDeleted, 3, reason: '释放租约/在途标记后可清除');
        expect(second.thumbDeleted, 0);
        expect(await playB.exists(), isFalse);
        expect(await toolTemp.exists(), isFalse);
        expect(await atomicTemp.exists(), isFalse);
      } finally {
        try {
          await root.delete(recursive: true);
        } catch (_) {
          // 忽略清理失败
        }
      }
    });

    test('应用缓存根目录下 play_cache/thumb_cache 之外的残留（选择器副本等）一并递归清空',
        () async {
      final root = await Directory.systemTemp.createTemp('sn_cache_root_clear_');
      final playDir = Directory(p.join(root.path, 'play_cache'));
      final thumbDir = Directory(p.join(root.path, 'thumb_cache'));
      final pickerDir = Directory(p.join(root.path, 'file_picker'));
      await playDir.create(recursive: true);
      await thumbDir.create(recursive: true);
      await pickerDir.create(recursive: true);
      try {
        final playFile =
            await _writeFile(playDir.path, 'play_a.mp4', <int>[1, 2]);
        final thumbFile = await _writeFile(thumbDir.path, 'v1.jpg', <int>[3]);
        final strayFile = await _writeFile(root.path, 'stray.tmp', <int>[4]);
        final copiedVideo = await _writeFile(
            pickerDir.path, 'picked_big.mp4', <int>[5, 6, 7]);
        final nestedDir = Directory(p.join(pickerDir.path, 'nested'));
        await nestedDir.create(recursive: true);
        final nestedFile =
            await _writeFile(nestedDir.path, 'copy.mp4', <int>[8]);
        final pinnedFile =
            await _writeFile(pickerDir.path, 'active.mp4', <int>[9]);
        final lease = CacheActivityRegistry.pin(pinnedFile.path, owner: 'test');

        final first = await PlaybackCacheManager.clearAllUserCache(
          playCacheDir: playDir.path,
          thumbCacheDir: thumbDir.path,
          appCacheRoot: root.path,
        );
        expect(first.playDeleted, 1);
        expect(first.thumbDeleted, 1);
        expect(first.otherDeleted, 3,
            reason: '根目录散落文件 + 选择器缓存副本（含嵌套）都应被清掉');
        expect(await playFile.exists(), isFalse);
        expect(await thumbFile.exists(), isFalse);
        expect(await strayFile.exists(), isFalse);
        expect(await copiedVideo.exists(), isFalse);
        expect(await nestedFile.exists(), isFalse);
        expect(await nestedDir.exists(), isFalse, reason: '空子目录应被移除');
        expect(await pinnedFile.exists(), isTrue,
            reason: '有租约的文件受保护，不得删除');
        expect(await pickerDir.exists(), isTrue,
            reason: '含受保护文件的目录保留');

        lease.release();
        final second = await PlaybackCacheManager.clearAllUserCache(
          playCacheDir: playDir.path,
          thumbCacheDir: thumbDir.path,
          appCacheRoot: root.path,
        );
        expect(second.otherDeleted, 1);
        expect(await pinnedFile.exists(), isFalse);
        expect(await pickerDir.exists(), isFalse);
      } finally {
        try {
          await root.delete(recursive: true);
        } catch (_) {
          // 忽略清理失败
        }
      }
    });
  });

  group('PlaybackCacheManager TTL / LRU', () {
    test('TTL 以最近使用时间判定：注册表近期使用优先于旧 mtime；过期未跟踪删除；有租约跳过', () async {
      final dir = await Directory.systemTemp.createTemp('sn_cache_ttl_');
      try {
        final now = DateTime(2030, 6, 1, 12);
        final old = now.subtract(const Duration(days: 5));
        final expired = await _writeFile(dir.path, 'play_expired.mp4', <int>[1]);
        final recentlyTouched =
            await _writeFile(dir.path, 'play_recent.mp4', <int>[2]);
        final pinnedOld = await _writeFile(dir.path, 'play_pinned.mp4', <int>[3]);
        for (final file in <File>[expired, recentlyTouched, pinnedOld]) {
          await file.setLastModified(old);
        }

        // 注册表：recent 在 now 被使用（mtime 仍是 5 天前）；pinned 在 5 天前加租约
        CacheActivityRegistry.debugSetClock(() => old);
        final pinnedLease =
            CacheActivityRegistry.pin(pinnedOld.path, owner: 'playback');
        CacheActivityRegistry.debugSetClock(() => now);
        CacheActivityRegistry.touch(recentlyTouched.path);

        await PlaybackCacheManager.cleanupPlayCache(
          cacheDir: dir.path,
          now: now,
        );
        expect(await expired.exists(), isFalse,
            reason: '5 天未使用且无租约 → 过期删除');
        expect(await recentlyTouched.exists(), isTrue,
            reason: '注册表最近使用 → 保留（即使 mtime 旧）');
        expect(await pinnedOld.exists(), isTrue,
            reason: '仍有活动租约 → 即使 lastUsed 过期也跳过');
        pinnedLease.release();
      } finally {
        try {
          await dir.delete(recursive: true);
        } catch (_) {
          // 忽略清理失败
        }
      }
    });

    test('LRU 按注册表最近使用淘汰并跳过租约；exemptPath 豁免刚产出缓存', () async {
      final dir = await Directory.systemTemp.createTemp('sn_cache_lru_');
      try {
        final oldMtime = DateTime(2020, 1, 1);
        final a = await _writeFile(dir.path, 'play_a.mp4', List<int>.filled(100, 1));
        final b = await _writeFile(dir.path, 'play_b.mp4', List<int>.filled(100, 2));
        final c = await _writeFile(dir.path, 'play_c.mp4', List<int>.filled(100, 3));
        for (final file in <File>[a, b, c]) {
          await file.setLastModified(oldMtime);
        }
        final base = DateTime(2030, 1, 1);
        CacheActivityRegistry.debugSetClock(() => base);
        CacheActivityRegistry.touch(a.path);
        CacheActivityRegistry.debugSetClock(() => base.add(const Duration(minutes: 1)));
        CacheActivityRegistry.touch(b.path);
        CacheActivityRegistry.debugSetClock(() => base.add(const Duration(minutes: 2)));
        CacheActivityRegistry.touch(c.path);

        // 总量 300 > 250：淘汰最旧 a（最近使用由注册表决定而非 mtime）
        final evicted = await PlaybackCacheManager.cleanupOversizedCache(
          dir.path,
          maxBytes: 250,
        );
        expect(evicted, 1);
        expect(await a.exists(), isFalse);
        expect(await b.exists(), isTrue);
        expect(await c.exists(), isTrue);

        // 租约保护 b；上限降到 50：只能淘汰未加租约的 c（即使仍超限也不动 b）
        final leaseB = CacheActivityRegistry.pin(b.path, owner: 'playback');
        CacheActivityRegistry.debugSetClock(() => base.add(const Duration(minutes: 3)));
        final pinnedEviction = await PlaybackCacheManager.cleanupOversizedCache(
          dir.path,
          maxBytes: 50,
        );
        expect(pinnedEviction, 1);
        expect(await c.exists(), isFalse);
        expect(await b.exists(), isTrue);

        // exemptPath：新建两个文件，豁免最旧者，只能删除另一个
        final x = await _writeFile(dir.path, 'play_x.mp4', List<int>.filled(100, 4));
        final y = await _writeFile(dir.path, 'play_y.mp4', List<int>.filled(100, 5));
        await x.setLastModified(oldMtime);
        await y.setLastModified(oldMtime);
        CacheActivityRegistry.debugSetClock(() => base.add(const Duration(minutes: 4)));
        CacheActivityRegistry.touch(x.path);
        CacheActivityRegistry.debugSetClock(() => base.add(const Duration(minutes: 5)));
        CacheActivityRegistry.touch(y.path);
        // b(100, pinned) + x(100) + y(100) = 300；max=250，exempt x（最旧）→ 删除 y
        final exemptEviction = await PlaybackCacheManager.cleanupOversizedCache(
          dir.path,
          exemptPath: x.path,
          maxBytes: 250,
        );
        expect(exemptEviction, 1);
        expect(await x.exists(), isTrue, reason: 'exemptPath 豁免');
        expect(await y.exists(), isFalse);
        leaseB.release();
      } finally {
        try {
          await dir.delete(recursive: true);
        } catch (_) {
          // 忽略清理失败
        }
      }
    });
  });

  group('孤儿临时文件回收与租约保护', () {
    test('超过 1 小时的孤儿临时件回收；有租约/在途标记/未超时的临时件及正式缓存不误删', () async {
      final dir = await Directory.systemTemp.createTemp('sn_cache_orphan_');
      try {
        final now = DateTime.now();
        final old = now.subtract(const Duration(hours: 2));
        final recent = now.subtract(const Duration(minutes: 10));

        final orphanTool = await _writeFile(
            dir.path, 'snplayer_tmp_vtool_src_old.mp4', <int>[1]);
        final orphanDec = await _writeFile(
            dir.path, 'snplayer_tmp_decrypt_old.decrypting.tmp', <int>[2]);
        final pinnedTool = await _writeFile(
            dir.path, 'snplayer_tmp_vtool_src_pinned.mp4', <int>[3]);
        final activeDec = await _writeFile(
            dir.path, 'snplayer_tmp_decrypt_active.decrypting.tmp', <int>[4]);
        final recentTool = await _writeFile(
            dir.path, 'snplayer_tmp_vtool_src_recent.mp4', <int>[5]);
        final playFile = await _writeFile(dir.path, 'play_keep.mp4', <int>[6, 7]);

        for (final file in <File>[orphanTool, orphanDec, pinnedTool, activeDec, playFile]) {
          await file.setLastModified(old);
        }
        await recentTool.setLastModified(recent);

        final leasePinned = CacheActivityRegistry.pin(pinnedTool.path, owner: 'vtool');
        ActiveTempRegistry.markActive(activeDec.path);

        await PlaybackCacheManager.cleanupPlayCache(cacheDir: dir.path);
        expect(await orphanTool.exists(), isFalse, reason: '超龄孤儿临时件回收');
        expect(await orphanDec.exists(), isFalse);
        expect(await pinnedTool.exists(), isTrue, reason: '工具临时件有租约保护');
        expect(await activeDec.exists(), isTrue, reason: '原子写在途临时件保护');
        expect(await recentTool.exists(), isTrue, reason: '未超 1 小时不回收');
        expect(await playFile.exists(), isTrue,
            reason: '正式缓存不按临时件阈值回收（仍受 3 天 TTL 约束）');

        leasePinned.release();
        ActiveTempRegistry.unmarkActive(activeDec.path);
      } finally {
        try {
          await dir.delete(recursive: true);
        } catch (_) {
          // 忽略清理失败
        }
      }
    });
  });

  group('写入期租约（无无保护窗口）', () {
    test('decryptToCache 写入期间目标持租约、临时件受在途保护；写后释放租约，用户清空可删除', () async {
      final tempDir = await Directory.systemTemp.createTemp('sn_cache_writer_');
      final cacheDir = p.join(tempDir.path, 'play_cache');
      final thumbDir = p.join(tempDir.path, 'thumb_cache');
      await Directory(cacheDir).create(recursive: true);
      await Directory(thumbDir).create(recursive: true);
      final entered = Completer<void>();
      final releaseGate = Completer<void>();
      try {
        final fixture = await createEncryptedFixture(
          tempDir,
          size: 4096,
          name: 'small',
        );
        const cacheKey = PlaybackCacheKey(
          videoId: 'small',
          mediaExtension: 'mp4',
        );
        final targetPath =
            PlaybackCacheWriter.getCacheFilePath(cacheKey, cacheDir);

        // 用 CryptoService 测试接缝模拟慢解密：写出精确产物后阻塞，观察写入期保护
        CryptoService.debugWorkerRunner = ({
          required Map<String, dynamic> message,
          required Duration timeout,
          required String timeoutMessage,
          void Function(double)? onProgress,
        }) async {
          final outPath = message['outputPath'] as String;
          await File(outPath).writeAsBytes(fixture.plaintext, flush: true);
          if (!entered.isCompleted) {
            entered.complete();
          }
          await releaseGate.future;
        };

        final writeFuture = PlaybackCacheWriter.decryptToCache(
          fixture.encPath,
          cacheDir,
          cacheKey: cacheKey,
        );
        await entered.future;

        expect(CacheActivityRegistry.isPinned(targetPath), isTrue,
            reason: '写入期间目标缓存路径必须持租约');
        final tempFiles = Directory(cacheDir)
            .listSync()
            .whereType<File>()
            .toList();
        expect(tempFiles.length, 1, reason: '此刻仅应存在解密临时件');
        final tempPath = tempFiles.single.path;
        expect(ActiveTempRegistry.isActive(tempPath), isTrue);
        expect(await File(tempPath).exists(), isTrue);

        final clearing = await PlaybackCacheManager.clearAllUserCache(
          playCacheDir: cacheDir,
          thumbCacheDir: thumbDir,
        );
        expect(clearing.playDeleted, 0,
            reason: '写入中的临时件/目标受租约与在途标记保护，用户清空不得误删');
        expect(await File(tempPath).exists(), isTrue);

        releaseGate.complete();
        final finalPath = await writeFuture;
        expect(p.equals(finalPath, targetPath), isTrue);
        expect(
          _bytesEqual(await File(finalPath).readAsBytes(), fixture.plaintext),
          isTrue,
        );

        // 写后容量清理完成 → 释放写入租约；随后无租约缓存可被清空
        await _waitUntil(
          () => CacheActivityRegistry.pinCount(targetPath) == 0,
          reason: '写后释放写入租约',
        );
        final after = await PlaybackCacheManager.clearAllUserCache(
          playCacheDir: cacheDir,
          thumbCacheDir: thumbDir,
        );
        expect(after.playDeleted, 1);
        expect(await File(finalPath).exists(), isFalse);
      } finally {
        CryptoService.debugWorkerRunner = null;
        if (!releaseGate.isCompleted) {
          releaseGate.complete();
        }
        try {
          await tempDir.delete(recursive: true);
        } catch (_) {
          // 忽略清理失败
        }
      }
    });
  });
}
