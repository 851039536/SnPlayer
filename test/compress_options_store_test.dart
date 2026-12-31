// test/compress_options_store_test.dart — 压缩参数持久化单测（应用内 JSON 读写/非法值回退/工作流恢复与保存）

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/models/video_tool_options.dart';
import 'package:sn_player/screens/video_tools_workflow.dart';
import 'package:sn_player/services/compress_options_store.dart';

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
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  late Directory dir;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('compress_options_test_');
  });

  tearDown(() async {
    try {
      await dir.delete(recursive: true);
    } catch (_) {
      // 忽略清理失败
    }
  });

  CompressOptionsStore newStore() =>
      CompressOptionsStore(directoryProvider: () => dir);

  test('保存后重新加载可恢复全部压缩参数', () async {
    final options = CompressOptions.defaults().copyWith(
      resolution: CompressResolution.p480,
      videoBitrateKbps: 350,
      audioBitrateKbps: 64,
      frameRateCap: 30,
    );
    await newStore().save(options);

    final loaded = await newStore().load();
    expect(loaded, isNotNull);
    expect(loaded!.resolution, CompressResolution.p480);
    expect(loaded.videoBitrateKbps, 350);
    expect(loaded.audioBitrateKbps, 64);
    expect(loaded.frameRateCap, 30);
    expect(loaded.validate(), isNull);
  });

  test('非法/损坏配置返回 null 由调用方回退默认值', () async {
    await File('${dir.path}/compress_options.json').writeAsString(
      '{"options":{"resolution":"p720","videoBitrateKbps":9999,'
      '"audioBitrateKbps":32,"frameRateCap":0}}',
    );
    expect(await newStore().load(), isNull);
    await File('${dir.path}/compress_options.json').writeAsString(
      '{"options":{"resolution":"p1080","videoBitrateKbps":500,'
      '"audioBitrateKbps":32,"frameRateCap":0}}',
    );
    expect(await newStore().load(), isNull);
    await File('${dir.path}/compress_options.json').writeAsString(
      '{"options":{"resolution":"p720","videoBitrateKbps":500,'
      '"audioBitrateKbps":32,"frameRateCap":0,"codec":"av1"}}',
    );
    expect(await newStore().load(), isNull);
    await File('${dir.path}/compress_options.json').writeAsString('not-json');
    expect(await newStore().load(), isNull);
  });

  test('恢复非推荐码率后切换分辨率保留用户码率', () async {
    await newStore().save(CompressOptions.defaults().copyWith(
      resolution: CompressResolution.p480,
      videoBitrateKbps: 360,
    ));

    final workflow = VideoToolsWorkflow(compressOptionsStore: newStore());
    addTearDown(workflow.dispose);
    await _waitUntil(
      () => workflow.compressOptions.resolution == CompressResolution.p480,
      reason: '工作流恢复上次压缩参数',
    );
    expect(workflow.compressBitrateTouched, isTrue);
    expect(workflow.compressOptions.videoBitrateKbps, 360);
  });

  test('工作流自动恢复上次压缩参数，修改选项后立即持久化', () async {
    await newStore().save(CompressOptions.defaults().copyWith(
      resolution: CompressResolution.p480,
      videoBitrateKbps: 350,
    ));

    final workflow = VideoToolsWorkflow(compressOptionsStore: newStore());
    addTearDown(workflow.dispose);
    await _waitUntil(
      () => workflow.compressOptions.resolution == CompressResolution.p480,
      reason: '工作流恢复上次压缩参数',
    );
    expect(workflow.compressOptions.videoBitrateKbps, 350);

    workflow.setCompressOptions(
      workflow.compressOptions.copyWith(
        resolution: CompressResolution.p720,
        videoBitrateKbps: 500,
        frameRateCap: 24,
      ),
    );
    await _waitUntil(
      () => File('${dir.path}/compress_options.json').existsSync(),
      reason: '修改选项写入磁盘',
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final loaded = await newStore().load();
    expect(loaded!.resolution, CompressResolution.p720);
    expect(loaded.frameRateCap, 24);
  });
}
