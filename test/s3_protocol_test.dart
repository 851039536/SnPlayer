// test/s3_protocol_test.dart — S3 XML 解析（ListObjects/错误/multipart）与请求体构造

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/services/s3/s3_protocol.dart';

void main() {
  group('ListObjects XML', () {
    test('解析 Contents/CommonPrefixes/转义实体与分页标记', () {
      const xml = '''<?xml version="1.0" encoding="UTF-8"?>
<ListBucketResult xmlns="http://s3.amazonaws.com/doc/2006-03-01/">
  <Name>bucket</Name>
  <Prefix>videos/</Prefix>
  <IsTruncated>true</IsTruncated>
  <NextMarker>videos/a&amp;b.enc</NextMarker>
  <Contents>
    <Key>videos/a&amp;b.enc</Key>
    <LastModified>2026-01-02T03:04:05.000Z</LastModified>
    <ETag>&quot;etag-1&quot;</ETag>
    <Size>123</Size>
  </Contents>
  <Contents><Key>videos/</Key><Size>0</Size></Contents>
  <CommonPrefixes><Prefix>videos/sub</Prefix></CommonPrefixes>
  <CommonPrefixes><Prefix>videos/other/</Prefix></CommonPrefixes>
</ListBucketResult>''';
      final page = parseListObjectsXml(xml, prefix: 'videos/');
      expect(page.isTruncated, isTrue);
      expect(page.nextMarker, 'videos/a&b.enc');
      expect(page.files, hasLength(1));
      expect(page.files.single.key, 'videos/a&b.enc');
      expect(page.files.single.size, 123);
      expect(page.files.single.etag, 'etag-1');
      expect(page.files.single.lastModified, DateTime.utc(2026, 1, 2, 3, 4, 5));
      expect(page.folders, <String>['videos/sub/', 'videos/other/']);
    });

    test('截断且无 NextMarker 时回退最后 key/前缀', () {
      const xml = '''<ListBucketResult>
  <IsTruncated>true</IsTruncated>
  <Contents><Key>a/1.enc</Key><Size>1</Size></Contents>
  <Contents><Key>a/2.enc</Key><Size>2</Size></Contents>
</ListBucketResult>''';
      final page = parseListObjectsXml(xml, prefix: 'a/');
      expect(page.nextMarker, 'a/2.enc');

      const folderOnly = '''<ListBucketResult>
  <IsTruncated>true</IsTruncated>
  <CommonPrefixes><Prefix>a/sub/</Prefix></CommonPrefixes>
</ListBucketResult>''';
      expect(
          parseListObjectsXml(folderOnly, prefix: 'a/').nextMarker, 'a/sub/');
    });

    test('非法 XML 抛出 S3ProtocolException', () {
      expect(
        () => parseListObjectsXml('<not-xml', prefix: ''),
        throwsA(isA<S3ProtocolException>()),
      );
      expect(
        () => parseListObjectsXml('', prefix: ''),
        throwsA(isA<S3ProtocolException>()),
      );
    });
  });

  group('错误与 multipart', () {
    test('解析错误 XML 并判断方法不支持', () {
      final info = parseS3ErrorXml(
        '<Error><Code>NotImplemented</Code><Message>nope</Message></Error>',
      );
      expect(info.code, 'NotImplemented');
      expect(info.message, 'nope');
      final ex = buildS3RequestException(
        operation: '列举目录',
        statusCode: 501,
        body:
            '<Error><Code>NotImplemented</Code><Message>nope</Message></Error>',
      );
      expect(ex.isMethodUnsupported, isTrue);
      expect(ex.toString(), contains('列举目录'));
      expect(ex.toString(), contains('HTTP 501'));
    });

    test('UploadId/ETag 解析', () {
      expect(
        parseUploadIdXml(
            '<InitiateMultipartUploadResult><UploadId>u1</UploadId></InitiateMultipartUploadResult>'),
        'u1',
      );
      expect(
          parseEtagXml('<PartResult><ETag>"abc"</ETag></PartResult>'), 'abc');
      expect(
          () => parseUploadIdXml('<X/>'), throwsA(isA<S3ProtocolException>()));
    });

    test('CompleteMultipartUpload 请求体与 200 内嵌错误', () {
      final body =
          buildCompleteMultipartBody(const <({int partNumber, String etag})>[
        (partNumber: 1, etag: 'e1'),
        (partNumber: 2, etag: 'e"2&'),
      ]);
      expect(body,
          contains('<PartNumber>1</PartNumber><ETag>&quot;e1&quot;</ETag>'));
      expect(body, contains('e&quot;2&amp;'));
      expect(() => ensureCompleteMultipartOk(body), returnsNormally);
      expect(
        () => ensureCompleteMultipartOk(
          '<?xml version="1.0"?><Error><Code>InternalError</Code><Message>boom</Message></Error>',
        ),
        throwsA(isA<S3ProtocolException>()),
      );
    });
  });
}
