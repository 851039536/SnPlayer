// test/s3_signing_test.dart — SigV4 官方向量、RFC3986 编码、规范查询串与连接配置归一化

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/models/s3_connection.dart';
import 'package:sn_player/services/s3/s3_signing.dart';

void main() {
  group('SigV4 官方向量', () {
    test('GET Object Range 签名与 AWS 文档一致', () {
      final signed = signRequest(
        method: 'GET',
        canonicalUri: '/test.txt',
        canonicalQuery: '',
        headers: const <String, String>{
          'host': 'examplebucket.s3.amazonaws.com',
          'range': 'bytes=0-9',
        },
        payloadHash: emptySha256Hex,
        region: 'us-east-1',
        accessKey: 'AKIAIOSFODNN7EXAMPLE',
        secretKey: 'wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY',
        now: DateTime.utc(2013, 5, 24),
      );
      expect(signed.amzDate, '20130524T000000Z');
      expect(
        signed.signedHeaders,
        'host;range;x-amz-content-sha256;x-amz-date',
      );
      expect(
        signed.authorization,
        'AWS4-HMAC-SHA256 '
        'Credential=AKIAIOSFODNN7EXAMPLE/20130524/us-east-1/s3/aws4_request, '
        'SignedHeaders=host;range;x-amz-content-sha256;x-amz-date, '
        'Signature=f0e8bdb87c964420e857bd35b5d6ed310bd44f0170aba48dd91039c6036bdb41',
      );
    });

    test('请求体哈希参与签名', () {
      final signed = signRequest(
        method: 'PUT',
        canonicalUri: '/bucket/key',
        canonicalQuery: '',
        headers: const <String, String>{
          'host': 's3.example.com',
          'content-type': 'text/plain',
        },
        payloadHash: sha256HexOfString('hello'),
        region: 'us-east-1',
        accessKey: 'ak',
        secretKey: 'sk',
        now: DateTime.utc(2026, 1, 2, 3, 4, 5),
      );
      expect(
          signed.headers['x-amz-content-sha256'], sha256HexOfString('hello'));
      expect(signed.headers['content-type'], 'text/plain');
      expect(
          signed.authorization, contains('SignedHeaders=content-type;host;'));
    });
  });

  group('RFC3986 编码', () {
    test('保留未保留字符并编码中文/空格/斜杠', () {
      expect(
        awsUriEncode('a b/中文~-_.'),
        'a%20b%2F%E4%B8%AD%E6%96%87~-_.',
      );
      expect(
        awsUriEncode('a b/中文', encodeSlash: false),
        'a%20b/%E4%B8%AD%E6%96%87',
      );
      expect(encodeKeyPath('目录/a b.enc'), '%E7%9B%AE%E5%BD%95/a%20b.enc');
    });

    test('规范查询串按键值排序且空值保留 =', () {
      final query = canonicalQueryString(<String, String>{
        'prefix': 'a b/',
        'delimiter': '/',
        'marker': 'x',
        'max-keys': '1000',
        'uploads': '',
      });
      expect(
        query,
        'delimiter=%2F&marker=x&max-keys=1000&prefix=a%20b%2F&uploads=',
      );
    });

    test('时间格式化使用 UTC', () {
      final time = DateTime.parse('2026-01-02T03:04:05+08:00');
      expect(formatAmzDate(time), '20260101T190405Z');
      expect(formatDateStamp(time), '20260101');
    });
  });

  group('S3Connection 归一化与校验', () {
    test('端点/前缀归一化', () {
      const connection = S3Connection(
        endpoint: ' http://localhost:9000/// ',
        bucket: ' my-bucket ',
        region: ' ',
        accessKey: ' ak ',
        secretKey: 'sk',
        prefix: '/videos',
      );
      expect(connection.normalizedEndpoint, 'http://localhost:9000');
      expect(connection.normalizedPrefix, 'videos/');
      expect(connection.normalizedRegion, 'us-east-1');
      expect(connection.validate(), isNull);
      expect(connection.usesPlainHttp, isTrue);
    });

    test('校验缺失字段与非法端点', () {
      expect(const S3Connection().validate(), isNotNull);
      expect(
        const S3Connection(
          endpoint: 'ftp://host',
          bucket: 'b',
          accessKey: 'a',
          secretKey: 's',
        ).validate(),
        isNotNull,
      );
      expect(
        const S3Connection(
          endpoint: 'https://host',
          bucket: 'b',
          accessKey: 'a',
          secretKey: 's',
          prefix: 'a/../b',
        ).validate(),
        isNotNull,
      );
    });

    test('非敏感 JSON 不包含凭证', () {
      const connection = S3Connection(
        endpoint: 'https://host',
        bucket: 'b',
        accessKey: 'secret-ak',
        secretKey: 'secret-sk',
      );
      final json = connection.toJson();
      expect(json.containsKey('accessKey'), isFalse);
      expect(json.containsKey('secretKey'), isFalse);
      expect(json.toString(), isNot(contains('secret-sk')));
    });
  });
}
