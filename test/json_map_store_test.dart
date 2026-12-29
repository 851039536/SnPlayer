// test/json_map_store_test.dart — JsonMapStore 单飞加载 / 损坏备份 / 瞬态错误 / 原子合并写测试

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sn_player/services/json_map_store.dart';

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('sn_json_map_store_');
  });

  tearDown(() async {
    try {
      await dir.delete(recursive: true);
    } catch (_) {
      // 忽略清理失败
    }
  });

  JsonMapStore<Map<String, dynamic>> buildStore({
    FutureOr<File> Function()? fileProvider,
    FutureOr<Directory> Function()? directoryProvider,
  }) {
    return JsonMapStore<Map<String, dynamic>>(
      fileName: 'sample.json',
      logTag: 'JsonMapStoreTest',
      tryParse: (raw) =>
          raw is Map ? raw.map((k, v) => MapEntry(k.toString(), v)) : null,
      serialize: (value) => value,
      fileProvider: fileProvider,
      directoryProvider: directoryProvider,
    );
  }

  List<FileSystemEntity> tempLeftovers() => dir
      .listSync()
      .where((e) => e.path.endsWith(JsonMapStore.tempMarker))
      .toList();

  List<FileSystemEntity> corruptBackups() => dir
      .listSync()
      .where((e) => e.path.endsWith(JsonMapStore.corruptBackupMarker))
      .toList();

  test('缺失文件返回空表；首次写入按文件名原子落盘且无临时件残留', () async {
    final store = buildStore(directoryProvider: () async => dir);
    final entries = await store.entries();
    expect(entries, isEmpty);

    entries['a'] = {'x': 1};
    await store.scheduleWrite();

    final target = File(p.join(dir.path, 'sample.json'));
    expect(await target.exists(), isTrue);
    expect(jsonDecode(await target.readAsString()), {
      'a': {'x': 1},
    });
    expect(dir.listSync().map((e) => p.basename(e.path)).toList(),
        ['sample.json']);
    expect(tempLeftovers(), isEmpty);
  });

  test('entries 单飞：并发调用只读一次并共享同一内存实例，后续命中缓存', () async {
    final file = File(p.join(dir.path, 'sample.json'))
      ..writeAsStringSync(jsonEncode({
        'a': {'x': 1},
      }));
    int calls = 0;
    final store = buildStore(fileProvider: () async {
      calls++;
      await Future<void>.delayed(const Duration(milliseconds: 30));
      return file;
    });

    final results = await Future.wait([
      store.entries(),
      store.entries(),
      store.entries(),
    ]);

    expect(calls, 1);
    expect(identical(results[0], results[1]), isTrue);
    expect(identical(results[1], results[2]), isTrue);
    expect(results[0]['a'], {'x': 1});

    final again = await store.entries();
    expect(calls, 1);
    expect(identical(again, results[0]), isTrue);
  });

  test('损坏 JSON 先备份再返回空表；后续写入不覆盖备份', () async {
    final file = File(p.join(dir.path, 'sample.json'))
      ..writeAsStringSync('{broken');
    final store = buildStore(directoryProvider: () async => dir);

    final entries = await store.entries();
    expect(entries, isEmpty);

    final backupPath = store.lastCorruptBackupPath;
    expect(backupPath, isNotNull);
    expect(backupPath!, endsWith(JsonMapStore.corruptBackupMarker));
    expect(await File(backupPath).readAsString(), '{broken');
    expect(await file.exists(), isFalse);
    expect(corruptBackups(), hasLength(1));

    entries['k'] = {'v': 2};
    await store.scheduleWrite();

    expect(jsonDecode(await file.readAsString()), {
      'k': {'v': 2},
    });
    // 备份仍保留原始损坏内容，且同一文件只生成一个备份
    expect(await File(backupPath).readAsString(), '{broken');
    expect(corruptBackups(), hasLength(1));
    expect(tempLeftovers(), isEmpty);
  });

  test('顶层非对象 JSON 视为损坏并备份', () async {
    final file = File(p.join(dir.path, 'sample.json'))
      ..writeAsStringSync(jsonEncode([1, 2, 3]));
    final store = buildStore(directoryProvider: () async => dir);

    final entries = await store.entries();
    expect(entries, isEmpty);
    expect(store.lastCorruptBackupPath, isNotNull);
    expect(await File(store.lastCorruptBackupPath!).readAsString(),
        jsonEncode([1, 2, 3]));
    expect(await file.exists(), isFalse);
  });

  test('单条记录无法解析时跳过该条，不视为整文件损坏', () async {
    final file = File(p.join(dir.path, 'sample.json'))
      ..writeAsStringSync(jsonEncode({
        'good': {'x': 1},
        'bad': 'not-a-map',
        'alsoBad': [1, 2],
      }));
    final store = buildStore(directoryProvider: () async => dir);

    final entries = await store.entries();
    expect(entries, {
      'good': {'x': 1},
    });
    expect(store.lastCorruptBackupPath, isNull);
    expect(corruptBackups(), isEmpty);
    expect(await file.exists(), isTrue);
  });

  test('瞬态读取失败抛错且不缓存空表；失败期间写盘不覆盖原文件，重试可恢复', () async {
    final file = File(p.join(dir.path, 'sample.json'))
      ..writeAsStringSync(jsonEncode({
        'a': {'x': 1},
      }));
    int calls = 0;
    final store = buildStore(fileProvider: () async {
      calls++;
      if (calls == 1) {
        throw const FileSystemException('simulated transient read failure');
      }
      return file;
    });

    // 并发调用共享同一个失败结果，仅触发一次读取
    await expectLater(
      Future.wait([store.entries(), store.entries()]),
      throwsA(isA<JsonMapStoreReadException>()),
    );
    expect(calls, 1);

    // 尚未成功加载时请求写盘：不能用空表覆盖磁盘数据
    await store.scheduleWrite();
    expect(jsonDecode(await file.readAsString()), {
      'a': {'x': 1},
    });

    // 瞬态错误未污染状态：重试后读到真实数据
    final loaded = await store.entries();
    expect(loaded['a'], {'x': 1});
    expect(calls, 2);
    expect(store.lastCorruptBackupPath, isNull);
    expect(corruptBackups(), isEmpty);
  });

  test('写盘串行合并：写入期间的多次请求只补写一次，最终落盘最新状态', () async {
    final file = File(p.join(dir.path, 'sample.json'));
    int providerCalls = 0;
    final store = buildStore(fileProvider: () async {
      providerCalls++;
      await Future<void>.delayed(const Duration(milliseconds: 25));
      return file;
    });

    final entries = await store.entries();
    providerCalls = 0;

    entries['k'] = {'v': 1};
    final first = store.scheduleWrite();
    entries['k'] = {'v': 2};
    final second = store.scheduleWrite();
    entries['k'] = {'v': 3};
    final third = store.scheduleWrite();
    entries['extra'] = {'v': 4};
    final fourth = store.scheduleWrite();

    await Future.wait([first, second, third, fourth]);

    // 第一次快照 + 合并后补写一次（最新状态）
    expect(providerCalls, 2);
    expect(jsonDecode(await file.readAsString()), {
      'k': {'v': 3},
      'extra': {'v': 4},
    });
    expect(tempLeftovers(), isEmpty);

    // 写完成后再次请求会触发新一轮写入
    entries['k'] = {'v': 5};
    await store.scheduleWrite();
    expect(providerCalls, 3);
    expect(jsonDecode(await file.readAsString()), {
      'k': {'v': 5},
      'extra': {'v': 4},
    });
  });

  test('原子写失败清理临时文件并保留目标位置', () async {
    // 让目标路径本身是一个目录，使临时文件 rename 到目标必然失败
    final targetDir = Directory(p.join(dir.path, 'sample.json'));
    await targetDir.create();
    final store = buildStore(fileProvider: () async => File(targetDir.path));

    final entries = await store.entries();
    expect(entries, isEmpty);

    entries['k'] = {'v': 1};
    await store.scheduleWrite();

    expect(await targetDir.exists(), isTrue);
    expect(tempLeftovers(), isEmpty);
  });

  test('写前 prune 仍作用于内存条目并影响落盘内容', () async {
    final store = JsonMapStore<Map<String, dynamic>>(
      fileName: 'sample.json',
      logTag: 'JsonMapStoreTest',
      tryParse: (raw) =>
          raw is Map ? raw.map((k, v) => MapEntry(k.toString(), v)) : null,
      serialize: (value) => value,
      directoryProvider: () async => dir,
      prune: (entries) => entries.removeWhere((_, v) => v['drop'] == true),
    );
    final entries = await store.entries();
    entries['keep'] = {'drop': false};
    entries['gone'] = {'drop': true};
    await store.scheduleWrite();

    expect(entries.containsKey('gone'), isFalse);
    expect(
        jsonDecode(await File(p.join(dir.path, 'sample.json')).readAsString()),
        {
          'keep': {'drop': false},
        });
  });
}
