// lib/utils/temp_file_names.dart — 临时文件命名契约（生成方与清理方共用的前缀/后缀、构造器与识别）

import 'package:path/path.dart' as p;

/// 临时文件命名契约
///
/// 播放缓存/缩略图/视频工具/加密导入导出/元数据原子写过程中的临时产物
/// 统一在此命名，生成方与清理方共用同一份规则，避免改一边漏一边。
///
/// 新创建的临时件统一以 [appTempPrefix] 开头（在 LockVideo / UnLockVideo /
/// play_cache / thumb_cache 中都能一眼识别为应用临时件）；历史版本留下的
/// 旧命名（`play_*.decrypting.tmp`、`*.chunk_N.tmp`、`thumbgen_*`、
/// `thumb_partial_*`、`vtool_*`、`<目标>.<微秒>.tmp`）仅用于启动清理识别。
class TempFileNames {
  TempFileNames._();

  /// 应用自建临时件的统一可识别前缀
  ///
  /// 新临时件（同目录 staging、并行分块、解密临时件、缩略图临时件、视频工具
  /// 临时件）均以该前缀开头，且以 `.tmp` 或受支持的媒体扩展名结尾。
  static const String appTempPrefix = 'snplayer_tmp_';

  /// 播放缓存解密临时文件后缀（新名：`snplayer_tmp_decrypt_<token>.decrypting.tmp`）
  static const String decryptingSuffix = '.decrypting.tmp';

  /// 并行加解密分块临时文件后缀（新名：`snplayer_tmp_chunk_<hash>.chunk_N.tmp`）
  static const String chunkSuffix = '.tmp';

  /// 历史缩略图生成临时解密视频前缀（仅用于清理识别旧产物）
  static const String thumbGenPrefix = 'thumbgen_';

  /// 历史元信息/缩略图部分解密临时文件前缀（仅用于清理识别旧产物）
  static const String thumbPartialPrefix = 'thumb_partial_';

  /// 历史视频工具临时文件前缀（仅用于清理识别旧产物）
  static const String videoToolPrefix = 'vtool_';

  static int _sequence = 0;

  /// 进程内单调递增的唯一 token（微秒时间戳 + 序号，避免同一微秒内碰撞）
  static String _uniqueToken() {
    final micros = DateTime.now().microsecondsSinceEpoch;
    _sequence++;
    return '${micros}_$_sequence';
  }

  static String _safeSegment(String value, String fallback) {
    final safe = value.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    return safe.isEmpty ? fallback : safe;
  }

