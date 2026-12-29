// test/encrypted_file_naming_test.dart — v3 磁盘短名与历史缩略图后缀识别单测

import 'package:flutter_test/flutter_test.dart';
import 'package:sn_player/utils/encrypted_file_naming.dart';

void main() {
  test('v3 磁盘名使用随机 fileId hex：sn3_<hex>.enc', () {
    expect(
      EncryptedFileNaming.v3FileName('00112233445566778899aabbccddeeff'),
      'sn3_00112233445566778899aabbccddeeff.enc',
    );
    expect(EncryptedFileNaming.v3FileName('abcdef').startsWith('sn3_'), isTrue);
    expect(EncryptedFileNaming.v3FileName('abcdef').endsWith('.enc'), isTrue);
  });

  test('isLegacyThumbPath 只识别 .tenc 结尾的旧缩略图', () {
    expect(EncryptedFileNaming.isLegacyThumbPath('/a/sn3_abc.tenc'), isTrue);
    expect(EncryptedFileNaming.isLegacyThumbPath('/a/sn3_abc.enc'), isFalse);
    expect(EncryptedFileNaming.isLegacyThumbPath('/a/tenc.mp4'), isFalse);
  });
}
