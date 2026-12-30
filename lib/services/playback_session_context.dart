// lib/services/playback_session_context.dart — 播放会话上下文（本地文件/云端对象分别提供读头、解锁、播放源控制器）

import '../utils/enc_v3_types.dart';
import 'playback_source_controller.dart';
import 'playback_source_resolver.dart';
import 'v3_file_service.dart';
import 'v3_header_reader.dart';

/// 播放会话上下文
///
/// 把播放会话与「本地 encPath」解耦：本地上下文保持原三段式播放与密码解锁
/// 行为；远端上下文读取内存中的远端文件头、通过远端服务解锁并仅提供流式代理。
abstract class PlaybackSessionContext {
  /// 传给源控制器的 sourceId（本地为 encPath，远端为对象 key/播放标识）
  String get sourceId;

  PlaybackSourceController get controller;

  /// 读取 v3 文件头（本地读文件；远端返回已解析头；普通视频返回 null）
  Future<V3Header?> readHeader();

  /// 校验密码并更新本次运行解锁缓存；返回错误文案，成功返回 null
  Future<String?> unlock(String password);

  /// 释放上下文持有的密钥/资源（幂等）
  Future<void> dispose() async {}
}

/// 本地加密文件播放上下文（与改造前行为完全一致）
class LocalPlaybackSessionContext implements PlaybackSessionContext {
  LocalPlaybackSessionContext(
    this.sourceId, {
    PlaybackSourceResolver? resolver,
  }) : _controller = resolver ?? PlaybackSourceResolver();

  @override
  final String sourceId;

  final PlaybackSourceResolver _controller;

  @override
  PlaybackSourceController get controller => _controller;

  @override
  Future<V3Header?> readHeader() => V3HeaderReader.readHeaderFromFile(sourceId);

  @override
  Future<String?> unlock(String password) =>
      V3FileService.unlockByPath(sourceId, password);

  @override
  Future<void> dispose() async {}
}
