// lib/main.dart — 应用入口（MultiProvider 注入 + 固定浅色 GitHub Primer 主题）

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'providers/folder_provider.dart';
import 'providers/video_list_provider.dart';
import 'screens/home_lock_gate.dart';
import 'screens/video_list_screen.dart';
import 'theme/app_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SnPlayerApp());
}

class SnPlayerApp extends StatelessWidget {
  const SnPlayerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => FolderProvider()),
        ChangeNotifierProvider(create: (_) => VideoListProvider()),
      ],
      child: MaterialApp(
        title: 'SnPlayer',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light,
        // 锁屏覆盖在 Navigator 之上：冷启动首次解锁前不构建 Navigator/首页；
        // 解锁后保留 Navigator 状态，退后台时覆盖当前路由（含播放页/云空间页）。
        builder: (context, child) => HomeLockGate(
          child: child ?? const SizedBox.shrink(),
        ),
        home: const VideoListScreen(),
      ),
    );
  }
}
