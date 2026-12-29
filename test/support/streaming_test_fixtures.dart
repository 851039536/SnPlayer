// test/support/streaming_test_fixtures.dart — 流式解密测试夹具（真实 v3 加密文件 + 确定性明文 + 截断副本）

import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sn_player/services/crypto_service.dart';

/// 真实加密夹具：明文 + 对应 v3 .enc 路径 + 内容密钥/IV
class StreamingFixture {
  final String encPath;
  final Uint8List plaintext;
  final Uint8List key;
  final Uint8List iv;

  const StreamingFixture({
    required this.encPath,
    required this.plaintext,
    required this.key,
    required this.iv,
  });

  int get decryptedSize => plaintext.length;
}

/// 确定性字节模式（非全零、逐字节可区分）
Uint8List deterministicPlaintext(int size) {
  final data = Uint8List(size);
  for (int i = 0; i < size; i++) {
    data[i] = (i * 73 + (i >> 8) * 19 + 11) & 0xFF;
  }
  return data;
}

/// 在 [dir] 中创建一个真实 v3 加密夹具（默认密钥，v3 头 4096B + CT 密文）
Future<StreamingFixture> createEncryptedFixture(
  Directory dir, {
  required int size,
  String name = 'fixture',
}) async {
  if (!await dir.exists()) {
    await dir.create(recursive: true);
  }
  final plainPath = p.join(dir.path, '$name.mp4');
  final encPath = p.join(dir.path, 'sn3_$name.enc');
  final plaintext = deterministicPlaintext(size);
  await File(plainPath).writeAsBytes(plaintext, flush: true);
  await CryptoService.encryptFile(
    plainPath,
    encPath,
    displayName: '$name.mp4',
    mediaExtension: 'mp4',
  );
  final info = await CryptoService.getEncryptedFileInfo(encPath);
  return StreamingFixture(
    encPath: encPath,
    plaintext: plaintext,
    key: info.key,
    iv: info.iv,
  );
}

/// 复制加密文件并截断 [truncateBytes] 字节尾部（模拟磁盘损坏/截断）
Future<String> createTruncatedEncryptedCopy(
  StreamingFixture fixture,
  Directory dir, {
  required int truncateBytes,
  String name = 'truncated',
}) async {
  final bytes = await File(fixture.encPath).readAsBytes();
  final keep = bytes.length - truncateBytes;
  if (keep <= 0) {
    throw ArgumentError('truncateBytes 过大');
  }
  final path = p.join(dir.path, 'sn3_$name.enc');
  await File(path).writeAsBytes(bytes.sublist(0, keep), flush: true);
  return path;
}
