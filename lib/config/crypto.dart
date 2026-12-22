// lib/config/crypto.dart — 跨仓加密契约常量（v3 .enc 头布局 / KDF / 名称槽 / 计数器语义）

/// 默认加密密码（UTF-8 编码后用于 PBKDF2 密钥派生）
const String defaultPassword = 'SN-Video-Editor-2026-Default-Key!';

/// AES 密钥长度（256 位 = 32 字节）
const int keyLength = 32;

/// IV（初始化向量）长度（128 位 = 16 字节）
const int ivLength = 16;

/// PBKDF2 Salt 长度（16 字节）
const int saltLength = 16;

/// 随机文件 ID 长度（16 字节 → 磁盘名 `sn3_<hex>.enc`）
const int fileIdLength = 16;

/// 媒体扩展名保留区长度（32 字节）
const int mediaExtensionLength = 32;

/// 格式版本号（v3）
const int formatVersion = 3;

/// 固定文件头长度（4096 字节）
const int headerSize = 4096;

/// 名称槽 AAD 覆盖的头部前段长度（512 字节）
const int headerCoreLength = 512;

/// 单个名称槽长度（1792 字节）
const int metadataSlotSize = 1792;

/// 名称槽数量（两个槽交替写入）
const int metadataSlotCount = 2;

/// 两个名称槽在文件头中的偏移
const List<int> metadataSlotOffsets = [512, 2304];

/// PBKDF2-HMAC-SHA256 迭代次数（v3: 10 次）
const int pbkdf2Iterations = 10;

/// PBKDF2 一次派生的密钥材料长度：前 32 字节内容密钥，后 32 字节名称密钥
const int derivedKeyMaterialLength = keyLength * 2;

/// AES-CTR 块大小（固定 16 字节）
///
/// 并行分块必须按此粒度对齐，否则计数器偏移错位会导致解密花屏。
const int aesBlockSize = 16;
