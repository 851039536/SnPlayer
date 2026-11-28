// lib/config/crypto.dart — 跨仓加密契约常量（.enc 文件头布局 / KDF / 计数器语义，两端共用，禁止单端修改）

/// 默认加密密码（UTF-8 编码后用于 PBKDF2 密钥派生）
const String defaultPassword = 'SN-Video-Editor-2026-Default-Key!';

/// AES 密钥长度（256 位 = 32 字节）
const int keyLength = 32;

/// IV（初始化向量）长度（128 位 = 16 字节）
const int ivLength = 16;

/// PBKDF2 Salt 长度（16 字节）
const int saltLength = 16;

/// 加密文件头总长度（IV + Salt + 保留字段 = 64 字节）
const int headerSize = 64;

/// 格式版本号（v2: 0x02）
const int versionByte = 0x02;

/// 版本号在文件头中的偏移量
const int versionOffset = 32;

/// 保留字段长度（31 字节，全零）
const int reservedSize = 31;

/// PBKDF2 迭代次数（v2: 10 次）
///
/// 固定密码场景下安全性靠密码本身强度，迭代次数设为 10 以减少派生开销。
/// 若改为用户自定义密码，应提升至 100,000 次以上。
const int pbkdf2Iterations = 10;

/// PBKDF2 Salt 在文件头中的偏移量
const int saltOffset = 16;

/// 密文数据在文件中的起始偏移量
const int ciphertextOffset = 64;

/// AES-CTR 块大小（固定 16 字节）
///
/// 并行分块必须按此粒度对齐，否则计数器偏移错位会导致解密花屏。
const int aesBlockSize = 16;
