# SnPlayer - 视频加密管理工具

<p align="center">
  <img src="https://img.shields.io/badge/Flutter-3.x+-02569B?logo=flutter&logoColor=white" alt="Flutter">
  <img src="https://img.shields.io/badge/Dart-3.1+-0175C2?logo=dart&logoColor=white" alt="Dart">
  <img src="https://img.shields.io/badge/Platform-Android-green" alt="Android">
  <img src="https://img.shields.io/badge/Encryption-AES--256--CTR-6750A4" alt="AES-256-CTR">
</p>

## 为什么选择 SnPlayer？

SnPlayer 是一款基于 Flutter 的视频加密管理 APP，使用新 v3 单文件格式保存加密视频与受保护的原名称，支持浏览、解锁、播放、文件夹分类和安全管理。旧 v2 不再支持或转换，仍需要的旧视频应先用旧版应用导出为普通视频。

- **🔐 加密与内嵌名称** — AES-256-CTR 内容加密，4096 字节头内有两个带完整性校验的 AES-256-GCM 名称槽，默认密钥自动显示名称，自定义密码解锁后显示
- **🎬 三段式播放** — 缓存命中直播 → 流式按需解密（秒级起播）→ 全量解密回退，优先最优策略
- **📁 文件夹管理** — 创建/重命名/改色/删除文件夹，视频自由移动分类
- **⚡ 并行加速** — 大文件自动 2-6 路并行加解密，4MB 双缓冲流水线
- **🛡️ 安全删除** — 零覆写 + 指数退避重试，防止数据恢复工具还原
- **📊 存储统计** — 实时统计加密视频、缩略图、缓存文件的数量与占用空间

## 快速开始

> **前置条件**：Flutter SDK 3.1+、Android Studio（用于 Android 构建）

```bash
# 1. 安装 Flutter SDK
# 参见: https://docs.flutter.dev/get-started/install

# 2. 创建 Flutter 项目骨架（补全 android/ios 平台文件）
cd SnPlayer
flutter create --project-name sn_player --org com.snplayer .

# 3. 获取依赖
flutter pub get

# 4. 连接 Android 设备并运行
flutter run

# Windows 也可用一键脚本：自动补齐 SDK/镜像环境变量，参数原样透传给 flutter run
scripts\run.bat                    # 等价于 flutter run
scripts\run.bat -d 2d2527d1        # 指定设备
```

> **注意**：由于 Flutter CLI 未在当前环境安装，项目已提供完整的 `lib/` 源码和 `pubspec.yaml`。执行 `flutter create` 将补全缺失的平台目录结构（`android/app/build.gradle` 等）。

## 项目结构

