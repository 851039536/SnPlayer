// test/native_crypto_accelerator_test.dart — 原生加速通道契约测试（计数器/偏移换算、参数透传、超时取消）

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/config/crypto.dart';
import 'package:sn_player/services/native_crypto_accelerator.dart';
import 'package:sn_player/utils/crypto_utils.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.snplayer.sn_player/file');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late List<MethodCall> calls;
  late Future<dynamic> Function(MethodCall call)? responder;

  setUp(() {
    calls = <MethodCall>[];
    responder = null;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      final custom = responder;
      if (custom != null) {
        return custom(call);
      }
      return null;
    });
  });

  tearDown(() {
    responder = null;
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('readRange 把明文偏移换算为对齐密文偏移、跳过字节与递增计数器', () async {
    final key = Uint8List.fromList(List<int>.generate(32, (i) => i));
    final iv = Uint8List.fromList(List<int>.generate(16, (i) => i));
    final expected = Uint8List.fromList(<int>[9, 8, 7]);
    responder = (call) async {
      expect(call.method, 'cryptoReadRange');
      return expected;
    };

    final actual = await NativeCryptoAccelerator().readRange(
      encPath: '/tmp/a.enc',
      key: key,
      iv: iv,
      plaintextOffset: 19,
      length: 23,
    );

    expect(actual, expected);
    final args = calls.single.arguments as Map<Object?, Object?>;
    expect(args['cipherOffset'], headerSize + 16);
    expect(args['skipBytes'], 3);
    expect(args['length'], 23);
    expect(
      args['counterIv'],
      CryptoUtils.incrementCounter(iv, 1),
    );
  });

  test('processFile 透传偏移/文件头并返回完成', () async {
    final key = Uint8List(32);
    final iv = Uint8List(16);
    final header = Uint8List.fromList(<int>[1, 2, 3]);
    await NativeCryptoAccelerator().processFile(
      taskId: 'task-1',
      inputPath: '/in.mp4',
      outputPath: '/out.enc',
      key: key,
      counterIv: iv,
      inputOffset: 0,
      writeOffset: headerSize,
      length: 100,
      header: header,
      timeout: const Duration(seconds: 5),
      timeoutMessage: 'timeout',
    );
    final args = calls.single.arguments as Map<Object?, Object?>;
    expect(calls.single.method, 'cryptoProcessFile');
    expect(args['taskId'], 'task-1');
    expect(args['inputOffset'], 0);
    expect(args['writeOffset'], headerSize);
    expect(args['length'], 100);
    expect(args['header'], header);
  });

  test('processFile 超时后发送取消请求并抛出 TimeoutException', () async {
    final pending = Completer<dynamic>();
    responder = (call) {
      if (call.method == 'cryptoProcessFile') {
        return pending.future;
      }
      expect(call.method, 'cryptoCancelFile');
      return Future<dynamic>.value(true);
    };

    await expectLater(
      NativeCryptoAccelerator().processFile(
        taskId: 'task-timeout',
        inputPath: '/in.mp4',
        outputPath: '/out.enc',
        key: Uint8List(32),
        counterIv: Uint8List(16),
        inputOffset: 0,
        writeOffset: 0,
        length: 10,
        timeout: const Duration(milliseconds: 30),
        timeoutMessage: 'native timeout',
      ),
      throwsA(isA<TimeoutException>().having(
        (e) => e.message,
        'message',
        'native timeout',
      )),
    );
    expect(calls.map((c) => c.method), <String>[
      'cryptoProcessFile',
      'cryptoCancelFile',
    ]);
    final cancelArgs = calls.last.arguments as Map<Object?, Object?>;
    expect(cancelArgs['taskId'], 'task-timeout');
  });

  test('effectiveTimeout：大文件按 1MB/s 缩放，小文件/部分解密保持传入值', () {
    const fiveMin = Duration(minutes: 5);
    expect(
      NativeCryptoAccelerator.effectiveTimeout(
        30 * 1024 * 1024,
        const Duration(seconds: 30),
      ),
      const Duration(seconds: 30),
    );
    expect(
      NativeCryptoAccelerator.effectiveTimeout(1024 * 1024 * 1024, fiveMin),
      const Duration(seconds: 60 + 1024),
    );
    expect(
      NativeCryptoAccelerator.effectiveTimeout(
        64 * 1024 * 1024,
        const Duration(hours: 1),
      ),
      const Duration(hours: 1),
    );
  });
}
