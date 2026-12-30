// lib/providers/remote_playback_gate.dart — 远端视频播放占用闸门（同一时间仅允许一个远端视频播放）

/// 远端播放占用闸门
///
/// 记录当前正在播放的远端对象 key；占用期间其他条目不能开始播放，
/// 释放时只接受持有者自己的 key，避免误清他人的占用。
class RemotePlaybackGate {
  String? _key;

  String? get activeKey => _key;

  /// 尝试占用；已有占用时返回 false
  bool begin(String key) {
    if (_key != null) {
      return false;
    }
    _key = key;
    return true;
  }

  /// 释放；仅释放 [key] 自己持有的占用，返回是否发生变化
  bool release(String key) {
    if (_key != key) {
      return false;
    }
    _key = null;
    return true;
  }
}
