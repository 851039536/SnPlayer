// lib/utils/temp_file_names.dart — 临时文件命名契约（生成方与清理方共用的前缀/后缀、构造器与识别）

import 'package:path/path.dart' as p;

/// 临时文件命名契约
///
/// 播放缓存/缩略图生成过程中的临时产物统一在此命名，生成方与
/// `PlaybackCacheManager` 的孤儿清理识别共用同一份规则，避免改一边漏一边。
class TempFileNames {
  TempFileNames._();

  /// 播放缓存解密临时文件后缀（完整名：`play_xxx.mp4.{micros}.decrypting.tmp`）
  static const String decryptingSuffix = '.decrypting.tmp';

  /// 并行加解密分块临时文件后缀（完整名：`output.chunk_N.tmp`）
  static const String chunkSuffix = '.tmp';

  /// 缩略图生成临时解密视频前缀
  static const String thumbGenPrefix = 'thumbgen_';

  /// 元信息/缩略图部分解密临时文件前缀
  static const String thumbPartialPrefix = 'thumb_partial_';

  /// 视频工具临时文件前缀（解密源/处理输出，位于缓存目录，1 小时孤儿回收）
  static const String videoToolPrefix = 'vtool_';

  /// 播放缓存解密临时文件路径（微秒时间戳避免并发解密互踩）
  static String decrypting(String cachePath) =>
      '$cachePath.${DateTime.now().microsecondsSinceEpoch}$decryptingSuffix';

  /// 并行分块临时文件路径
  static String chunk(String outputPath, int index) =>
      '$outputPath.chunk_$index$chunkSuffix';

  /// 视频工具解密源临时文件路径（保留源容器扩展名供原生解复用）
  static String videoToolSource(
    String cacheDir,
    String videoId,
    String extension,
  ) {
    final ext = extension.isEmpty ? 'mp4' : extension;
    final micros = DateTime.now().microsecondsSinceEpoch;
    return p.join(cacheDir, '${videoToolPrefix}src_${videoId}_$micros.$ext');
  }

  /// 视频工具处理输出临时文件路径（MP4）
  static String videoToolOutput(String cacheDir) {
    final micros = DateTime.now().microsecondsSinceEpoch;
    return p.join(cacheDir, '${videoToolPrefix}out_$micros.mp4');
  }

  /// 缩略图生成临时解密视频路径（与 `play_*.mp4` 隔离，避免截断正在播放的缓存）
  static String thumbGen(String cacheDir, String videoId) =>
      p.join(cacheDir, '$thumbGenPrefix$videoId.mp4');

  /// 元信息/缩略图部分解密临时文件路径（微秒时间戳避免并发互踩）
  static String thumbPartial(String cacheDir, String videoId) => p.join(
      cacheDir,
      '$thumbPartialPrefix$videoId.${DateTime.now().microsecondsSinceEpoch}.mp4');

  static final RegExp _chunkPattern = RegExp(r'\.chunk_\d+\.tmp$');

  /// 文件名是否为可回收的临时产物（孤儿清理判定）
  static bool isTempName(String fileName) {
    return fileName.endsWith(decryptingSuffix) ||
        _chunkPattern.hasMatch(fileName) ||
        fileName.startsWith(thumbGenPrefix) ||
        fileName.startsWith(thumbPartialPrefix) ||
        fileName.startsWith(videoToolPrefix);
  }
}
