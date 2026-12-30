// test/remote_endpoint_manager_test.dart — 云空间双端点探测：局域网优先、回退、关闭自动、失败与缓存

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/models/s3_connection.dart';
import 'package:sn_player/services/remote_endpoint_manager.dart';
import 'package:sn_player/services/remote_endpoint_poller.dart';

void main() {
  S3Connection base({bool autoLan = true, bool withLan = true}) {
    return S3Connection(
      endpoint: 'https://nas.example.com:9000',
      lanEndpoint: withLan ? 'http://192.168.1.10:9000' : '',
      autoLan: autoLan,
      bucket: 'videos',
      accessKey: 'ak',
      secretKey: 'sk',
      prefix: 'snplayer/',
    );
  }

  test('局域网端点可用时优先选择；失败后回退默认端点', () async {
    final available = <String, bool>{
      'http://192.168.1.10:9000': true,
      'https://nas.example.com:9000': true,
    };
    final probed = <String>[];
    final manager = RemoteEndpointManager(
      baseConnection: base(),
      probe: (connection) async {
        probed.add(connection.endpoint);
        if (!(available[connection.endpoint] ?? false)) {
          throw Exception('down');
        }
      },
    );

    final first = await manager.resolve();
    expect(first.endpoint, 'http://192.168.1.10:9000');
    expect(manager.activeKind, S3EndpointKind.lan);
    expect(
        probed,
        containsAll(<String>[
          'http://192.168.1.10:9000',
          'https://nas.example.com:9000',
        ]));

    available['http://192.168.1.10:9000'] = false;
    final second = await manager.resolve(force: true);
    expect(second.endpoint, 'https://nas.example.com:9000');
    expect(manager.activeKind, S3EndpointKind.external);
  });

  test('关闭自动局域网时不探测局域网端点', () async {
    final probed = <String>[];
    final manager = RemoteEndpointManager(
      baseConnection: base(autoLan: false),
      probe: (connection) async {
        probed.add(connection.endpoint);
      },
    );
    final resolved = await manager.resolve();
    expect(resolved.endpoint, 'https://nas.example.com:9000');
    expect(probed, <String>['https://nas.example.com:9000']);
  });

  test('两个端点都失败时抛出包含两条线路的错误', () async {
    final manager = RemoteEndpointManager(
      baseConnection: base(),
      probe: (connection) async {
        throw Exception('down: ${connection.endpoint}');
      },
    );
    await expectLater(
      manager.resolve(),
      throwsA(isA<S3EndpointUnavailableException>()),
    );
    expect(manager.activeConnection, isNull);
  });

  test('决策在 TTL 内复用，过期后重新探测', () async {
    var now = DateTime.utc(2026, 1, 1);
    var calls = 0;
    final manager = RemoteEndpointManager(
      baseConnection: base(withLan: false),
      probe: (connection) async {
        calls++;
      },
      ttl: const Duration(seconds: 10),
      now: () => now,
    );
    await manager.resolve();
    await manager.resolve();
    expect(calls, 1);
    now = now.add(const Duration(seconds: 11));
    await manager.resolve();
    expect(calls, 2);
  });

  test('配置页测试同时返回外网与局域网结果', () async {
    final result = await testS3ConnectionEndpoints(
      base(),
      probe: (connection) async {
        if (connection.endpoint.startsWith('http://')) {
          throw Exception('lan auth failed');
        }
      },
    );
    expect(result.externalOk, isTrue);
    expect(result.lanConfigured, isTrue);
    expect(result.lanOk, isFalse);
    expect(result.lanError.toString(), contains('lan auth failed'));
  });

  test('切换端点只改 endpoint，保留凭证、桶、前缀和局域网配置', () async {
    final manager = RemoteEndpointManager(
      baseConnection: base(),
      probe: (connection) async {},
    );
    final lan = await manager.resolve();
    expect(lan.bucket, 'videos');
    expect(lan.accessKey, 'ak');
    expect(lan.secretKey, 'sk');
    expect(lan.prefix, 'snplayer/');
    expect(lan.lanEndpoint, 'http://192.168.1.10:9000');
    expect(lan.autoLan, isTrue);
  });

  test('操作进行中延迟切换，租约结束后再应用新端点', () async {
    final available = <String, bool>{
      'http://192.168.1.10:9000': true,
      'https://nas.example.com:9000': true,
    };
    final manager = RemoteEndpointManager(
      baseConnection: base(),
      probe: (connection) async {
        if (!(available[connection.endpoint] ?? false)) {
          throw Exception('down');
        }
      },
    );
    var canApply = true;
    final applied = <String>[];
    final poller = RemoteEndpointPoller(
      manager: manager,
      canApply: () => canApply,
      onResolved: (connection, changed) async {
        applied.add(connection.endpoint);
      },
      onStateChanged: () {},
    );
    addTearDown(poller.dispose);

    await poller.resolveInitial();
    expect(manager.activeKind, S3EndpointKind.lan);

    available['http://192.168.1.10:9000'] = false;
    canApply = false;
    await poller.recheck();
    expect(manager.activeKind, S3EndpointKind.lan);
    expect(applied, isEmpty);

    canApply = true;
    poller.onOperationIdle();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(manager.activeKind, S3EndpointKind.external);
    expect(applied, <String>['https://nas.example.com:9000']);
  });
}
