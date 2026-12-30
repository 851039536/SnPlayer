// lib/utils/remote_operation_message.dart — 云空间结果与错误文案（上传/下载结果、异常转可展示文本）

/// 将云空间异常转为可展示文案（FormatException 取 message，其余用 toString）
String remoteErrorMessage(Object error) {
  if (error is FormatException) {
    return error.message;
  }
  return error.toString();
}

/// 生成上传批次结果文案；有错误时优先报告错误并明确未处理数量。
String formatUploadOutcome({
  required int success,
  required int failed,
  required int unprocessed,
  required bool cancelled,
  String? lastError,
  String unit = '个视频',
}) {
  if (lastError != null) {
    final parts = <String>[
      '成功 $success $unit',
      '失败 $failed $unit',
      if (unprocessed > 0) '未处理 $unprocessed $unit',
    ];
    return '上传结束：${parts.join('，')}；原因：$lastError';
  }
  if (cancelled) {
    return success > 0
        ? '已取消上传：成功 $success $unit，未处理 $unprocessed $unit'
        : '已取消上传';
  }
  return '上传成功：$success $unit';
}

/// 下载成功文案（已存在/取消不调用此函数）。
String formatDownloadSuccess(String displayName) {
  return '下载成功：$displayName';
}
