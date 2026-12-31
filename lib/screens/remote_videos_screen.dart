// lib/screens/remote_videos_screen.dart — 云空间页面（连接状态/路径面包屑/远端目录/上传下载与移动删除入口）

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/remote_videos_provider.dart';
import '../theme/app_radius.dart';
import '../theme/app_sizes.dart';
import '../theme/app_spacing.dart';
import '../widgets/app_snack_bar.dart';
import '../widgets/remote/remote_entry_detail_sheet.dart';
import '../widgets/remote/remote_entry_tile.dart';
import '../widgets/remote/remote_path_bar.dart';
import '../widgets/status_view.dart';
import 'remote_object_handler.dart';
import 'remote_transfer_handler.dart';
import 'remote_videos_handler.dart';

/// 云空间页面（自建并释放专属 Provider）
class RemoteVideosScreen extends StatelessWidget {
  const RemoteVideosScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<RemoteVideosProvider>(
      create: (_) => RemoteVideosProvider()..init(),
      child: const _RemoteVideosView(),
    );
  }
}

class _RemoteVideosView extends StatefulWidget {
  const _RemoteVideosView();

  @override
  State<_RemoteVideosView> createState() => _RemoteVideosViewState();
}

class _RemoteVideosViewState extends State<_RemoteVideosView>
    with WidgetsBindingObserver {
  late RemoteVideosProvider _provider;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _provider = context.read<RemoteVideosProvider>();
    _provider.startEndpointPolling();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_provider.recheckEndpoint(force: true));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _provider.stopEndpointPolling();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<RemoteVideosProvider>();
    final configured = provider.isConfigured;
    return Scaffold(
      appBar: AppBar(
        title: const Text('云空间'),
        actions: [
          IconButton(
            tooltip: 'S3 配置',
            icon: const Icon(Icons.settings_rounded),
            onPressed: () => RemoteVideosHandler.openConfig(context, provider),
          ),
          IconButton(
            tooltip: '刷新',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: configured && !provider.busy
                ? () => provider.loadDirectory()
                : null,
          ),
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.spacing3),
            child: FilledButton.icon(
              onPressed: configured && !provider.busy
                  ? () => RemoteTransferHandler.upload(context, provider)
                  : null,
              icon: const Icon(Icons.cloud_upload_rounded),
              label: const Text('上传'),
            ),
          ),
        ],
      ),
      body: _buildBody(context, provider),
    );
  }

  Widget _buildBody(BuildContext context, RemoteVideosProvider provider) {
    if (!provider.initialized || provider.loadingConnection) {
      return const Center(child: CircularProgressIndicator());
    }
    if (!provider.isConfigured) {
      return _ConfigGuide(provider: provider);
    }
    return Column(
      children: [
        _PrefixBar(provider: provider),
        if (provider.delimiterUnsupported)
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.spacing4,
              vertical: AppSpacing.spacing1,
            ),
            child: Text(
              '当前服务端不支持目录分隔列举，已按前缀折叠显示层级',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        Expanded(child: _buildList(context, provider)),
      ],
    );
  }

  Widget _buildList(BuildContext context, RemoteVideosProvider provider) {
    final entries = provider.entries;
    if (provider.loading && entries.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (provider.loadError != null && entries.isEmpty) {
      return StatusView(
        icon: Icons.cloud_off_rounded,
        title: '无法加载云空间目录',
        message: provider.loadError!,
        action: FilledButton(
          onPressed: () {
            if (provider.activeConnection == null ||
                provider.endpointError != null) {
              unawaited(provider.recheckEndpoint(force: true));
            } else {
              unawaited(provider.loadDirectory());
            }
          },
          child: const Text('重试'),
        ),
      );
    }
    if (entries.isEmpty && !provider.loading) {
      return const StatusView(
        icon: Icons.folder_open_rounded,
        title: '当前目录暂无文件',
        message: '可点击右上角「上传」把本地加密视频传到此目录',
      );
    }
    return RefreshIndicator(
      onRefresh: () => provider.loadDirectory(),
      child: ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(),
        itemCount: entries.length,
        separatorBuilder: (_, __) => const Divider(height: 1),
        itemBuilder: (context, index) {
          final entry = entries[index];
          final playing = provider.activePlaybackKey == entry.key;
          final anotherPlaying =
              provider.activePlaybackKey != null && !playing;
          final locked = provider.busy || playing;
          final canOperate = entry.headerResolved && !locked;
          return RemoteEntryTile(
            entry: entry,
            playing: playing,
            onTap: entry.isFolder
                ? () => provider.openFolder(entry)
                : (entry.isMedia && !playing
                    ? () {
                        if (anotherPlaying) {
                          AppSnackBar.show(
                            context,
                            '正在播放另一个云空间视频，请先返回播放页',
                          );
                          return;
                        }
                        RemoteVideosHandler.playVideo(context, provider, entry);
                      }
                    : null),
            onDetail: entry.headerResolved
                ? () => RemoteEntryDetailSheet.show(context, entry)
                : null,
            onDownload: entry.isMedia && !locked
                ? () => RemoteTransferHandler.download(context, provider, entry)
                : null,
            onMove: canOperate
                ? () => RemoteObjectHandler.move(context, provider, entry)
                : null,
            onDelete: canOperate
                ? () => RemoteObjectHandler.delete(context, provider, entry)
                : null,
          );
        },
      ),
    );
  }
}

