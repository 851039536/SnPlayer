// lib/utils/enc_v3_format.dart — SN 加密文件 v3 字节格式（4096 头 / 64B KDF / 双 AES-GCM 名称槽）

import 'dart:convert';
import 'dart:typed_data';

import 'package:pointycastle/api.dart';
import 'package:pointycastle/block/aes.dart';
import 'package:pointycastle/block/modes/gcm.dart';

import '../config/crypto.dart';
import 'crypto_utils.dart';
import 'enc_v3_types.dart';

export 'enc_v3_types.dart';

/// v3 格式纯函数（无 Flutter / Isolate 依赖）
class EncV3Format {
  EncV3Format._();

  static const List<int> magic = [
    0x53,
    0x4E,
    0x45,
    0x4E,
    0x43,
    0x33,
    0x0D,
    0x0A
  ];
  static const int _metadataNonceLength = 12;
  static const int _metadataTagLength = 16;
  static const int _metadataCiphertextLength =
      metadataSlotSize - _metadataNonceLength - 4 - _metadataTagLength;
  static const int _metadataRecordLength =
      _metadataCiphertextLength - _metadataTagLength;
  static const int _metadataRecordHeaderLength = 24;
  static const int _maxDisplayNameBytes =
      _metadataRecordLength - _metadataRecordHeaderLength;
  static const int _maxSafeInteger = 9007199254740991;

  static const int _offsetVersion = 8;
  static const int _offsetHeaderLength = 12;
  static const int _offsetKeyMode = 16;
  static const int _offsetPlaintextSize = 24;
  static const int _offsetFileId = 32;
  static const int _offsetSalt = 48;
  static const int _offsetIv = 64;
  static const int _offsetMediaExtension = 80;

  /// 解析并校验 v3 头；[fileSize] 必须等于 4096 + 明文长度
  static V3Header parse(Uint8List header, int fileSize) {
    if (fileSize < headerSize) {
      throw const V3FormatException('FILE_TOO_SHORT', '文件太短，不包含完整的加密头');
    }
    if (header.length < headerSize) {
      throw const V3FormatException('FILE_TOO_SHORT', '未能读取完整的加密头');
    }
    for (int i = 0; i < magic.length; i++) {
      if (header[i] != magic[i]) {
        throw const V3FormatException(
            'UNSUPPORTED_FORMAT', '不是受支持的 SN v3 加密文件');
      }
    }
    final data = ByteData.sublistView(header);
    final version = data.getUint32(_offsetVersion, Endian.big);
    if (version != formatVersion) {
      throw V3FormatException('UNSUPPORTED_FORMAT', '不支持的加密格式版本 $version');
    }
    if (data.getUint32(_offsetHeaderLength, Endian.big) != headerSize) {
      throw const V3FormatException('INVALID_FILE', '加密头长度无效');
    }
    final keyModeByte = header[_offsetKeyMode];
    if (keyModeByte != 0 && keyModeByte != 1) {
      throw const V3FormatException('INVALID_FILE', '加密头密钥模式无效');
    }
    final plainBig = data.getUint64(_offsetPlaintextSize, Endian.big);
    if (plainBig < 0 || plainBig > _maxSafeInteger) {
      throw const V3FormatException('INVALID_FILE', '加密文件明文大小超出支持范围');
    }
    if (fileSize != headerSize + plainBig) {
      throw const V3FormatException('INVALID_FILE', '加密文件长度与头部不一致');
    }
    final extension = _parseExtension(header);
    return V3Header(
      keyMode: keyModeByte == 0 ? V3KeyMode.defaultKey : V3KeyMode.password,
      plaintextSize: plainBig,
      fileId: Uint8List.fromList(
          header.sublist(_offsetFileId, _offsetFileId + fileIdLength)),
      salt: Uint8List.fromList(
          header.sublist(_offsetSalt, _offsetSalt + saltLength)),
      iv: Uint8List.fromList(header.sublist(_offsetIv, _offsetIv + ivLength)),
      mediaExtension: extension,
      bytes: Uint8List.fromList(header.sublist(0, headerSize)),
    );
  }

