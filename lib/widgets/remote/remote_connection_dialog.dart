// lib/widgets/remote/remote_connection_dialog.dart — S3 连接配置弹窗（双端点/测试连接/保存与明文风险提示）

import 'package:flutter/material.dart';

import '../../models/s3_connection.dart';
import '../../services/remote_endpoint_manager.dart';
import '../../theme/app_radius.dart';
import '../../theme/app_spacing.dart';
import '../app_dialog.dart';

/// S3 连接配置弹窗最大宽度
const double _dialogMaxWidth = 420;

/// S3 连接配置对话框
class RemoteConnectionDialog extends StatefulWidget {
  final S3Connection? initial;
  final Future<S3ConnectionTestResult> Function(S3Connection connection) onTest;

  const RemoteConnectionDialog({
    super.key,
    this.initial,
    required this.onTest,
  });

  static Future<S3Connection?> show(
    BuildContext context, {
    S3Connection? initial,
    required Future<S3ConnectionTestResult> Function(S3Connection connection)
        onTest,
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
  late final TextEditingController _lanEndpoint;
  late final TextEditingController _bucket;
  late final TextEditingController _region;
  late final TextEditingController _prefix;
  late final TextEditingController _accessKey;
  late final TextEditingController _secretKey;
  late bool _pathStyle;
  late bool _allowSelfSigned;
  late bool _autoLan;
  bool _obscureSecret = true;
  bool _testing = false;
  String? _error;
  String? _testError;
  S3ConnectionTestResult? _testResult;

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
    _lanEndpoint = TextEditingController(text: i.lanEndpoint);
    _bucket = TextEditingController(text: i.bucket);
    _region = TextEditingController(text: i.region);
    _prefix = TextEditingController(text: i.prefix);
    _accessKey = TextEditingController(text: i.accessKey);
    _secretKey = TextEditingController(text: i.secretKey);
    _pathStyle = i.pathStyle;
    _allowSelfSigned = i.allowSelfSigned;
    _autoLan = i.autoLan;
  }

  @override
  void dispose() {
    _endpoint.dispose();
    _lanEndpoint.dispose();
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
      lanEndpoint: _lanEndpoint.text.trim(),
      autoLan: _autoLan,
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
        _testResult = null;
        _testError = null;
      });
      return;
    }
    setState(() {
      _testing = true;
      _error = null;
      _testResult = null;
      _testError = null;
    });
    try {
      final result = await widget.onTest(connection);
      if (!mounted) {
        return;
      }
      setState(() {
        _testResult = result;
      });
    } catch (e) {
      if (!mounted) {
        return;
      }
      setState(() {
        _testError = '测试失败：$e';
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
    final current = _buildConnection();
    final usesPlainHttp = current.usesPlainHttp || current.lanUsesPlainHttp;
    return PopScope(
      canPop: !_testing,
      child: AppDialog.build(
        context,
        title: 'S3 连接配置',
        icon: Icons.cloud_outlined,
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: _dialogMaxWidth),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildField(
                  _endpoint,
                  '默认 / 外网端点',
                  hint: 'http(s)://主机:端口',
                  onChanged: () => setState(() {}),
                ),
                _buildField(
                  _lanEndpoint,
                  '局域网端点（可选）',
                  hint: '如 http://192.168.1.10:9000',
                  onChanged: () => setState(() {}),
                ),
                Text(
                  '填写同一台 NAS 的内网 S3 地址；留空则不自动切换。'
                  '仅填写可信地址，HTTP 会明文传输凭证与视频。',
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: colorScheme.onSurfaceVariant),
                ),
                _buildSwitch(
                  title: '自动优先局域网',
                  subtitle: '局域网端点可用时自动直连，不可用时回退默认端点',
                  value: _autoLan,
                  onChanged: (value) => setState(() => _autoLan = value),
                ),
                const SizedBox(height: AppSpacing.spacing2),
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
                _buildSwitch(
                  title: '路径风格访问',
                  subtitle: 'MinIO 等通常开启；AWS S3 可关闭使用虚拟主机',
                  value: _pathStyle,
                  onChanged: (value) => setState(() => _pathStyle = value),
                ),
                _buildSwitch(
                  title: '允许自签名证书',
                  subtitle: '仅用于自建 HTTPS 服务；跳过证书校验存在中间人风险',
                  value: _allowSelfSigned,
                  onChanged: (value) =>
                      setState(() => _allowSelfSigned = value),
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
                      '当前至少一个端点使用明文 HTTP，Access Key、视频数据将以明文传输，'
                      '仅建议在可信局域网使用。',
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: colorScheme.onErrorContainer),
                    ),
                  ),
                ],
                if (_testResult != null) ...[
                  const SizedBox(height: AppSpacing.spacing3),
                  _buildTestLine(
                    '外网端点',
                    _testResult!.externalOk,
                    _testResult!.externalError,
                  ),
                  if (_testResult!.lanConfigured)
                    _buildTestLine(
                      '局域网端点',
                      _testResult!.lanOk,
                      _testResult!.lanError,
                    ),
                ],
                if (_testError != null) ...[
                  const SizedBox(height: AppSpacing.spacing2),
                  Text(
                    _testError!,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: colorScheme.error),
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
      ),
    );
  }

  Widget _buildTestLine(String label, bool ok, Object? error) {
    final theme = Theme.of(context);
    final color = ok ? theme.colorScheme.primary : theme.colorScheme.error;
    final detail = ok ? '连接成功' : '连接失败：${error ?? '未知错误'}';
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.spacing1),
      child: Text(
        '$label：$detail',
        style: theme.textTheme.bodySmall?.copyWith(color: color),
      ),
    );
  }

  Widget _buildSwitch({
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title),
      subtitle: Text(subtitle),
      value: value,
      onChanged: onChanged,
    );
  }

  Widget _buildField(
    TextEditingController controller,
    String label, {
    String? hint,
    bool obscure = false,
    Widget? suffix,
    VoidCallback? onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.spacing3),
      child: TextField(
        controller: controller,
        obscureText: obscure,
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          suffixIcon: suffix,
        ),
        onChanged: onChanged == null ? null : (_) => onChanged(),
      ),
    );
  }
}