  /// 32 位 FNV-1a 稳定哈希（用于生成确定且不泄露原文件名的分块临时名）
  static String _stableHash(String value) {
    int hash = 0x811c9dc5;
    for (final unit in value.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  /// 目标文件同目录的 staging 临时路径（应用前缀 + 唯一 token）
  ///
  /// 供 `AtomicFileWriter` 等「先写临时件再原子 rename」流程使用；
  /// [tag] 仅用于可读性（如 `stage`、`thumb`），会被清理为安全字符。
  static String stagingSibling(String targetPath, {String tag = 'stage'}) {
    final safeTag = _safeSegment(tag, 'stage');
    final name = '$appTempPrefix${safeTag}_${_uniqueToken()}.tmp';
    return p.join(p.dirname(targetPath), name);
  }

  /// 播放缓存解密临时文件路径（与目标同目录，微秒时间戳+序号避免并发互踩）
  static String decrypting(String cachePath) {
    final name =
        '${appTempPrefix}decrypt_${_uniqueToken()}$decryptingSuffix';
    return p.join(p.dirname(cachePath), name);
  }

  /// 并行分块临时文件路径（与 [outputPath] 同目录，按输出路径稳定哈希隔离）
  static String chunk(String outputPath, int index) {
    final name = '${appTempPrefix}chunk_${_stableHash(outputPath)}'
        '.chunk_$index$chunkSuffix';
    return p.join(p.dirname(outputPath), name);
  }

  /// 视频工具解密源临时文件路径（保留源容器扩展名供原生解复用）
  static String videoToolSource(
    String cacheDir,
    String videoId,
    String extension,
  ) {
    final rawExt = extension.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    final ext = rawExt.isEmpty ? 'mp4' : rawExt;
    final safeId = _safeSegment(videoId, 'video');
    return p.join(
      cacheDir,
      '${appTempPrefix}vtool_src_${safeId}_${_uniqueToken()}.$ext',
    );
  }

  /// 视频工具处理输出临时文件路径（MP4）
  static String videoToolOutput(String cacheDir) {
    return p.join(
      cacheDir,
      '${appTempPrefix}vtool_out_${_uniqueToken()}.mp4',
    );
  }

  /// 云空间普通视频下载临时文件路径（缓存目录，保留媒体扩展名便于启动清扫识别）
  static String plainDownload(String cacheDir, String extension) {
    final rawExt = extension.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    final ext = rawExt.isEmpty ? 'mp4' : rawExt;
    return p.join(
      cacheDir,
      '${appTempPrefix}s3plain_${_uniqueToken()}.$ext',
    );
  }

  /// 缩略图生成临时解密视频路径（与 `play_*.mp4` 隔离，避免截断正在播放的缓存）
  static String thumbGen(String cacheDir, String videoId) {
    final safeId = _safeSegment(videoId, 'video');
    return p.join(
      cacheDir,
      '${appTempPrefix}thumbgen_${safeId}_${_uniqueToken()}.mp4',
    );
  }

  /// 元信息/缩略图部分解密临时文件路径（微秒时间戳避免并发互踩）
  static String thumbPartial(String cacheDir, String videoId) {
    final safeId = _safeSegment(videoId, 'video');
    return p.join(
      cacheDir,
      '${appTempPrefix}thumb_partial_${safeId}_${_uniqueToken()}.mp4',
    );
  }

  /// 缩略图原子写临时路径（thumb_cache 内，应用前缀）
  static String thumbnailStaging(String cacheDir, String videoId) {
    final safeId = _safeSegment(videoId, 'video');
    return p.join(
      cacheDir,
      '${appTempPrefix}thumb_${safeId}_${_uniqueToken()}.tmp',
    );
  }

  static final RegExp _legacyDecryptingPattern =
      RegExp(r'^play_.+\.\d+\.decrypting\.tmp$');
  static final RegExp _chunkPattern = RegExp(r'\.chunk_\d+\.tmp$');
  static final RegExp _legacyThumbGenPattern =
      RegExp(r'^thumbgen_[^/\\]+\.mp4$');
  static final RegExp _legacyThumbPartialPattern =
      RegExp(r'^thumb_partial_[^/\\]+\.mp4$');
  static final RegExp _legacyVideoToolPattern = RegExp(
    r'^vtool_(?:src|out)_[^/\\]+\.(?:mp4|m4v|mov|webm|3gp)$',
    caseSensitive: false,
  );

  /// 旧版 `FileUtils.buildTempSiblingPath` 产物：`<目标>.<微秒(10位以上)>.tmp`
  static final RegExp _legacyAtomicSiblingPattern =
      RegExp(r'^.+\.\d{10,}\.tmp$');

  static final RegExp _mediaSuffixPattern = RegExp(
    r'\.(?:mp4|m4v|mov|webm|3gp)$',
    caseSensitive: false,
  );

  /// 是否为应用新命名（统一前缀 + 临时件后缀）
  static bool _isAppTempName(String fileName) {
    if (!fileName.startsWith(appTempPrefix)) {
      return false;
    }
    final rest = fileName.substring(appTempPrefix.length);
    if (rest.endsWith('.tmp')) {
      return rest.length > '.tmp'.length;
    }
    // 视频工具源临时件保留源容器扩展名（受支持的媒体格式由视频工具校验），
    // 以 vtool_ 标记即视为应用临时件，避免非常规扩展名遗留后无法回收
    if (rest.startsWith('vtool_')) {
      return rest.length > 'vtool_'.length;
    }
    return rest.length > 4 && _mediaSuffixPattern.hasMatch(rest);
  }

  /// 文件名是否为可回收的临时产物（孤儿清理/启动清扫判定）
  ///
  /// 严格匹配新命名与历史临时命名：普通 `.tmp`、正式缓存（`play_*.mp4`）、
  /// 缩略图（`*.jpg`）、`.folders.json`/`.bak`、`.enc` 等永不命中。
  static bool isTempName(String fileName) {
    final name = p.basename(fileName);
    if (name.isEmpty) {
      return false;
    }
    if (_isAppTempName(name)) {
      return true;
    }
    return _legacyDecryptingPattern.hasMatch(name) ||
        _chunkPattern.hasMatch(name) ||
        _legacyThumbGenPattern.hasMatch(name) ||
        _legacyThumbPartialPattern.hasMatch(name) ||
        _legacyVideoToolPattern.hasMatch(name) ||
        _legacyAtomicSiblingPattern.hasMatch(name);
  }
}