  /// 构建 v3 头（零名称槽；随机值可注入便于固定向量测试）
  static V3Header build({
    required int plaintextSize,
    required String mediaExtension,
    required String password,
    V3KeyMode? keyMode,
    Uint8List? fileId,
    Uint8List? salt,
    Uint8List? iv,
  }) {
    if (plaintextSize < 0 || plaintextSize > _maxSafeInteger) {
      throw ArgumentError.value(plaintextSize, 'plaintextSize', '明文大小无效');
    }
    if (password.isEmpty) {
      throw ArgumentError.value(password, 'password', '解密密码不能为空');
    }
    final id = fileId ?? CryptoUtils.generateRandomBytes(fileIdLength);
    final saltBytes = salt ?? CryptoUtils.generateRandomBytes(saltLength);
    final ivBytes = iv ?? CryptoUtils.generateRandomBytes(ivLength);
    if (id.length != fileIdLength ||
        saltBytes.length != saltLength ||
        ivBytes.length != ivLength) {
      throw ArgumentError('加密头随机值长度无效');
    }
    final bytes = Uint8List(headerSize);
    bytes.setRange(0, magic.length, magic);
    final data = ByteData.sublistView(bytes);
    data.setUint32(_offsetVersion, formatVersion, Endian.big);
    data.setUint32(_offsetHeaderLength, headerSize, Endian.big);
    final mode = keyMode ??
        (password == defaultPassword
            ? V3KeyMode.defaultKey
            : V3KeyMode.password);
    bytes[_offsetKeyMode] = mode == V3KeyMode.defaultKey ? 0 : 1;
    data.setUint64(_offsetPlaintextSize, plaintextSize, Endian.big);
    bytes.setRange(_offsetFileId, _offsetFileId + fileIdLength, id);
    bytes.setRange(_offsetSalt, _offsetSalt + saltLength, saltBytes);
    bytes.setRange(_offsetIv, _offsetIv + ivLength, ivBytes);
    bytes.setRange(
      _offsetMediaExtension,
      _offsetMediaExtension + mediaExtensionLength,
      _extensionBytes(mediaExtension),
    );
    return parse(bytes, headerSize + plaintextSize);
  }

  /// PBKDF2-HMAC-SHA256（UTF-8 密码，10 次）→ 前 32 内容密钥 + 后 32 名称密钥
  static V3Keys deriveKeys(String password, Uint8List salt) {
    final passwordBytes = Uint8List.fromList(utf8.encode(password));
    if (passwordBytes.isEmpty) {
      throw const V3FormatException('INVALID_PASSWORD', '解密密码不能为空');
    }
    if (salt.length != saltLength) {
      throw const V3FormatException('INVALID_FILE', '加密头中的 Salt 长度无效');
    }
    final material = CryptoUtils.deriveKeyFromPassword(
      passwordBytes,
      salt,
      keyLen: derivedKeyMaterialLength,
    );
    return V3Keys(
      contentKey: Uint8List.sublistView(material, 0, keyLength),
      metadataKey:
          Uint8List.sublistView(material, keyLength, derivedKeyMaterialLength),
    );
  }

  static String fileIdHex(Uint8List fileId) {
    return v3FileIdHex(fileId);
  }

  /// 显示名称只是标签：非空、不含 NUL、UTF-8 ≤1720 字节
  static String validateDisplayName(String displayName) {
    if (displayName.isEmpty) {
      throw const V3FormatException('INVALID_METADATA', '显示名称不能为空');
    }
    if (displayName.contains('\u0000')) {
      throw const V3FormatException('INVALID_METADATA', '显示名称包含无效字符');
    }
    if (utf8.encode(displayName).length > _maxDisplayNameBytes) {
      throw const V3FormatException('INVALID_METADATA', '显示名称过长');
    }
    return displayName;
  }

  /// 逐一验证两个名称槽，返回认证通过且 generation 最大的记录
  static V3Metadata? readMetadataFromHeader(
      Uint8List header, Uint8List metadataKey) {
    if (header.length < headerSize || metadataKey.length != keyLength) {
      return null;
    }
    V3Metadata? latest;
    for (int slotIndex = 0; slotIndex < metadataSlotCount; slotIndex++) {
      final offset = metadataSlotOffsets[slotIndex];
      final slot =
          Uint8List.sublistView(header, offset, offset + metadataSlotSize);
      final candidate = _decryptSlot(header, metadataKey, slotIndex, slot);
      if (candidate != null &&
          (latest == null || candidate.generation > latest.generation)) {
        latest = candidate;
      }
    }
    return latest;
  }

