// lib/utils/remote_path.dart — 云空间对象 key 与目录前缀的纯函数工具（归一化/基名/拼接/包含/重写）

/// 归一化远端目录前缀：去前导 `/`，非空时补尾随 `/`。
String normalizeRemotePrefix(String prefix) {
  var value = prefix.trim().replaceAll('\\', '/');
  while (value.startsWith('/')) {
    value = value.substring(1);
  }
  if (value.isEmpty) {
    return '';
  }
  return value.endsWith('/') ? value : '$value/';
}

/// 对象 key/目录前缀的自身名称（不含父路径）。
String remoteBaseName(String key) {
  var value = key;
  while (value.endsWith('/')) {
    value = value.substring(0, value.length - 1);
  }
  final index = value.lastIndexOf('/');
  return index >= 0 ? value.substring(index + 1) : value;
}

/// 对象 key 的小写扩展名（不含点；无扩展名返回空串）
String remoteFileExtension(String key) {
  final name = remoteBaseName(key);
  final dot = name.lastIndexOf('.');
  if (dot < 0 || dot == name.length - 1) {
    return '';
  }
  return name.substring(dot + 1).toLowerCase();
}

/// 云空间路径面包屑项（首项指向连接根前缀）
typedef RemotePathCrumb = ({String label, String prefix});

/// 生成当前目录的面包屑列表（首项为连接根前缀：根前缀为空时显示存储桶名）
List<RemotePathCrumb> buildRemoteBreadcrumbs({
  required String bucket,
  required String rootPrefix,
  required String currentPrefix,
}) {
  final root = rootPrefix;
  final result = <RemotePathCrumb>[
    (
      label: root.isEmpty ? bucket.trim() : remoteBaseName(root),
      prefix: root,
    ),
  ];
  if (currentPrefix.length > root.length && currentPrefix.startsWith(root)) {
    final relative = currentPrefix.substring(root.length);
    final segments = relative.split('/').where((s) => s.isNotEmpty).toList();
    var acc = root;
    for (final segment in segments) {
      acc = '$acc$segment/';
      result.add((label: segment, prefix: acc));
    }
  }
  return result;
}

/// 在目录前缀下拼接一个不含 `/` 的名称。
String joinRemoteKey(String prefix, String name) {
  final normalized = normalizeRemotePrefix(prefix);
  var child = name;
  while (child.startsWith('/')) {
    child = child.substring(1);
  }
  return '$normalized$child';
}

/// [key] 是否位于 [prefix] 之内（prefix 为空表示桶根）。
bool isRemoteKeyWithin(String key, String prefix) {
  final normalized = normalizeRemotePrefix(prefix);
  return normalized.isEmpty || key.startsWith(normalized);
}

/// [child] 是否与 [parent] 相同或位于其子树内。
bool isRemotePrefixSameOrDescendant(String child, String parent) {
  final c = normalizeRemotePrefix(child);
  final p = normalizeRemotePrefix(parent);
  return p.isEmpty || c == p || c.startsWith(p);
}

/// 将位于 [fromPrefix] 下的 key 改写到 [toPrefix] 下。
String replaceRemotePrefix(
  String key,
  String fromPrefix,
  String toPrefix,
) {
  final from = normalizeRemotePrefix(fromPrefix);
  final to = normalizeRemotePrefix(toPrefix);
  if (!key.startsWith(from)) {
    throw ArgumentError('对象 $key 不在前缀 $from 下');
  }
  return '$to${key.substring(from.length)}';
}

/// 云空间视频的本地唯一标识（续播位置键与播放缓存键共用）
String remoteVideoId(String bucket, String key) {
  return 'remote:${bucket.trim()}/$key';
}

/// 文件/文件夹自身所在的父目录前缀（顶层为空串）。
String remoteParentPrefix(String key) {
  var value = key;
  if (value.endsWith('/')) {
    value = value.substring(0, value.length - 1);
  }
  final index = value.lastIndexOf('/');
  return index >= 0 ? value.substring(0, index + 1) : '';
}
