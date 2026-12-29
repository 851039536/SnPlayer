// lib/screens/file_intent_error_mapper.dart — 原生文件意图错误码 → 用户可读文案（跨页面统一映射）

/// 已知错误码的提示文案；未识别返回 null，由调用方按场景兜底
String? knownFileIntentError(String code) {
  switch (code) {
    case 'NO_PLAYER':
      return '没有找到可播放视频的应用，请安装 MX Player 或 VLC';
    case 'FILE_NOT_FOUND':
      return '解密文件不存在，请重试';
    case 'SECURITY':
      return '缺少文件访问权限，请在系统设置中开启「允许管理所有文件」';
    case 'NO_PATH':
      return '文件路径为空，请联系开发者';
    case 'NO_FILE_MANAGER':
      return '未找到文件管理器';
    case 'FOLDER_NOT_FOUND':
      return '文件夹不存在';
    default:
      return null;
  }
}
