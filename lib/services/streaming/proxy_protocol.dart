// lib/services/streaming/proxy_protocol.dart — 流式解密代理协议工具（v3 媒体扩展名 → MIME / Range 解析 / 公共响应头）

import 'dart:io';

/// HTTP Range 解析结果（闭区间 `[start, end]`）
class HttpByteRange {
  final int start;
  final int end;

  const HttpByteRange(this.start, this.end);
}

/// 扩展名（不含点）→ MIME；未知返回 null（全仓唯一映射来源）
String? mimeForExtension(String extension) {
  const mimeMap = {
    'mp4': 'video/mp4',
    'm4v': 'video/x-m4v',
    'mkv': 'video/x-matroska',
    'avi': 'video/x-msvideo',
    'mov': 'video/quicktime',
    'flv': 'video/x-flv',
    'wmv': 'video/x-ms-wmv',
    'webm': 'video/webm',
    '3gp': 'video/3gpp',
    'ts': 'video/mp2t',
    'm2ts': 'video/mp2t',
    'mts': 'video/mp2t',
    'mpg': 'video/mpeg',
    'mpeg': 'video/mpeg',
    'ogv': 'video/ogg',
  };
  return mimeMap[extension.toLowerCase()];
}

/// 根据 v3 文件头记录的媒体扩展名推断 MIME 类型
///
/// 不再从磁盘文件名推断：磁盘名是随机 `sn3_<hex>.enc`，承载扩展名的是文件头。
String contentTypeForMediaExtension(String mediaExtension) {
  return mimeForExtension(mediaExtension) ?? 'application/octet-stream';
}

/// 按磁盘路径扩展名推断 MIME（未知返回 null）
String? mimeForPath(String path) {
  final dot = path.lastIndexOf('.');
  if (dot < 0 || dot == path.length - 1) {
    return null;
  }
  return mimeForExtension(path.substring(dot + 1));
}

/// 解析 HTTP Range 头（支持 `bytes=start-end`、`bytes=start-`、`bytes=-suffix`）
///
/// 无法解析或越界时返回 null（调用方回退为整文件响应）。
HttpByteRange? parseProxyRange(String rangeHeader, int totalSize) {
  final parts = rangeHeader.split('=');
  if (parts.length != 2 || parts[0].trim() != 'bytes') {
    return null;
  }

  final rangeStr = parts[1].trim();
  final dashIndex = rangeStr.indexOf('-');
  if (dashIndex < 0) {
    return null;
  }

  final startStr = rangeStr.substring(0, dashIndex).trim();
  final endStr = rangeStr.substring(dashIndex + 1).trim();

  int start;
  int end;

  if (startStr.isEmpty) {
    final suffixLen = int.tryParse(endStr);
    if (suffixLen == null) {
      return null;
    }
    start = totalSize - suffixLen;
    if (start < 0) {
      start = 0;
    }
    end = totalSize - 1;
  } else {
    start = int.tryParse(startStr) ?? -1;
    if (start < 0 || start >= totalSize) {
      return null;
    }
    if (endStr.isEmpty) {
      end = totalSize - 1;
    } else {
      end = int.tryParse(endStr) ?? -1;
      if (end < start) {
        return null;
      }
      if (end >= totalSize) {
        end = totalSize - 1;
      }
    }
  }

  return HttpByteRange(start, end);
}

/// 写入流式代理公共响应头
void writeCommonProxyHeaders(HttpResponse response, String contentType) {
  response.headers.set(HttpHeaders.contentTypeHeader, contentType);
  response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
  response.headers.set(HttpHeaders.connectionHeader, 'keep-alive');
  response.headers.set('X-SnPlayer', 'streaming-decrypt-proxy');
}

/// 忽略错误关闭 HTTP 响应（连接可能已断开或已 detach）
Future<void> closeResponseQuietly(HttpResponse response) async {
  try {
    await response.close();
  } catch (_) {
    // 连接已断开或已 detach，忽略
  }
}
