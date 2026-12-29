// lib/widgets/remote/remote_connection_dialog.dart — S3 连接配置弹窗（测试连接/保存/明文与自签名风险提示）

import 'package:flutter/material.dart';

import '../../models/s3_connection.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';

/// S3 连接配置对话框
class RemoteConnectionDialog extends StatefulWidget {
  final S3Connection? initial;
  final Future<void> Function(S3Connection connection) onTest;

  const RemoteConnectionDialog({
    super.key,
    this.initial,
    required this.onTest,
  });

  static Future<S3Connection?> show(
    BuildContext context, {
    S3Connection? initial,
    required Future<void> Function(S3Connection connection) onTest,
  }) {
    return showDialog<S3Connection>(
      context: context,
      barrierDismissible: false,
      builder: (_) => RemoteConnectionDialog(initial: initial, onTest: onTest),
    );
  }

  @override
  State<RemoteConnectionDialog> createState() => _RemoteConnectionDialogState();
}

class _RemoteConnectionDialogState extends State<RemoteConnectionDialog> {
  late final TextEditingController _endpoint;
  late final TextEditingController _bucket;
  late final TextEditingController _region;
  late final TextEditingController _prefix;
  late final TextEditingController _accessKey;
  late final TextEditingController _secretKey;
  late bool _pathStyle;
  late bool _allowSelfSigned;
  bool _obscureSecret = true;
  bool _testing = false;
  String? _error;
  String? _testMessage;
  bool _testSucceeded = false;

  @override
  void initState() {
    super.initState();
    final i = widget.initial ??
        const S3Connection(
          endpoint: S3Connection.defaultEndpoint,
          prefix: S3Connection.defaultPrefix,
          pathStyle: true,
        );
    _endpoint = TextEditingController(text: i.endpoint);
    _bucket = TextEditingController(text: i.bucket);
    _region = TextEditingController(text: i.region);
    _prefix = TextEditingController(text: i.prefix);
    _accessKey = TextEditingController(text: i.accessKey);
    _secretKey = TextEditingController(text: i.secretKey);
    _pathStyle = i.pathStyle;
    _allowSelfSigned = i.allowSelfSigned;
  }

  @override
  void dispose() {
    _endpoint.dispose();
    _bucket.dispose();
    _region.dispose();
    _prefix.dispose();
    _accessKey.dispose();
    _secretKey.dispose();
    super.dispose();
  }

  S3Connection _buildConnection() {
    return S3Connection(
      endpoint: _endpoint.text.trim(),
      bucket: _bucket.text.trim(),
      region: _region.text.trim(),
      prefix: _prefix.text.trim(),
      accessKey: _accessKey.text.trim(),
      secretKey: _secretKey.text,
      pathStyle: _pathStyle,
      allowSelfSigned: _allowSelfSigned,
    );
  }

  Future<void> _test() async {
    final connection = _buildConnection();
    final validation = connection.validate();
    if (validation != null) {
      setState(() {
        _error = validation;
        _testMessage = null;
      });
      return;
    }
    setState(() {
      _testing = true;
      _error = null;
      _testMessage = null;
      _testSucceeded = false;
    });
    try {
      await widget.onTest(connection);
      if (!mounted) {
        return;
      }
      setState(() {
        _testSucceeded = true;
        _testMessage = '连接成功';
      });
    } catch (e) {
      if (!mounted) {
        return;
      }
      setState(() {
        _testSucceeded = false;
        _testMessage = '测试失败：$e';
      });
    } finally {
      if (mounted) {
        setState(() {
          _testing = false;
        });
      }
    }
  }

  void _save() {
    final connection = _buildConnection();
    final validation = connection.validate();
    if (validation != null) {
      setState(() {
        _error = validation;
      });
      return;
    }
    Navigator.of(context).pop(connection);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final usesPlainHttp = _buildConnection().usesPlainHttp;
    return AlertDialog(
      title: const Text('S3 连接配置'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildField(_endpoint, '服务端点', hint: 'http(s)://主机:端口'),
              _buildField(_bucket, '存储桶（Bucket）'),
              _buildField(_region, '区域（Region）', hint: '如 us-east-1'),
              _buildField(_prefix, '目录前缀', hint: '如 snplayer/'),
              _buildField(_accessKey, 'Access Key'),
              _buildField(
                _secretKey,
                'Secret Key',
                obscure: _obscureSecret,
                suffix: IconButton(
                  tooltip: _obscureSecret ? '显示' : '隐藏',
                  icon: Icon(_obscureSecret
                      ? Icons.visibility_rounded
                      : Icons.visibility_off_rounded),
                  onPressed: () =>
                      setState(() => _obscureSecret = !_obscureSecret),
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('路径风格访问'),
                subtitle: const Text('MinIO 等通常开启；AWS S3 可关闭使用虚拟主机'),
                value: _pathStyle,
                onChanged: (value) => setState(() => _pathStyle = value),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('允许自签名证书'),
                subtitle: const Text('仅用于自建 HTTPS 服务；跳过证书校验存在中间人风险'),
                value: _allowSelfSigned,
                onChanged: (value) => setState(() => _allowSelfSigned = value),
              ),
              if (usesPlainHttp) ...[
                const SizedBox(height: AppSpacing.spacing2),
                Container(
                  padding: const EdgeInsets.all(AppSpacing.spacing3),
                  decoration: BoxDecoration(
                    color: colorScheme.errorContainer,
                    borderRadius: BorderRadius.circular(AppRadius.md),
                  ),
                  child: Text(
                    '当前端点使用明文 HTTP，Access Key 与视频数据将以明文传输，'
                    '仅建议在可信局域网使用。',
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: colorScheme.onErrorContainer),
                  ),
                ),
              ],
              if (_testMessage != null) ...[
                const SizedBox(height: AppSpacing.spacing2),
                Text(
                  _testMessage!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: _testSucceeded
                        ? colorScheme.primary
                        : colorScheme.error,
                  ),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: AppSpacing.spacing2),
                Text(
                  _error!,
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _testing ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        OutlinedButton(
          onPressed: _testing ? null : _test,
          child: Text(_testing ? '测试中…' : '测试连接'),
        ),
        FilledButton(
          onPressed: _testing ? null : _save,
          child: const Text('保存'),
        ),
      ],
    );
  }

  Widget _buildField(
    TextEditingController controller,
    String label, {
    String? hint,
    bool obscure = false,
    Widget? suffix,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.spacing3),
      child: TextField(
        controller: controller,
        obscureText: obscure,
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          isDense: true,
          suffixIcon: suffix,
        ),
        onChanged: (_) => setState(() {}),
      ),
    );
  }
}