```
SnPlayer/
├── pubspec.yaml                              # 项目依赖配置
├── analysis_options.yaml                     # Lint 规则
├── lib/
│   ├── main.dart                             # 应用入口，MultiProvider 注入
│   ├── config/
│   │   ├── crypto.dart                       # 跨仓 .enc 契约常量（头布局/KDF/计数器）
│   │   ├── crypto_tuning.dart                # 加密缓冲区/并行分块调参（非契约）
│   │   ├── media.dart                        # 缩略图尺寸/质量/部分解密/缓存过期
│   │   ├── playback.dart                     # 流式解密拉取块/播放缓存上限
│   │   ├── storage.dart                      # 目录名/文件夹元数据/安全删除
│   │   └── grid_layout.dart                  # 网格列数/卡片宽高比/缩略图比例
│   ├── models/
│   │   ├── video_item.dart                   # VideoItem 数据模型
│   │   ├── video_folder.dart                 # VideoFolder 数据模型
│   │   ├── playback_source.dart              # 播放源解析结果
│   │   └── storage_stats.dart                # 存储统计快照（永久数据/可清理缓存）
│   ├── services/
│   │   ├── crypto_service.dart               # AES-256-CTR + PBKDF2 加解密核心
│   │   ├── crypto_isolate.dart               # Isolate 后台加解密 Worker
│   │   ├── parallel_crypto_scheduler.dart    # 多 Isolate 并行分块调度
│   │   ├── streaming_decrypt_proxy.dart      # 本地 HTTP 流式解密代理（拉取模型）
│   │   ├── native_crypto_accelerator.dart    # Android 原生 AES-CTR 加速
│   │   ├── dart_crypto_range_source.dart     # 流式播放 Dart 区间兜底
│   │   ├── playback_source_resolver.dart     # 三段式播放源解析（唯一实现）
│   │   ├── playback_cache_writer.dart        # 播放缓存原子写入 + 并发赢家容忍
│   │   ├── playback_cache_manager.dart       # 缓存校验/清理唯一入口
│   │   ├── storage_service.dart              # 扫描/命名/移动重命名/统计
│   │   ├── folder_metadata_service.dart      # .folders.json 事务 + 物理目录一致性
│   │   ├── video_import_service.dart         # 加密导入事务
│   │   ├── video_export_service.dart         # 解密导出事务
│   │   ├── video_file_picker.dart            # 文件选择器网关
│   │   ├── file_intent_gateway.dart          # 原生 openFile/openUrl/openFolder 网关
│   │   ├── thumbnail_service.dart            # 缩略图生成与加密存储
│   │   ├── permission_service.dart           # Android 存储权限请求
│   │   ├── safe_delete_helper.dart           # 零覆写安全删除
│   │   └── path_provider_service.dart        # 统一路径管理
│   ├── providers/
│   │   ├── video_list_provider.dart          # 列表状态门面
│   │   ├── thumbnail_loader.dart             # 缩略图可见区/后台队列
│   │   ├── folder_provider.dart              # 文件夹状态与筛选
│   │   └── crypto_progress_controller.dart   # 加解密进度状态
│   ├── screens/
│   │   ├── video_list_screen.dart            # 视频列表主页面
│   │   ├── list_actions_handler.dart         # 导入/文件夹/统计/清理 UI 流程
│   │   ├── video_actions_handler.dart        # 卡片动作分发
│   │   ├── external_play_flow.dart           # 第三方播放流程
│   │   └── video_player_screen.dart          # 内置播放器页面
│   ├── widgets/
│   │   ├── player/
│   │   │   ├── player_controls.dart          # 底部控制栏
│   │   │   ├── player_gesture.dart           # 手势层
│   │   │   ├── player_progress_bar.dart      # 增强进度条
│   │   │   └── speed_selector.dart           # 倍速选择弹窗
│   │   ├── video_grid.dart                   # 视频网格与单卡订阅
│   │   ├── video_list_bottom_bar.dart        # 底部统计条
│   │   ├── video_card.dart                   # 视频卡片组件
│   │   ├── folder_tabs.dart                  # 文件夹标签栏
│   │   ├── folder_manage_sheet.dart          # 文件夹管理弹窗
│   │   ├── folder_edit_dialogs.dart          # 文件夹编辑对话框
│   │   ├── action_sheet.dart                 # 底部操作菜单
│   │   ├── crypto_progress_dialog.dart       # 加解密进度对话框
│   │   ├── storage_stats_dialog.dart         # 存储统计弹窗
│   │   ├── video_detail_sheet.dart           # 视频详情弹窗
│   │   ├── video_dialogs.dart                # 确认/输入对话框
│   │   └── sheet_handle.dart                 # 拖拽指示条
│   ├── theme/
│   │   ├── app_theme.dart                    # Material 3 双主题（亮/暗）
│   │   ├── app_colors.dart                   # 语义化颜色 Token
│   │   ├── app_spacing.dart                  # 间距 Token
│   │   ├── app_radius.dart                   # 圆角 Token
│   │   ├── app_font_size.dart                # 字号 Token
│   │   ├── app_duration.dart                 # 动画时长 Token
│   │   └── app_sizes.dart                    # 图标/按钮尺寸 Token
│   └── utils/
│       ├── crypto_utils.dart                 # 纯 Dart 密码学工具（PBKDF2/CTR/IV递增）
│       ├── encrypted_file_naming.dart        # .enc/.tenc 命名契约（生成/解析/重命名）
│       ├── file_utils.dart                   # 大小/时长格式化、临时路径生成
│       ├── color_utils.dart                  # 颜色工具
│       ├── grid_geometry.dart                # 网格几何计算（可见区间）
│       └── cancellable.dart                  # 可取消操作令牌
└── android/
    └── app/src/main/
        ├── AndroidManifest.xml               # 权限声明
        └── res/xml/file_paths.xml            # FileProvider 路径配置
```

