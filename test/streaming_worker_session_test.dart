// test/streaming_worker_session_test.dart — 流式解密协议/worker/session/代理集成测试（真实 v3 夹具、真实 worker Isolate、真实 HTTP 代理）

import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sn_player/config/playback.dart';
import 'package:sn_player/services/streaming/isolate_protocol.dart';
import 'package:sn_player/services/streaming_decrypt_proxy.dart';
import 'package:sn_player/services/streaming_decrypt_worker.dart';

import 'support/streaming_test_fixtures.dart';

/// 夹具大小：64KB + 448KB（补齐到 512KB 边界）+ 3 个完整 512KB 块 + 100KB 尾块
/// 6 个 worker 块事件 → 恰好 1 个 ack 窗口（前 4 块），尾块不触发 ack。
const int _windowFixtureSize =
    64 * 1024 + 448 * 1024 + 3 * 512 * 1024 + 100 * 1024;

Future<void> _waitUntil(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 15),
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

List<Map<String, dynamic>> _blocksOf(List<Map<String, dynamic>> events) {
  return events
      .where((e) => e[IsolateProtocol.type] == IsolateProtocol.block)
      .toList();
}

/// 直接驱动真实 worker Isolate，逐条观测协议事件（不经过代理/HTTP）
class _WorkerHarness {
  final ReceivePort _helloPort = ReceivePort();
  Isolate? _isolate;
  SendPort? _workerPort;
  final Map<int, ReceivePort> _replyPorts = <int, ReceivePort>{};
  final Map<int, List<Map<String, dynamic>>> _events =
      <int, List<Map<String, dynamic>>>{};

  Future<void> start({
    required StreamingFixture fixture,
    String? encPathOverride,
  }) async {
    _isolate = await Isolate.spawn(decryptWorkerEntry, _helloPort.sendPort);
    _workerPort = await _helloPort.first as SendPort;
    _helloPort.close();
    _workerPort!.send({
      IsolateProtocol.type: IsolateProtocol.init,
      IsolateProtocol.key: fixture.key,
      IsolateProtocol.iv: fixture.iv,
      IsolateProtocol.encPath: encPathOverride ?? fixture.encPath,
    });
  }

  List<Map<String, dynamic>> eventsOf(int requestId) =>
      _events.putIfAbsent(requestId, () => <Map<String, dynamic>>[]);

  void sendRange(int requestId, int rangeStart, int contentLength) {
    final replyPort = ReceivePort();
    _replyPorts[requestId] = replyPort;
    final bucket = eventsOf(requestId);
    replyPort.listen((message) {
      if (message is Map) {
        bucket.add(message.cast<String, dynamic>());
      }
    });
    _workerPort!.send({
      IsolateProtocol.type: IsolateProtocol.decryptRange,
      IsolateProtocol.requestId: requestId,
      IsolateProtocol.rangeStart: rangeStart,
      IsolateProtocol.contentLength: contentLength,
      IsolateProtocol.replyPort: replyPort.sendPort,
    });
  }

  void sendAck(int requestId) {
    final blocks = _blocksOf(eventsOf(requestId));
    final ackPort = blocks.first[IsolateProtocol.ackPort] as SendPort;
    ackPort.send(IsolateProtocol.ack);
  }

  void sendCancel(int requestId) {
    _workerPort!.send({
      IsolateProtocol.type: IsolateProtocol.cancel,
      IsolateProtocol.requestId: requestId,
    });
  }

  void dispose() {
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    for (final port in _replyPorts.values) {
      port.close();
    }
    _replyPorts.clear();
  }
}

Future<
    ({
      int status,
      int contentLength,
      String? contentType,
      String? acceptRanges,
      Uint8List body,
    })> _httpGet(
  String url, {
  String? range,
  String method = 'GET',
}) async {
  final client = HttpClient();
  try {
    final request = await client.openUrl(method, Uri.parse(url));
    if (range != null) {
      request.headers.set(HttpHeaders.rangeHeader, range);
    }
    final response = await request.close();
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response) {
      builder.add(chunk);
    }
    return (
      status: response.statusCode,
      contentLength: response.headers.contentLength,
      contentType: response.headers.value(HttpHeaders.contentTypeHeader),
      acceptRanges: response.headers.value(HttpHeaders.acceptRangesHeader),
      body: builder.takeBytes(),
    );
  } finally {
    client.close(force: true);
  }
}