class _PrefixBar extends StatelessWidget {
  final RemoteVideosProvider provider;

  const _PrefixBar({required this.provider});

  @override
  Widget build(BuildContext context) {
    final crumbs = provider.breadcrumbs;
    final canGoUp = provider.currentPrefix != provider.rootPrefix;
    return RemotePathBar(
      showGoUp: canGoUp,
      onGoUp: provider.loading ? null : () => provider.goUp(),
      showBottomBorder: true,
      trailing: _EndpointBadge(provider: provider),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        reverse: true,
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.spacing2,
        ),
        child: Row(
          children: [
            for (var i = 0; i < crumbs.length; i++) ...[
              if (i > 0)
                const Icon(
                  Icons.chevron_right_rounded,
                  size: AppSizes.chevronIcon,
                ),
              TextButton(
                onPressed: provider.loading ||
                        provider.currentPrefix == crumbs[i].prefix
                    ? null
                    : () => provider.goToPrefix(crumbs[i].prefix),
                child: Text(crumbs[i].label),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _EndpointBadge extends StatelessWidget {
  final RemoteVideosProvider provider;

  const _EndpointBadge({required this.provider});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final bool checking = provider.endpointChecking;
    final bool failed = provider.activeConnection == null;
    final bool lan = provider.isLanActive;
    final String label;
    final Color color;
    if (checking) {
      label = '检测网络';
      color = colorScheme.onSurfaceVariant;
    } else if (failed) {
      label = '连接失败';
      color = colorScheme.error;
    } else if (lan) {
      label = '局域网直连';
      color = colorScheme.primary;
    } else {
      label = '外网连接';
      color = colorScheme.onSurfaceVariant;
    }
    final endpoint = provider.activeConnection?.endpoint ?? '无可用端点';
    final tooltip = StringBuffer('当前端点：$endpoint');
    if (provider.endpointError != null) {
      tooltip.write('\n最近检测：${provider.endpointError}');
    }
    return Tooltip(
      message: tooltip.toString(),
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.spacing3,
          vertical: AppSpacing.spacing1,
        ),
        decoration: BoxDecoration(
          border: Border.all(color: color.withValues(alpha: 0.4)),
          borderRadius: BorderRadius.circular(AppRadius.lg),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (checking)
              SizedBox(
                width: AppSizes.badgeIndicator,
                height: AppSizes.badgeIndicator,
                child: CircularProgressIndicator(
                  strokeWidth: AppSizes.badgeStrokeWidth,
                  color: color,
                ),
              )
            else
              Icon(Icons.circle, size: AppSizes.statusDot, color: color),
            const SizedBox(width: AppSpacing.spacing2),
            Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(color: color),
            ),
          ],
        ),
      ),
    );
  }
}

class _ConfigGuide extends StatelessWidget {
  final RemoteVideosProvider provider;

  const _ConfigGuide({required this.provider});

  @override
  Widget build(BuildContext context) {
    return StatusView(
      icon: Icons.cloud_off_rounded,
      title: '尚未配置云空间',
      message: provider.connectionError ??
          '配置 S3 兼容服务（AWS S3 / MinIO 等）后，可在线播放云端加密视频、上传、下载、移动和删除。',
      action: FilledButton(
        onPressed: () => RemoteVideosHandler.openConfig(context, provider),
        child: const Text('配置 S3'),
      ),
    );
  }
}
