// test/s3_connection_test.dart — S3 连接模型：双端点 JSON 兼容、校验与端点替换

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/models/s3_connection.dart';

void main() {
  const connection = S3Connection(
    endpoint: 'https://nas.example.com:9000/',
    lanEndpoint: 'http://192.168.1.10:9000/',
    autoLan: false,
    bucket: ' videos ',
    accessKey: ' ak ',
    secretKey: 'sk',
    prefix: '/snplayer',
  );

  test('双端点字段可往返 JSON，旧配置缺字段时兼容', () {
    final json = connection.toJson(includeSecrets: true);
    final restored = S3Connection.fromJson(json);
    expect(restored.lanEndpoint, 'http://192.168.1.10:9000');
    expect(restored.autoLan, isFalse);
    expect(restored.normalizedLanEndpoint, 'http://192.168.1.10:9000');

    final legacy = S3Connection.fromJson(<String, dynamic>{
      'endpoint': 'https://old.example.com',
      'bucket': 'b',
      'accessKey': 'a',
      'secretKey': 's',
    });
    expect(legacy.lanEndpoint, isEmpty);
    expect(legacy.autoLan, isTrue);
    expect(legacy.usesAutoLan, isFalse);
  });

  test('校验双端点格式、重复端点与 URL 用户信息', () {
    expect(connection.validate(), isNull);
    expect(
      connection.copyWith(lanEndpoint: connection.endpoint).validate(),
      '局域网端点不能与服务端点相同',
    );
    expect(
      connection.copyWith(lanEndpoint: 'ftp://192.168.1.10').validate(),
      contains('局域网端点格式'),
    );
    expect(
      connection
          .copyWith(endpoint: 'https://user:pass@nas.example.com')
          .validate(),
      contains('不应包含用户名或密码'),
    );
  });

  test('替换生效端点保留其余配置，前缀与基名工具复用一致', () {
    final lan = connection.withEndpoint(connection.normalizedLanEndpoint);
    expect(lan.endpoint, 'http://192.168.1.10:9000');
    expect(lan.lanEndpoint, connection.lanEndpoint);
    expect(lan.autoLan, isFalse);
    expect(lan.normalizedPrefix, 'snplayer/');
    expect(connection.usesPlainHttp, isFalse);
    expect(connection.lanUsesPlainHttp, isTrue);
  });
}