void main() {
  late Directory tempDir;
  late StreamingFixture fixture;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('sn_streaming_test_');
    fixture = await createEncryptedFixture(
      tempDir,
      size: _windowFixtureSize,
      name: 'window',
    );
  });

  tearDownAll(() async {
    try {
      await tempDir.delete(recursive: true);
    } catch (_) {
      // 忽略临时目录清理失败
    }
  });

  group('StreamingCancelTombstones', () {
    test('墓碑数量有界（FIFO 淘汰最旧）且 consume 只命中一次', () {
      final tombstones = StreamingCancelTombstones(limit: 4);
      for (int id = 1; id <= 6; id++) {
        tombstones.add(id);
      }
      expect(tombstones.length, 4);
      expect(tombstones.contains(1), isFalse);
      expect(tombstones.contains(2), isFalse);
      for (int id = 3; id <= 6; id++) {
        expect(tombstones.contains(id), isTrue);
      }
      expect(tombstones.consume(3), isTrue);
      expect(tombstones.consume(3), isFalse);
      expect(tombstones.length, 3);
      tombstones.add(3);
      tombstones.add(7);
      expect(tombstones.length, 4);
      tombstones.remove(4);
      expect(tombstones.contains(4), isFalse);
      tombstones.clear();
      expect(tombstones.length, 0);
    });

    test('重复 add 同一 id 不重复占位', () {
      final tombstones = StreamingCancelTombstones(limit: 2);
      tombstones.add(1);
      tombstones.add(1);
      tombstones.add(2);
      tombstones.add(3);
      expect(tombstones.length, 2);
      expect(tombstones.contains(1), isFalse);
      expect(tombstones.contains(2), isTrue);
      expect(tombstones.contains(3), isTrue);
    });
  });

  group('worker 协议（真实 Isolate）', () {
    test('ack 信用精确：恰好 4 块后停等，一次 ack 后继续，尾块不等 ack，数据完整', () async {
      final harness = _WorkerHarness();
      await harness.start(fixture: fixture);
      try {
        harness.sendRange(1, 0, fixture.decryptedSize);
        final events = harness.eventsOf(1);

        await _waitUntil(() => _blocksOf(events).length >= 4, reason: '前 4 块');
        // 未收到 ack 前 worker 必须停在窗口边界（在途块 ≤ 4）
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(_blocksOf(events).length, 4,
            reason: '未 ack 时 worker 不得继续发第 5 块');
        expect(
          events.any((e) => e[IsolateProtocol.type] == IsolateProtocol.done),
          isFalse,
        );
        expect(
          events.any((e) => e[IsolateProtocol.type] == IsolateProtocol.error),
          isFalse,
        );

        harness.sendAck(1);
        await _waitUntil(
          () => events
              .any((e) => e[IsolateProtocol.type] == IsolateProtocol.done),
          reason: 'ack 后收到 done',
        );

        final blocks = _blocksOf(events);
        expect(blocks.length, 6, reason: '2 个非对齐前缀块 + 3 个整块 + 尾块');
        expect(
          blocks.map((b) => b[IsolateProtocol.isFullBlock]).toList(),
          <bool>[false, false, true, true, true, false],
        );
        expect(
          blocks
              .sublist(2, 5)
              .map((b) => b[IsolateProtocol.blockIndex])
              .toList(),
          <int>[1, 2, 3],
        );
        final sink = BytesBuilder(copy: false);
        for (final block in blocks) {
          sink.add(block[IsolateProtocol.data] as Uint8List);
        }
        expect(_bytesEqual(sink.takeBytes(), fixture.plaintext), isTrue,
            reason: '拼接后的明文必须与原始明文逐字节一致（含对齐跳过区域）');
      } finally {
        harness.dispose();
      }
    });

    test('取消唤醒与 ack 信用分离：未 ack 时 cancel 立即收到 cancelled，worker 仍可服务新请求', () async {
      final harness = _WorkerHarness();
      await harness.start(fixture: fixture);
      try {
        harness.sendRange(2, 0, fixture.decryptedSize);
        final events = harness.eventsOf(2);
        await _waitUntil(() => _blocksOf(events).length >= 4, reason: '前 4 块');
        expect(harness.eventsOf(2).any(
          (e) => e[IsolateProtocol.type] == IsolateProtocol.done,
        ), isFalse);

        // 不发 ack，只发 cancel：worker 必须被独立唤醒并退出
        harness.sendCancel(2);
        await _waitUntil(
          () => events
              .any((e) => e[IsolateProtocol.type] == IsolateProtocol.cancelled),
          timeout: const Duration(seconds: 5),
          reason: 'cancel 独立唤醒',
        );
        expect(
          events.any((e) => e[IsolateProtocol.type] == IsolateProtocol.done),
          isFalse,
        );
        expect(_blocksOf(events).length, 4);

        // 新请求（1MB = 64KB + 448KB + 512KB，3 块无需 ack）应正常完成
        harness.sendRange(3, 0, 1024 * 1024);
        final events3 = harness.eventsOf(3);
        await _waitUntil(
          () => events3
              .any((e) => e[IsolateProtocol.type] == IsolateProtocol.done),
          reason: '取消后新请求完成',
        );
        final sink = BytesBuilder(copy: false);
        for (final block in _blocksOf(events3)) {
          sink.add(block[IsolateProtocol.data] as Uint8List);
        }
        expect(
          _bytesEqual(sink.takeBytes(), fixture.plaintext.sublist(0, 1024 * 1024)),
          isTrue,
        );
      } finally {
        harness.dispose();
      }
    });

    test('迟到/未知取消有界：启动前取消被墓碑拒绝，大量陈旧 cancel 不影响新请求', () async {
      final harness = _WorkerHarness();
      await harness.start(fixture: fixture);
      try {
        // 请求尚未发送前取消 → 墓碑；随后同 id 请求立即 cancelled（无数据块）
        harness.sendCancel(42);
        harness.sendRange(42, 0, 4096);
        final events = harness.eventsOf(42);
        await _waitUntil(
          () => events
              .any((e) => e[IsolateProtocol.type] == IsolateProtocol.cancelled),
          reason: '墓碑命中',
        );
        expect(_blocksOf(events), isEmpty);

        // 大量未知 id 的陈旧 cancel（超过墓碑上限 64）后，新请求仍正常
        for (int id = 1000; id < 1100; id++) {
          harness.sendCancel(id);
        }
        harness.sendRange(5000, 0, 4096);
        final events5000 = harness.eventsOf(5000);
        await _waitUntil(
          () => events5000
              .any((e) => e[IsolateProtocol.type] == IsolateProtocol.done),
          reason: '陈旧取消后新请求完成',
        );
        expect(_blocksOf(events5000).length, 1);
        final data =
            _blocksOf(events5000).first[IsolateProtocol.data] as Uint8List;
        expect(_bytesEqual(data, fixture.plaintext.sublist(0, 4096)), isTrue);
      } finally {
        harness.dispose();
      }
    });

    test('打开文件失败上报 error 而非挂起；后续请求仍可响应', () async {
      final harness = _WorkerHarness();
      await harness.start(
        fixture: fixture,
        encPathOverride: p.join(tempDir.path, 'does_not_exist.enc'),
      );
      try {
        harness.sendRange(7, 0, 1024 * 1024 + 100);
        final events7 = harness.eventsOf(7);
        await _waitUntil(
          () => events7.any(
              (e) => e[IsolateProtocol.type] == IsolateProtocol.error),
          timeout: const Duration(seconds: 5),
          reason: '打开失败 error',
        );
        expect(_blocksOf(events7), isEmpty);
        expect(
          events7.any((e) => e[IsolateProtocol.type] == IsolateProtocol.done),
          isFalse,
        );
        expect(events7.first[IsolateProtocol.message], isNotEmpty);

        harness.sendRange(8, 0, 1024);
        final events8 = harness.eventsOf(8);
        await _waitUntil(
          () => events8.any(
              (e) => e[IsolateProtocol.type] == IsolateProtocol.error),
          timeout: const Duration(seconds: 5),
          reason: '后续打开失败仍响应',
        );
      } finally {
        harness.dispose();
      }
    });

    test('截断文件短读上报 error 且不零填充；EOF 仍有剩余时同样报错', () async {
      final truncDir = await Directory.systemTemp.createTemp('sn_streaming_trunc_');
      final harness = _WorkerHarness();
      try {
        final truncatedPath = await createTruncatedEncryptedCopy(
          fixture,
          truncDir,
          truncateBytes: 1000,
        );
        await harness.start(
          fixture: fixture,
          encPathOverride: truncatedPath,
        );

        harness.sendRange(1, 0, fixture.decryptedSize);
        final events = harness.eventsOf(1);
        await _waitUntil(() => _blocksOf(events).length >= 4, reason: '前 4 块');
        harness.sendAck(1);
        await _waitUntil(
          () => events
              .any((e) => e[IsolateProtocol.type] == IsolateProtocol.error),
          timeout: const Duration(seconds: 10),
          reason: '截断 error',
        );
        final blocks = _blocksOf(events);
        expect(blocks.length, 5,
            reason: '截断处的 100KB 尾块不得以零填充假装成功发出');
        final sink = BytesBuilder(copy: false);
        for (final block in blocks) {
          sink.add(block[IsolateProtocol.data] as Uint8List);
        }
        final received = sink.takeBytes();
        expect(received.length, 64 * 1024 + 448 * 1024 + 3 * 512 * 1024);
        expect(received.length, lessThan(fixture.decryptedSize));
        expect(_bytesEqual(received, fixture.plaintext.sublist(0, received.length)),
            isTrue);
        expect(
          events.any((e) => e[IsolateProtocol.type] == IsolateProtocol.done),
          isFalse,
        );
        final error = events.firstWhere(
            (e) => e[IsolateProtocol.type] == IsolateProtocol.error);
        expect(error[IsolateProtocol.message].toString(), contains('不足'));

        // EOF 时仍有剩余（请求范围完全越过截断后的文件末尾，读到 0 字节）→ error 而非 done
        harness.sendRange(2, fixture.decryptedSize + 1024 * 1024, 4096);
        final events2 = harness.eventsOf(2);
        await _waitUntil(
          () => events2.any(
              (e) => e[IsolateProtocol.type] == IsolateProtocol.error),
          timeout: const Duration(seconds: 5),
          reason: 'EOF 报错',
        );
        expect(_blocksOf(events2), isEmpty);
        final eofError = events2.firstWhere(
            (e) => e[IsolateProtocol.type] == IsolateProtocol.error);
        expect(eofError[IsolateProtocol.message].toString(), contains('提前结束'));
      } finally {
        harness.dispose();
        try {
          await truncDir.delete(recursive: true);
        } catch (_) {
          // 忽略清理失败
        }
      }
    });
  });

  group('StreamingDecryptProxy 端到端', () {
    test('Range 解密正确、首 64KB 前缀不缓存、对齐整块缓存、一窗口一次 ack、缓存命中不再请求 worker', () async {
      final proxy = StreamingDecryptProxy();
      await proxy.start(fixture.encPath);
      try {
        final head = await _httpGet(proxy.proxyUrl, method: 'HEAD');
        expect(head.status, HttpStatus.ok);
        expect(head.contentLength, fixture.decryptedSize);
        expect(head.contentType, 'video/mp4');
        expect(head.acceptRanges, 'bytes');

        // 整段请求：覆盖 1 个完整 ack 窗口 + 2 个尾块
        final full = await _httpGet(
          proxy.proxyUrl,
          range: 'bytes=0-${fixture.decryptedSize - 1}',
        );
        expect(full.status, HttpStatus.partialContent);
        expect(full.contentLength, fixture.decryptedSize);
        expect(_bytesEqual(full.body, fixture.plaintext), isTrue,
            reason: '整段解密输出必须与明文一致');

        final session = proxy.workerSession;
        expect(session.blockCache.length, 3,
            reason: '仅 3 个 512KB 对齐整块可缓存');
        expect(session.blockCache.containsKey(0), isFalse,
            reason: '首 64KB 前缀及其补齐到边界的字节不得缓存');
        for (final index in <int>[1, 2, 3]) {
          expect(session.blockCache.containsKey(index), isTrue,
              reason: '对齐整块 $index 应缓存');
        }
        expect(session.ackSentCount, 1,
            reason: '6 个块事件只跨 1 个 4 块窗口：只允许一次 ack 信用');

        // 命中缓存块内部的小范围请求：主线程直接返回，不再经 worker
        const hitStart = 512 * 1024 + 1234;
        const hitEnd = hitStart + 5000;
        final hit = await _httpGet(
          proxy.proxyUrl,
          range: 'bytes=$hitStart-$hitEnd',
        );
        expect(hit.status, HttpStatus.partialContent);
        expect(
          _bytesEqual(
            hit.body,
            fixture.plaintext.sublist(hitStart, hitEnd + 1),
          ),
          isTrue,
        );
        expect(session.ackSentCount, 1, reason: '缓存命中不应产生 worker ack');

        // 非 512KB 对齐起点 seek：首块不超过 64KB，补齐到边界后整块才缓存
        const unalignedStart = 100 * 1024;
        const unalignedLen =
            64 * 1024 + 348 * 1024 + 2 * 512 * 1024; // 结束于 3*512KB 边界
        const unalignedEnd = unalignedStart + unalignedLen - 1;
        final unaligned = await _httpGet(
          proxy.proxyUrl,
          range: 'bytes=$unalignedStart-$unalignedEnd',
        );
        expect(unaligned.status, HttpStatus.partialContent);
        expect(
          _bytesEqual(
            unaligned.body,
            fixture.plaintext.sublist(unalignedStart, unalignedEnd + 1),
          ),
          isTrue,
          reason: '非对齐起点解密输出必须与明文一致（不得错位）',
        );
        // 客户端读满 contentLength 时服务端可能尚在完成末块 flush 后的 ack 计数，
        // 等待 session 处理完成再断言 ack 信用
        await _waitUntil(() => session.ackSentCount == 2, reason: '非对齐请求窗口 ack');
        expect(session.ackSentCount, 2,
            reason: '4 个块事件 = 1 个窗口 → 恰好新增一次 ack');
        expect(session.blockCache.containsKey(0), isFalse);
        expect(session.blockCache.containsKey(1), isTrue);
        expect(session.blockCache.containsKey(2), isTrue);
        expect(session.blockCache.containsKey(3), isTrue);
      } finally {
        await proxy.stop();
        await proxy.stop(); // 幂等
      }
      expect(proxy.workerSession.hasWorker, isFalse);
    });

    test('截断源不会以完整长度正常返回（短读失败而非零填充）', () async {
      final truncDir = await Directory.systemTemp.createTemp('sn_streaming_e2e_trunc_');
      // 先以完整文件启动代理/worker，再截断文件尾部，模拟播放期间磁盘损坏/截断
      final truncPath = p.join(truncDir.path, 'sn3_e2e_trunc.enc');
      final validBytes = await File(fixture.encPath).readAsBytes();
      await File(truncPath).writeAsBytes(validBytes, flush: true);
      final proxy = StreamingDecryptProxy();
      await proxy.start(truncPath);
      try {
        await File(truncPath).writeAsBytes(
          validBytes.sublist(0, validBytes.length - 1000),
          flush: true,
        );
        bool failed = false;
        int received = 0;
        final client = HttpClient();
        try {
          final request = await client.openUrl('GET', Uri.parse(proxy.proxyUrl));
          request.headers.set(
            HttpHeaders.rangeHeader,
            'bytes=0-${fixture.decryptedSize - 1}',
          );
          final response = await request.close();
          try {
            await for (final chunk in response) {
              received += chunk.length;
            }
          } catch (_) {
            failed = true;
          }
        } catch (_) {
          failed = true;
        } finally {
          client.close(force: true);
        }
        expect(
          failed || received < fixture.decryptedSize,
          isTrue,
          reason: '截断源不得返回完整 contentLength（禁止零填充）',
        );
        expect(received, lessThan(fixture.decryptedSize));
      } finally {
        await proxy.stop();
        try {
          await truncDir.delete(recursive: true);
        } catch (_) {
          // 忽略清理失败
        }
      }
    });
  });

  test('worker 常量与配置一致（窗口 ≤ 4、块大小 512KB、首块 64KB）', () {
    expect(streamingAckWindowSize, lessThanOrEqualTo(4));
    expect(streamingDecryptBlockSize, 512 * 1024);
    expect(streamingFirstChunkSize, 64 * 1024);
  });
}