  /// 写入初始名称槽（槽 0，generation 1）；[nonce] 仅测试向量注入
  static V3InitialMetadata initialMetadataSlots(
    Uint8List header,
    Uint8List metadataKey,
    String displayName,
    int createdAtMs, {
    Uint8List? nonce,
  }) {
    validateDisplayName(displayName);
    _validateCreatedAt(createdAtMs);
    final slots = Uint8List(metadataSlotSize * metadataSlotCount);
    final slot = _encryptSlot(
      header,
      metadataKey,
      0,
      1,
      displayName,
      createdAtMs,
      nonce ?? CryptoUtils.generateRandomBytes(_metadataNonceLength),
    );
    slots.setRange(0, metadataSlotSize, slot);
    return V3InitialMetadata(
      slots: slots,
      metadata: V3Metadata(
        displayName: displayName,
        createdAtMs: createdAtMs,
        generation: 1,
        slotIndex: 0,
      ),
    );
  }

  /// 构建下一个名称槽写入（写另一个槽，generation+1，保留创建时间）
  static V3MetadataUpdate nextMetadataUpdate(
    Uint8List header,
    Uint8List metadataKey,
    V3Metadata current,
    String displayName, {
    Uint8List? nonce,
  }) {
    validateDisplayName(displayName);
    if (current.generation <= 0 || current.generation >= 0xFFFFFFFF) {
      throw const V3FormatException('INVALID_METADATA', '名称版本号无效或已用尽');
    }
    final slotIndex = current.slotIndex == 0 ? 1 : 0;
    final generation = current.generation + 1;
    final bytes = _encryptSlot(
      header,
      metadataKey,
      slotIndex,
      generation,
      displayName,
      current.createdAtMs,
      nonce ?? CryptoUtils.generateRandomBytes(_metadataNonceLength),
    );
    return V3MetadataUpdate(
      displayName: displayName,
      createdAtMs: current.createdAtMs,
      generation: generation,
      slotIndex: slotIndex,
      offset: metadataSlotOffsets[slotIndex],
      bytes: bytes,
    );
  }

  // --- 内部实现 ---

  static List<int> _extensionBytes(String extension) {
    final normalized = extension.toLowerCase();
    if (!RegExp(r'^[a-z0-9]{1,16}$').hasMatch(normalized)) {
      throw const V3FormatException(
          'INVALID_FILE', '媒体扩展名只能包含 1 至 16 位小写字母或数字');
    }
    final bytes = Uint8List(mediaExtensionLength);
    for (int i = 0; i < normalized.length; i++) {
      bytes[i] = normalized.codeUnitAt(i);
    }
    return bytes;
  }

  static String _parseExtension(Uint8List header) {
    const end = _offsetMediaExtension + mediaExtensionLength;
    var zeroAt = -1;
    for (int i = _offsetMediaExtension; i < end; i++) {
      if (header[i] == 0) {
        zeroAt = i;
        break;
      }
    }
    final extEnd = zeroAt < 0 ? end : zeroAt;
    final buffer = StringBuffer();
    for (int i = _offsetMediaExtension; i < extEnd; i++) {
      buffer.writeCharCode(header[i]);
    }
    final extension = buffer.toString().toLowerCase();
    if (!RegExp(r'^[a-z0-9]{1,16}$').hasMatch(extension)) {
      throw const V3FormatException('INVALID_FILE', '加密头媒体扩展名无效');
    }
    return extension;
  }

  static void _validateCreatedAt(int createdAtMs) {
    if (createdAtMs < 0 || createdAtMs > _maxSafeInteger) {
      throw const V3FormatException('INVALID_METADATA', '创建时间无效');
    }
  }

  static Uint8List _metadataAad(
    Uint8List header,
    int slotIndex,
    int generation,
    Uint8List nonce,
  ) {
    final aad = Uint8List(headerCoreLength + 1 + 4 + _metadataNonceLength);
    aad.setRange(0, headerCoreLength, header);
    final data = ByteData.sublistView(aad);
    data.setUint8(headerCoreLength, slotIndex);
    data.setUint32(headerCoreLength + 1, generation, Endian.big);
    aad.setRange(headerCoreLength + 5, aad.length, nonce);
    return aad;
  }

