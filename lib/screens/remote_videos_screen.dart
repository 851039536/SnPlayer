// lib/screens/remote_videos_screen.dart — 云空间页面（连接引导/路径面包屑/远端目录列表/上传与下载入口）

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../providers/remote_videos_provider.dart';
import '../theme/app_spacing.dart';
import '../widgets/remote/remote_entry_tile.dart';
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

class _RemoteVideosView extends StatelessWidget {
  const _RemoteVideosView();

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
            onPressed: configured && !provider.loading
                ? () => provider.loadDirectory()
                : null,
          ),
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.spacing3),
            child: FilledButton.icon(
              onPressed: configured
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
      return _MessageView(
        icon: Icons.cloud_off_rounded,
        title: '无法加载云空间目录',
        message: provider.loadError!,
        actionLabel: '重试',
        onAction: () => provider.loadDirectory(),
      );
    }
    if (entries.isEmpty && !provider.loading) {
      return const _MessageView(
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
          return RemoteEntryTile(
            entry: entry,
            onTap: entry.isFolder
                ? () => provider.openFolder(entry)
                : entry.isVideo
                    ? () =>
                        RemoteVideosHandler.playVideo(context, provider, entry)
                    : null,
            onDownload: entry.isVideo
                ? () => RemoteTransferHandler.download(context, provider, entry)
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
    return Container(
      height: 44,
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(color: Theme.of(context).dividerColor),
        ),
      ),
      child: Row(
        children: [
          if (canGoUp)
            IconButton(
              tooltip: '返回上级',
              icon: const Icon(Icons.arrow_upward_rounded),
              onPressed: provider.loading ? null : () => provider.goUp(),
            ),
          Expanded(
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
                      const Icon(Icons.chevron_right_rounded, size: 18),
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
          ),
        ],
      ),
    );
  }
}

class _ConfigGuide extends StatelessWidget {
  final RemoteVideosProvider provider;

  const _ConfigGuide({required this.provider});

  @override
  Widget build(BuildContext context) {
    return _MessageView(
      icon: Icons.cloud_off_rounded,
      title: '尚未配置云空间',
      message: provider.connectionError ??
          '配置 S3 兼容服务（AWS S3 / MinIO 等）后，可在线播放云端加密视频、上传和下载。',
      actionLabel: '配置 S3',
      onAction: () => RemoteVideosHandler.openConfig(context, provider),
    );
  }
}

class _MessageView extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  const _MessageView({
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.spacing6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(height: AppSpacing.spacing4),
            Text(title, style: theme.textTheme.titleMedium),
            const SizedBox(height: AppSpacing.spacing2),
            Text(
              message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: AppSpacing.spacing4),
              FilledButton(onPressed: onAction, child: Text(actionLabel!)),
            ],
          ],
        ),
      ),
    );
  }
}
