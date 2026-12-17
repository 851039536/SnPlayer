// lib/services/streaming/proxy_protocol.dart — 流式解密代理协议工具（Content-Type 推断 / Range 解析 / 公共响应头）

import 'dart:io';

import 'package:path/path.dart' as p;

import '../../utils/encrypted_file_naming.dart';

/// HTTP Range 解析结果（闭区间 `[start, end]`）
class HttpByteRange {
  final int start;
  final int end;

  const HttpByteRange(this.start, this.end);
}

/// 根据加密文件名推断 MIME 类型
///
/// 加密文件名格式：原始名称_yyyyMMdd.enc，从原始名称的扩展名推断视频格式。
String guessProxyContentType(String encPath) {
  final originalName = EncryptedFileNaming.originalNameOf(p.basename(encPath));
  final ext = p.extension(originalName).toLowerCase();

  const mimeMap = {
    '.mp4': 'video/mp4',
    '.m4v': 'video/x-m4v',
    '.mkv': 'video/x-matroska',
    '.avi': 'video/x-msvideo',
    '.mov': 'video/quicktime',
    '.flv': 'video/x-flv',
    '.wmv': 'video/x-ms-wmv',
    '.webm': 'video/webm',
    '.3gp': 'video/3gpp',
    '.ts': 'video/mp2t',
  };

  return mimeMap[ext] ?? 'application/octet-stream';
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
