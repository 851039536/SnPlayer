// lib/services/streaming/isolate_protocol.dart — 流式解密 worker Isolate 消息契约（命令/事件类型与字段名常量）

/// 流式解密 worker 消息契约
///
/// worker（streaming_decrypt_worker.dart）与主线程会话
/// （streaming_worker_session.dart）共用，避免字符串字面量改一边漏一边。
class IsolateProtocol {
  IsolateProtocol._();

  // 字段名
  static const String type = 'type';
  static const String key = 'key';
  static const String iv = 'iv';
  static const String encPath = 'encPath';
  static const String requestId = 'requestId';
  static const String rangeStart = 'rangeStart';
  static const String contentLength = 'contentLength';
  static const String replyPort = 'replyPort';
  static const String ackPort = 'ackPort';
  static const String data = 'data';
  static const String blockIndex = 'blockIndex';
  static const String isFullBlock = 'isFullBlock';
  static const String message = 'message';

  // 主线程 → worker 命令
  static const String init = 'init';
  static const String decryptRange = 'decrypt_range';
  static const String cancel = 'cancel';
  static const String cancelAck = 'cancel-ack';
  static const String ack = 'ack';

  // worker → 主线程事件
  static const String block = 'block';
  static const String done = 'done';
  static const String cancelled = 'cancelled';
  static const String error = 'error';
}