  static Uint8List _encodeRecord(String displayName, int createdAtMs) {
    final name = utf8.encode(displayName);
    const recordLength = _metadataRecordLength;
    final record = Uint8List(recordLength);
    record.setRange(0, 4, const [0x4E, 0x4D, 0x30, 0x31]); // NM01
    final data = ByteData.sublistView(record);
    data.setUint16(4, 1, Endian.big);
    data.setUint32(8, name.length, Endian.big);
    data.setUint64(12, createdAtMs, Endian.big);
    record.setRange(_metadataRecordHeaderLength,
        _metadataRecordHeaderLength + name.length, name);
    return record;
  }

  static V3Metadata _decodeRecord(
      Uint8List record, int generation, int slotIndex) {
    if (record.length != _metadataRecordLength ||
        record[0] != 0x4E ||
        record[1] != 0x4D ||
        record[2] != 0x30 ||
        record[3] != 0x31) {
      throw const V3FormatException('INVALID_METADATA', '名称记录格式无效');
    }
    final data = ByteData.sublistView(record);
    if (data.getUint16(4, Endian.big) != 1) {
      throw const V3FormatException('INVALID_METADATA', '名称记录版本无效');
    }
    final nameLength = data.getUint32(8, Endian.big);
    if (nameLength < 1 || nameLength > _maxDisplayNameBytes) {
      throw const V3FormatException('INVALID_METADATA', '名称长度无效');
    }
    final createdBig = data.getUint64(12, Endian.big);
    if (createdBig < 0 || createdBig > _maxSafeInteger) {
      throw const V3FormatException('INVALID_METADATA', '名称创建时间无效');
    }
    final name = utf8.decode(
      record.sublist(
        _metadataRecordHeaderLength,
        _metadataRecordHeaderLength + nameLength,
      ),
      allowMalformed: false,
    );
    validateDisplayName(name);
    return V3Metadata(
      displayName: name,
      createdAtMs: createdBig,
      generation: generation,
      slotIndex: slotIndex,
    );
  }

  static Uint8List _encryptSlot(
    Uint8List header,
    Uint8List metadataKey,
    int slotIndex,
    int generation,
    String displayName,
    int createdAtMs,
    Uint8List nonce,
  ) {
    if (metadataKey.length != keyLength) {
      throw ArgumentError('名称密钥长度无效');
    }
    if (slotIndex < 0 || slotIndex >= metadataSlotCount) {
      throw ArgumentError('名称槽序号无效');
    }
    if (generation < 1 || generation > 0xFFFFFFFF) {
      throw ArgumentError('名称版本号无效');
    }
    if (nonce.length != _metadataNonceLength) {
      throw ArgumentError('名称 nonce 长度无效');
    }
    final record = _encodeRecord(displayName, createdAtMs);
    final aad = _metadataAad(header, slotIndex, generation, nonce);
    final cipher = GCMBlockCipher(AESEngine())
      ..init(
        true,
        AEADParameters(
            KeyParameter(metadataKey), _metadataTagLength * 8, nonce, aad),
      );
    final sealed = cipher.process(record);
    if (sealed.length != _metadataCiphertextLength) {
      throw StateError('名称槽密文长度异常');
    }
    final slot = Uint8List(metadataSlotSize);
    slot.setRange(0, _metadataNonceLength, nonce);
    ByteData.sublistView(slot)
        .setUint32(_metadataNonceLength, generation, Endian.big);
    slot.setRange(16, 16 + sealed.length, sealed);
    return slot;
  }

  static V3Metadata? _decryptSlot(
    Uint8List header,
    Uint8List metadataKey,
    int slotIndex,
    Uint8List slot,
  ) {
    if (metadataKey.length != keyLength || slot.length != metadataSlotSize) {
      return null;
    }
    final generation = ByteData.sublistView(slot).getUint32(12, Endian.big);
    if (generation == 0) {
      return null;
    }
    final nonce = Uint8List.sublistView(slot, 0, _metadataNonceLength);
    final sealed =
        Uint8List.sublistView(slot, 16, 16 + _metadataCiphertextLength);
    try {
      final aad = _metadataAad(header, slotIndex, generation, nonce);
      final decipher = GCMBlockCipher(AESEngine())
        ..init(
          false,
          AEADParameters(
              KeyParameter(metadataKey), _metadataTagLength * 8, nonce, aad),
        );
      final record = decipher.process(sealed);
      return _decodeRecord(record, generation, slotIndex);
    } catch (_) {
      return null;
    }
  }
}