## 功能全景

| 功能 | 说明 |
|------|------|
| **视频加密** | 从系统相册多选视频 → AES-256-CTR 流式加密 → 生成 v3 `.enc`（名称槽内嵌显示名），≥64MB 自动 2-6 路并行加速 |
| **加密播放** | 三段式降级：磁盘缓存秒开 → HTTP Range 流式按需解密（s 级起播）→ 全量解密回退 |
| **解密导出** | `.enc` → 原始 MP4 导出到 `UnLockVideo/` 目录 |
| **缩略图** | 提取视频首帧（480×270 JPEG 60%质量）→ 缓存在应用目录 → 可视区懒加载 + 后台队列生成 |
| **文件夹** | 创建/重命名/改色/删除，视频自由移动 |
| **安全删除** | 零覆写 + 指数退避重试（3s→6s→12s→24s→30s） |
| **缓存管理** | 自动清理过期播放缓存（3 天/LRU 500MB）+ 孤儿缩略图检测 + 一键清空 |
| **存储统计** | 实时统计各类型文件数量和占用空间 |

## 加密格式兼容性

唯一支持的是 v3 `SNENC3` 文件：4096 字节头保存随机文件 ID、媒体扩展名、Salt、IV 和两个固定名称槽；名称用 AES-256-GCM 加密，原视频字节从 4096 起按 AES-256-CTR 流式加密。完整布局见 [加密格式说明](docs/encrypted-file-format.md)。

本地媒体、私有索引、缓存与命名规则见 [存储布局说明](docs/storage-layout.md)。

| 参数 | 值 |
|------|-----|
| 密码 | `SN-Video-Editor-2026-Default-Key!`（公开常量）或自定义密码 |
| 密钥派生 | PBKDF2-HMAC-SHA256, 10 次迭代，派生 64 字节（内容/名称子密钥） |
| 内容模式 | AES-256-CTR，密文从偏移 4096 开始 |
| 名称模式 | AES-256-GCM，双名称槽，可只更新名称而不重写视频 |
| 缓冲区 | 4 MB 双缓冲流水线 |

## 技术栈

| 类别 | 选择 | 用途 |
|------|------|------|
| 框架 | Flutter (Dart) | 跨平台 UI |
| 加密 | pointycastle 3.7+ | AES-CTR + PBKDF2 |
| 播放器 | video_player 2.8+ | 本地视频播放 |
| 文件选择 | file_picker 11.0+ | 系统文件选择 |
| 权限 | permission_handler 11.0+ | 存储权限 |
| 状态管理 | Provider 6.1+ | 状态驱动 UI |
| 缩略图 | video_thumbnail 0.5+ | 视频帧提取 |

## 依赖项

```yaml
dependencies:
  pointycastle: ^3.7.3          # AES-256-CTR 加密
  video_player: ^2.8.0          # 内置视频播放器
  file_picker: ^11.0.0           # 文件选择器
  permission_handler: ^11.0.0   # 权限管理
  path_provider: ^2.1.0         # 路径管理
  path: ^1.8.0                  # 路径操作
  provider: ^6.1.0              # 状态管理
  video_thumbnail: ^0.5.3       # 缩略图提取
  uuid: ^4.2.0                  # UUID 生成
```

## 许可证

MIT License

---

<p align="center">
  <strong>Built with Flutter ❤️</strong><br>
  <sub>AES-256-CTR Video Encryption Manager</sub>
</p>
