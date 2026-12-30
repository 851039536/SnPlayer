// lib/models/s3_connection.dart — S3 连接配置模型（端点/桶/区域/凭证/前缀/寻址与 TLS 开关）

/// S3 兼容服务连接配置
///
/// 端点可带 http/https 与端口；[prefix] 是本应用在桶内的根目录前缀，
/// 浏览子目录时始终以此为边界。[toJson] 默认不包含凭证；默认连接存储会把
/// 含凭证的整份 JSON 写入共享目录 `Download/MewTool/s3_connection.json`
/// 以便卸载重装后恢复（请勿公开分享该文件）。
class S3Connection {
  final String endpoint;
  final String bucket;
  final String region;
  final String accessKey;
  final String secretKey;

  /// 桶内根前缀（归一化后非空时以 `/` 结尾，空串表示桶根）
  final String prefix;

  /// true = 路径风格 `host/bucket/key`；false = 虚拟主机 `bucket.host/key`
  final bool pathStyle;

  /// 是否允许自签名/无效证书（仅用户显式开启）
  final bool allowSelfSigned;

  const S3Connection({
    this.endpoint = '',
    this.bucket = '',
    this.region = 'us-east-1',
    this.accessKey = '',
    this.secretKey = '',
    this.prefix = 'snplayer/',
    this.pathStyle = true,
    this.allowSelfSigned = false,
  });

  static const String defaultEndpoint = 'http://localhost:9000';
  static const String defaultRegion = 'us-east-1';
  static const String defaultPrefix = 'snplayer/';

  S3Connection copyWith({
    String? endpoint,
    String? bucket,
    String? region,
    String? accessKey,
    String? secretKey,
    String? prefix,
    bool? pathStyle,
    bool? allowSelfSigned,
  }) {
    return S3Connection(
      endpoint: endpoint ?? this.endpoint,
      bucket: bucket ?? this.bucket,
      region: region ?? this.region,
      accessKey: accessKey ?? this.accessKey,
      secretKey: secretKey ?? this.secretKey,
      prefix: prefix ?? this.prefix,
      pathStyle: pathStyle ?? this.pathStyle,
      allowSelfSigned: allowSelfSigned ?? this.allowSelfSigned,
    );
  }

  /// 归一化端点：去空白与末尾斜杠
  String get normalizedEndpoint {
    var value = endpoint.trim();
    while (value.endsWith('/')) {
      value = value.substring(0, value.length - 1);
    }
    return value;
  }

  /// 是否使用明文 HTTP（配置页用于展示风险提示）
  bool get usesPlainHttp =>
      normalizedEndpoint.toLowerCase().startsWith('http://');

  /// 归一化区域（空时回退 us-east-1）
  String get normalizedRegion {
    final value = region.trim();
    return value.isEmpty ? defaultRegion : value;
  }

  /// 归一化桶内根前缀：去前导 `/`，非空时补尾随 `/`
  String get normalizedPrefix {
    var value = prefix.trim().replaceAll('\\', '/');
    while (value.startsWith('/')) {
      value = value.substring(1);
    }
    if (value.isEmpty) {
      return '';
    }
    if (!value.endsWith('/')) {
      value = '$value/';
    }
    return value;
  }

  /// 配置是否具备访问 S3 所需的最小字段
  bool get isComplete =>
      normalizedEndpoint.isNotEmpty &&
      bucket.trim().isNotEmpty &&
      accessKey.trim().isNotEmpty &&
      secretKey.isNotEmpty;

  /// 校验并返回面向用户的错误文案；通过返回 null
  String? validate() {
    if (normalizedEndpoint.isEmpty) {
      return '请填写服务端点';
    }
    final uri = Uri.tryParse(normalizedEndpoint);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return '服务端点格式应为 http(s)://主机[:端口]';
    }
    if (uri.hasQuery || uri.hasFragment) {
      return '服务端点不应包含查询参数或锚点';
    }
    if (bucket.trim().isEmpty) {
      return '请填写存储桶名称';
    }
    if (accessKey.trim().isEmpty) {
      return '请填写 Access Key';
    }
    if (secretKey.isEmpty) {
      return '请填写 Secret Key';
    }
    if (prefix.contains('..')) {
      return '目录前缀不能包含 ..';
    }
    return null;
  }

  /// 序列化非敏感字段（凭证默认不落 JSON）
  Map<String, dynamic> toJson({bool includeSecrets = false}) {
    return <String, dynamic>{
      'endpoint': normalizedEndpoint,
      'bucket': bucket.trim(),
      'region': normalizedRegion,
      'prefix': normalizedPrefix,
      'pathStyle': pathStyle,
      'allowSelfSigned': allowSelfSigned,
      if (includeSecrets) 'accessKey': accessKey,
      if (includeSecrets) 'secretKey': secretKey,
    };
  }

  /// 从 JSON 还原（凭证缺失时为空，由安全存储补齐）
  factory S3Connection.fromJson(Map<String, dynamic> json) {
    return S3Connection(
      endpoint: json['endpoint'] as String? ?? '',
      bucket: json['bucket'] as String? ?? '',
      region: json['region'] as String? ?? defaultRegion,
      accessKey: json['accessKey'] as String? ?? '',
      secretKey: json['secretKey'] as String? ?? '',
      prefix: json['prefix'] as String? ?? defaultPrefix,
      pathStyle: json['pathStyle'] as bool? ?? true,
      allowSelfSigned: json['allowSelfSigned'] as bool? ?? false,
    );
  }

  /// 敏感字段序列化（供安全存储使用）
  Map<String, String> secretsToJson() {
    return <String, String>{
      'accessKey': accessKey,
      'secretKey': secretKey,
    };
  }
}
