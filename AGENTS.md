# CODEBUDDY.md This file provides guidance to CodeBuddy when working with code in this repository.

> **当前格式为 v3（版本 1.1.0）。** 视频文件为 4096 字节 `SNENC3` 头、两个 AES-256-GCM 名称槽和从偏移 4096 开始的 AES-256-CTR 内容流。默认密钥文件可自动读名称，自定义密码文件必须解锁后显示；修改显示名称只写另一个名称槽，不改变磁盘名或重加密视频。旧 v2 不再读取或写入。字节布局见 `docs/encrypted-file-format.md` 与 `lib/utils/enc_v3_format.dart`。

## 常用命令

```bash
# 获取依赖
flutter pub get

# 静态分析（检查 lint 和类型错误）
flutter analyze

# 运行应用（需连接 Android 设备或模拟器）
flutter run

# 运行测试
flutter test

# 补全平台目录结构（如果 android/ios 等目录不完整）
flutter create --project-name sn_player --org com.snplayer .

# 架构守卫（分层依赖方向 / 首行注释 / 文件行数 / 平台通道唯一性）
node scripts/check-architecture.mjs
```

- **不要私自执行 `flutter build` 构建项目**，构建过程太慢太卡，修改完代码后由用户自行调试验证。
- lint 规则来自 `analysis_options.yaml`：强制要求 `if` 语句必须有花括号 `{}`（`curly_braces_in_flow_control_structures: true`）。
- 提交前运行 `node scripts/check-architecture.mjs`；`[FAIL]` 必须修复（越层依赖 / 缺首行注释 / >500 行 / MethodChannel 不唯一），`[WARN]` 为 >300 行的拆分提示。

## 项目架构

SnPlayer 是 Flutter Android 视频加密管理应用，使用 AES-256-CTR + PBKDF2 加密保护视频文件，兼容 MewTool `.enc` 格式。

### 分层架构（自上而下）

```
screens/          # 页面级 UI，组装 widgets + 调用 providers
widgets/          # 可复用 UI 组件（播放器控制、视频卡片、菜单等）
providers/        # 状态管理（Provider + ChangeNotifier），持有业务状态
services/         # 核心业务逻辑（加密、存储、缩略图、权限）
models/           # 纯数据模型（VideoItem、VideoFolder、ProcessingState）
config/           # 密码学常量、目录名、版本号
theme/            # Design Token 体系（颜色、间距、字号、圆角、时长、尺寸）
utils/            # 纯函数工具（文件工具、加密工具、颜色工具、可取消令牌）
```

依赖方向：`screens → widgets/providers → services → models/config`，上层不跨过 services 直接访问底层。`utils/` 和 `theme/` 是横向工具层，各层均可引用。**providers 禁止 import widgets/screens**；services 禁止反向 import 上层；`crypto_service` 不得依赖播放缓存（缓存写入见 `services/playback_cache_writer.dart`）。

### 入口与状态注入

`lib/main.dart` 使用 `MultiProvider` 注入两个顶层 Provider：

- **FolderProvider** — 文件夹 CRUD、当前选中文件夹、筛选逻辑
- **VideoListProvider** — 列表状态门面：列表 CRUD/筛选缓存/处理状态，导入导出与缩略图队列分别委托 `services/video_import_service.dart`、`video_export_service.dart`、`providers/thumbnail_loader.dart`（元信息后台补全拆至 `providers/metadata_backfill_loader.dart`）

首页为 `VideoListScreen`，固定浅色 GitHub Primer 风格（对齐参考项目 fnEncryptedPlayer，不再跟随系统暗色），播放页固定深色 GitHub Dark 风格。主列表页已按职责拆分：卡片操作分发在 `screens/video_actions_handler.dart`，列表页交互流程在 `screens/list_actions_handler.dart`，顶部工具栏（搜索输入/排序下拉/卡片·紧凑切换）在 `widgets/video_list_toolbar.dart`，视频集合（网格/紧凑双视图，2 列 16:9 无圆角缩略图；紧凑行为无缩略图 44px 行）与底栏在 `widgets/video_collection.dart`、`widgets/video_list_bottom_bar.dart`，缩略图展示状态在 `widgets/video_thumbnail.dart`；视图模式、排序与搜索关键词由 `VideoListProvider` 持有（`models/video_sort.dart` 定义规则；搜索按显示名忽略大小写，与文件夹筛选叠加；切换/排序/搜索后重置可见区并重载缩略图）；三段式播放策略统一在 `services/playback_source_resolver.dart`（仅应用内播放使用），详情弹窗与确认/输入对话框分别在 `widgets/video_detail_sheet.dart`、`widgets/video_dialogs.dart`。视频工具（分割合并/压缩）入口在 `screens/video_tool_launcher.dart`，统一页为 `screens/video_tools_screen.dart`（分割合并/压缩页签、常驻预览、裁剪时间轴、片段草稿、压缩批量列表，控件在 `widgets/video_tools/`；预览控制、裁剪草稿/批量状态与工作流分别在 `screens/video_tools_preview_controller.dart`、`screens/video_tools_trim_draft.dart`、`screens/video_tools_batch_compress.dart`、`screens/video_tools_workflow.dart`）；核心管线在 `services/video_tool_pipeline.dart`（认证命名 → 解密源 → 原生 Media3 Transformer → 加密提交 → 成功后生成缩略图），阶段执行抽在 `services/video_tool_pipeline_stages.dart`；模型/配置/纯函数在 `models/video_*.dart`、`config/video_tools.dart`、`utils/video_tool_*.dart`，操作编排在 `providers/video_tool_operations.dart`。播放页 `screens/video_player_screen.dart`（深色顶栏/常驻控制栏/PiP/加载与错误视图）的播放生命周期拆至 `screens/player_session.dart`（世代/销毁守卫、三段式源解析、await 释放、续播保存），统一 seek/暂停/从头开始由 `services/playback_seek_coordinator.dart` 协调；系统 UI 与续播提示拆至 `screens/player_page_actions.dart`；流式解密代理按 HTTP 层（`streaming_decrypt_proxy.dart`）、协议工具（`services/streaming/proxy_protocol.dart`）、原生区间读取（`native_crypto_accelerator.dart`，不可用时由 `dart_crypto_range_source.dart` 兜底）分层，按“拉一块、解一块、写一块”工作，无 Worker 推块、ack 窗口或块缓存。通用确认/输入弹窗统一走 `widgets/app_dialog.dart`，进度弹窗外壳与路由所有权统一在 `widgets/app_progress_dialog.dart`；缓存/工具临时件在途保护统一在 `services/cache_activity_registry.dart`，临时文件命名与启动清扫契约在 `utils/temp_file_names.dart`、`services/temp_file_sweeper.dart`。文件夹删除/移动与目录内写入通过 `services/folder_coordinator.dart` 协调；输出路径不覆盖预留由 `services/output_path_coordinator.dart`、`services/v3_output_writer.dart` 统一。

### 加密核心（services/crypto_service.dart）

加密算法：**AES-256-CTR（内容）+ AES-256-GCM（名称槽）+ PBKDF2-HMAC-SHA256（10 次迭代）**

> **安全说明**：PBKDF2 迭代次数仅 10 次（非标准的 100,000+），安全性靠密钥本身强度而非 KDF 迭代。默认密钥为固定常量；若用户使用自定义密码，建议将 `pbkdf2Iterations` 提升至 100,000 以上（需与 snVideoEditor 同步）。

文件格式（v3，完整布局见 `docs/encrypted-file-format.md`）：
- 固定 4096 字节头：magic `SNENC3\r\n`、版本 3、头长 4096、keyMode(0 默认/1 自定义)、明文长度、fileId(16B)、Salt(16B)、IV(16B)、媒体扩展名(32B)，以及偏移 512/2304 的两个 1792B 名称槽
- 偏移 4096 起为原文件连续 AES-256-CTR 密文；计数器 = IV + floor(明文偏移 / 16)（大端 128 位）
- PBKDF2 一次派生 64B：前 32B 为内容密钥，后 32B 为名称密钥；名称槽为 AES-256-GCM（AAD = 头前 512B + 槽序号 + generation + nonce），双槽交替写，取校验通过且 generation 最大者
- 物理名 `sn3_<fileId 小写 hex>.enc`；显示名称与创建时间只在名称槽，改名只写另一槽，不重写视频密文

关键设计：
- **Android 原生 AES-CTR 优先**（`android/.../crypto/NativeCryptoCodec.kt`、`NativeCryptoController.kt`）：整文件加解密单遍顺序读写，不再拆分临时 chunk；流式播放按区间拉取。Kotlin 只接收 key/已递增计数器与读写偏移，不解析 v3 头；`cryptoProbe` 失败或非 Android 时回退现有 Dart Isolate/并行调度。改动原生实现后必须用 `test/fixtures/v3_vectors.json` 同源向量做字节比对。
- `CryptoService` 使用 **Isolate** 在后台线程执行加解密，避免阻塞 UI；≥64MB 自动走 2-6 路并行分块（`parallel_crypto_scheduler.dart`，加/解密共用同一参数化调度流程，异步批量合并 + 复制总量校验），否则串行。并行失败时清理临时 chunk 与损坏输出，进度回调单调递增。历史教训：并行路径曾因 `_writeBatchToOutput` 用 `FileMode.write`（等同 `O_TRUNC`）重复打开输出文件而清空已写入的文件头，现整个并行流程复用同一 `RandomAccessFile` 句柄（`try/finally` 关闭）。`CryptoIsolateRunner` 的超时覆盖 spawn/握手/执行，Worker 异常退出会尽快失败，任何路径都关闭端口并回收 Isolate。
- 完整加密/解密以开始时的源文件大小/头部明文长度为快照，严格校验输入与产物长度，处理期间源变化即失败并清理输出；部分解密临时件由托管 API 全程标记在途，回调结束或任何失败都删除。加密/解密仍没有中途取消接口，取消只会在当前步骤结束后生效。
- 解密到播放缓存（`PlaybackCacheWriter.decryptToCache`）通过 `AtomicFileWriter` 写 `snplayer_tmp_*` 暂存件后原子 rename；写前/写中/播放期用 `CacheActivityRegistry` 显式加租约；rename 失败时若目标缓存大小等于期望解密大小则视为并发赢家已就位；写后容量清理（500MB LRU）跳过受保护文件。
- 加密导入（`VideoImportService.importVideos`）、视频工具输出与解密导出统一走路径预留 + 原子暂存 + 提交前复检；导入/工具冲突失败不覆盖，导出冲突重选 `name (n)`。`V3OutputWriter` 承担 v3 输出身份分配、加密与提交，`V3CredentialVerifier` 统一名称槽 GCM 验证；V3 名称槽改名在应用内串行，写入前以最新 generation 做基线复检。
- 自定义密码解锁结果缓存在 `V3AccessCache`（进程内 Map，按 fileId+Salt 匹配，仅本次运行，不落盘）；默认密钥文件每次按 10 次 PBKDF2 重新派生 64B，不缓存。
- `crypto_isolate.dart` 是 Isolate Worker，在独立线程中执行 encrypt/decrypt 命令；全量/部分解密与并行分块共用同一双缓冲流式内核 `_streamProcess`（4MB 缓冲区，仅参数不同）。一次性命令的 Isolate 启动/握手/进度/超时/销毁脚手架统一在 `services/crypto_isolate_runner.dart`（`crypto_service` 与 `parallel_crypto_scheduler` 共用）。
- `utils/crypto_utils.dart` 是纯 Dart 密码学工具（`generateRandomBytes`/`deriveKeyFromPassword`/`createCtrCipher`/`incrementCounter`）；v3 头与名称槽编解码纯函数在 `utils/enc_v3_format.dart`（类型在 `enc_v3_types.dart`），不依赖 Flutter/Isolate，可跨平台使用。

配置分层：`config/crypto.dart` 只保留跨仓契约常量（头布局 / KDF / 计数器）；缓冲区与并行分块等实现调参见 `config/crypto_tuning.dart`（非契约，改后仍需 16 字节对齐回归）；缩略图、播放链路、存储删除的配置分别在 `config/media.dart`、`config/playback.dart`、`config/storage.dart`。

### 跨项目联动（snVideoEditor）

本 APP 的 `.enc` 格式与桌面端 **snVideoEditor** 共用，改动加密相关代码必须双向同步。

| 项目 | GitHub | 本地路径 |
| ---- | ------ | -------- |
| APP SnPlayer | https://github.com/851039536/SnPlayer | `E:\demo\app\sn-player` |
| 桌面端 snVideoEditor | https://github.com/851039536/snVideoEditor | `E:\demo\desktop\snVideoEditor` |

共享契约（不得单方面修改，字节布局以 `docs/encrypted-file-format.md` 为准）：

- 4096B 文件头：magic `SNENC3\r\n`、版本 3、头长 4096、keyMode、明文长度、fileId、Salt、IV、媒体扩展名、偏移 512/2304 双 AES-GCM 名称槽
- PBKDF2-HMAC-SHA256，**10 次迭代**，派生 **64B**（前 32B 内容密钥 + 后 32B 名称密钥）
- 默认密码：`SN-Video-Editor-2026-Default-Key!`
- AES-256-CTR，密文从偏移 4096 开始；计数器 = IV + floor(明文偏移 / 16)（大端 128 位）
- 密文必须是连续 CTR 流，不允许插入分块头；并行处理必须 16 字节对齐
- 名称槽为 AES-256-GCM（AAD = 头前 512B + 槽序号 + generation + nonce），双槽交替写、取 generation 最大者；物理名 `sn3_<fileId hex>.enc`

联动要求：

1. 修改上述任一参数、头部布局或计数器语义，必须同时修改两个仓库，并在同一次联动变更中完成。
2. 新增格式版本时，双方必须同时支持旧版本读取，并同步更新两个仓库的 `docs/encrypted-file-format.md`。
3. 性能优化（分块大小、并行、进度、取消、原子写）不得改变字节级契约；完成后做双向回归：APP 加密 → 桌面解密，桌面加密 → APP 播放。
4. 加密相关提交请在说明中标注联动影响，例如 `feat(crypto): ... (sync snVideoEditor)`。
5. 未完成对方仓库同步前，不要单独发布只改一端的加密变更。

联动验收（每次加密改动至少覆盖）：

- 桌面加密一个小文件 + 一个大文件（≥64MB），APP 能播放、拖动进度、导出；
- APP 加密一个项目，桌面能解密并播放；
- 确认头部 magic 为 `SNENC3\r\n`、版本 3、头长 4096，PBKDF2 为 10 次派生 64B。

#### 变动感知与通知（强制）

任一端加密契约文件发生提交，另一端必须能感知并确认，禁止只改一端不通知。

- **监控范围**：下方「加密相关文件」列出的全部文件（含两端 `docs/encrypted-file-format.md`），以远端默认分支为准。
- **检查命令**：`node scripts/check-crypto-sync.mjs`（需 Node.js）。脚本通过 GitHub REST API 拉取对端仓库各监控文件的最新提交，与 `scripts/crypto-sync-baseline.json` 的已确认基线比对；发现漂移时输出 `[DRIFT]` 并以退出码 1 结束。
- **执行时机**：改动加密相关文件前运行一次；提交加密改动后由对端运行一次；发版前必须通过（退出码 0）。
- **确认同步后**：运行 `node scripts/check-crypto-sync.mjs --update` 更新基线，并在提交说明标注 `(sync snVideoEditor)`。
- **通知义务**：发起加密改动的一方必须在提交说明写明联动影响并告知对端维护者；对端确认同步后更新自己仓库的基线，双方基线对齐后该轮联动才算完成。
- **网络限制**：本机 GitHub 仅 `api.github.com` 可达，脚本只走 REST API；匿名限额 60 次/小时（单次检查 3 次请求），必要时设置 `GITHUB_TOKEN`。
- **脚本同源**：桌面端 `E:\demo\desktop\snVideoEditor\scripts\check-crypto-sync.mjs` 与本仓库脚本内容一致（自动识别所在仓库并检查对端，桌面端可用 `npm run sync:check` 执行），修改脚本逻辑必须两端同改；基线文件 `crypto-sync-baseline.json` 各自独立维护。

加密相关文件：

- APP：`lib/config/crypto.dart`、`lib/utils/crypto_utils.dart`、`lib/services/crypto_service.dart`、`lib/services/crypto_isolate.dart`、`lib/services/parallel_crypto_scheduler.dart`
- 桌面端：`src/main/modules/crypto.ts`、`src/renderer/src/config/crypto.ts`、`docs/encrypted-file-format.md`

### 视频工具（裁剪 / 合并 / 压缩，Media3 Transformer）

- **范围**：输入仅支持 `mp4/m4v/mov/webm/3gp`（其他格式明确报错，不静默降级）；输出固定 MP4，处理结果**重新加密为 v3 新 `.enc` 保存到源视频所在文件夹（合并取首个片段文件夹），保留原视频、不覆盖**；不修改任何 v3 加密契约文件。
- **功能**：分割合并为参考项目式片段草稿流程——顶部常驻预览与双把手时间轴（起点/终点秒数输入、当前/选中读数、步进 5/10/15/20 秒、设为起止、拖动时暂停、精细两行、快捷键模式、Shift 精细拖动；选区默认整段，拖动手柄更新边界并预览，轨道点击/拖动定位），点「裁切到列表」把当前区间追加到片段列表（不立即生成文件；有剩余有效区间时自动把起点推进到上次终点），列表可勾选/上移/下移/删除，混合来源显示来源名，选中 1 段生成单片段、≥2 段按顺序一次合并（2~64 段），要求分辨率/旋转/音轨状态一致。**裁剪/合并默认「快速模式」**（原生自研无损流拷贝 `VideoStreamCopy.kt`：MediaExtractor + MediaMuxer，关键帧对齐起点 `SEEK_TO_PREVIOUS_SYNC`、按时间戳截断终点、多段顺序合并，不重编码；编码不在 MP4 白名单 `avc/hevc/mp4v-es/3gpp` + `aac/amr-wb/amr-nb` 或片段编码参数/CSD 不一致时直接报 `FAST_UNSUPPORTED` 提示切精确模式，**绝不回退重编码**；Dart 侧 `config/video_tools.dart` 白名单与 `VideoToolValidation.ensureFastCopySupported` 做同等预检；UI 可切「精确模式」走 Media3 Transformer 帧级精确重编码并显式关闭 transmux），快速模式下起点通过 `snapVideoKeyFrames`（MediaExtractor `SEEK_TO_PREVIOUS_SYNC`）吸附到最近关键帧并在界面提示（探测走 `VideoKeyframeService`：play_cache 明文缓存 → 部分解密 → 跳过，绝不为吸附全量解密），快速合并额外要求视频/音频编码 MIME、采样率、声道一致；原生完成/失败事件回传 ExportResult 诊断（编码器名/转换过程）并写日志，快速流拷贝完成事件按 TRANSMUXED 上报。从视频卡片操作面板进入工具页时自动把当前视频加入压缩队列（切到压缩页签即可直接开始）；压缩页签可批量添加最多 16 个视频共用参数（每视频独立生成新文件）：分辨率 720p/480p（只缩小）+ 视频码率白名单 500/380/370/360/350/340/200 Kbps（默认 500，720p→500 / 480p→350 推荐）+ 音频码率 32/64/96/128/192（默认 32；源为 AAC/MP4 家族且所选码率不低于源音频时自动直通）+ 帧率上限 保持源/30/24（默认保持源；仅源帧率高于上限时经 `FrameDropEffect` 丢帧，不补帧）+ 设备支持时的 H.265 硬件编解码（默认仍为 H.264）。转码前对预测体积超过源文件 110% 的明显无收益任务直接跳过；转码后实际输出未至少缩小 5% 则不进入加密保存，临时件照常清理。HEVC 能力由 `getVideoCompressionCapabilities` 查询，要求硬件 HEVC 编解码支持 1280×720 横竖屏，仅成功结果缓存（查询失败本次按不支持、下次重试）；源帧率未知且选了帧率上限直接报参数错误，不静默忽略；精确/压缩固定只用硬件视频编码器（`HardwareVideoEncoderSelector` 从 Media3 默认选型结果中仅保留硬件编码器，保留默认的分辨率/码率/码率模式能力筛选），硬件不可用/编码失败直接报错不降级软件编码。参数/策略/命名/错误映射分别定义在 `config/video_tools.dart`、`utils/video_compress_planner.dart` 与 `utils/video_tool_*.dart`。
- **密码**：自定义密码视频执行工具时重新弹窗验证（仅局部持有明文密码用于解密与重新加密，不写入 `V3AccessCache`/磁盘/日志）；裁剪/压缩输出沿用源密码模式，合并输出沿用首个片段密码模式，其他自定义密码片段各自验证解密。
- **输出与名称**：`pickOutput` 通过 `V3OutputWriter` 分配并预留输出路径，同时持有文件夹写入租约；管线无论成功/失败/取消都在 finally 调用 `releaseOutput`，绝不按目标路径盲删可能已存在的成品。显示名一律来自名称槽 GCM 认证结果（工具不写解锁缓存）；缩略图只在加密提交成功后 best-effort 生成，失败不阻断成功，也不在提交前留下无主图。
- **临时文件与清理**：解密源与转码输出使用 `snplayer_tmp_vtool_*` 前缀放在 `play_cache`，全程持有 `CacheActivityRegistry` 租约，finally 删除后释放；旧 `vtool_*` 仍可由启动清扫/1 小时孤儿回收识别。全应用临时件采用统一前缀并登记在途，启动时单次清扫四个应用目录（LockVideo/UnLockVideo/play_cache/thumb_cache）的旧新已知临时件，普通文件与正式缓存不触碰；`AtomicFileWriter` 仍负责失败自清理。
- **任务/取消**：前台单任务串行（`VideoToolOperations.isBusy` + 原生 BUSY 双保险），**非模态后台进度**：任务状态集中在 `providers/video_tool_task_controller.dart`（挂在 `VideoListProvider.videoToolTask`），`VideoToolUi.runProgress` 不再弹模态窗，列表页与工具页顶部显示 `VideoToolTaskBanner`（阶段/文件名/进度/取消），执行中可返回浏览列表、可播放查看，暂不允许发起新任务；任务期间由 `FileIntentGateway.setVideoToolTaskActive` 通知原生 `VideoToolForegroundService`（前台服务 dataSync + `PARTIAL_WAKE_LOCK`）保活，覆盖解密/转换/重加密全过程，息屏或切后台不暂停、不被冻结，常驻通知实时展示阶段/文件名/百分比与进度条（`updateVideoToolTaskNotification`），结束/取消/Activity 销毁时停止；单文件结束后保活延迟 3 秒关闭，批量压缩连续文件共用同一次前台服务会话（避免应用退后台后重复 startForegroundService 被 Android 12+ 拒绝）；命名前/解密前/探测/转码/保存各有取消检查，转码阶段取消通过 `cancelVideoTransform` 立即生效；加密提交成功即视为成品，之后收到取消不再回滚成品，只跳过缩略图。原生任务状态在专用 `HandlerThread("SnVideoTransform")` Looper 上（Media3 精确/压缩阶段）或独立工作线程 `SnVideoStreamCopy`（流拷贝，支持即时取消、进度经主线程回发），取消/完成经 handler 归位；看门狗双层：进度停滞 5 分钟无事件判挂死 + 整体上限 `clamp(10 分钟 + 处理内容时长×4, 30 分钟, 240 分钟)`（裁剪按选区、压缩按全片、合并按各段和，常量在 `config/video_tools.dart`），精确/压缩阶段每 1 秒心跳回发当前进度避免假挂死（GL 帧处理执行器由控制器传入并托管为 `SnVideoGl` 线程，避免 Media3 默认 release 的 500ms `awaitTermination` 在息屏/卡顿时误报 `Release timed out` 并丢弃已完成导出；`transformer.cancel()` 会等内部释放完成后再返回，随后关闭该线程池）；取消必须等原生 Cancelled 事件（流拷贝要等拷贝线程退出，取消尾不按超时当已取消，取消调用失败报 `VIDEO_TOOL_CANCEL_FAILED`）；合并管线同源多段只 pin/解密/探测一次，且每源解密后立即探测并做快速白名单/兼容性校验（失败即停；`video_tool_merge_sources.dart`）；原生整文件加解密 ≥64MB 时超时按 1MB/s 最保守吞吐缩放（`native_crypto_accelerator.dart` + `config/crypto_tuning.dart`，不触碰加密监控文件）；解密/加密底层 Isolate 仍不可中断，会在当前步骤结束后中止。

### 视频播放策略（三段式降级）

`VideoPlayerScreen` 加载视频时按以下优先级尝试：

1. **磁盘缓存命中** — `PlaybackCacheManager` 校验缓存完整性（大小匹配 + 文件头非零验证），有效则直接播放本地文件
2. **流式解密代理** — 启动本地 HTTP 代理服务器（`StreamingDecryptProxy`），利用 AES-CTR 随机访问特性 + 原生播放器 HTTP Range 请求实现按需解密：
   - **拉取式区间解密**：每个 Range 请求独立从头按“首块 64KB、后续 256KB”向 `CryptoRangeSource` 拉取明文，写响应并 flush 后再拉下一块；靠拉取形成背压，无需请求 ID、ack、取消墓碑或块缓存
   - **原生优先、Dart 兜底**：Android 通过唯一原生通道调用 `javax.crypto` 的 `AES/CTR/NoPadding`（`cryptoProbe` 探测一次并缓存）；计数器递增与密文偏移仍由 Dart 的 `CryptoUtils.incrementCounter`/`alignDown` 计算。通道或提供方不可用时走 `DartCryptoRangeSource`（长驻 Isolate，串行请求/应答）
   - **完整性**：读取不足请求长度即报错并提前重置连接，绝不零填充成功；区间长度不符直接停止拉取
   - **连接断开处理**：提前终止时 `detachSocket().destroy()` 发 RST 重置 TCP，让播放器明确收到中断信号并发起新 Range 请求
3. **全量解密回退** — 前两种方式不可用时，解密整个文件到 play_cache 缓存路径再播放，**产物保留为缓存**（二次播放阶段 1 直接命中），生命周期由过期/LRU 清理管理；解密期间播放页 loading 视图显示线性进度条 +「正在解密 xx%」。注：流式代理是纯内存解密（无块缓存），不落盘、不产生磁盘缓存

缓存策略：`PlaybackCacheManager` 缓存最多保留 3 天，LRU 淘汰上限 500MB；缓存命中/写入/播放期通过 `CacheActivityRegistry` 记录最近使用并持有显式租约（不再用 mtime 猜在途）。TTL、LRU、孤儿回收和 `VideoListProvider.clearAllCache()` 删除时跳过有租约或 `ActiveTempRegistry` 在途标记的文件；最近使用过但已无租约的正式缓存可被用户清空。用户清空除递归清空 `play_cache`/`thumb_cache` 外，还清空应用缓存根目录（`PathProviderService.getAppCacheRoot()`）下其它条目（文件选择器缓存副本、插件临时目录等残留），同样跳过受保护文件并移除空目录。播放缓存命名为 `play_<videoId>.<真实媒体扩展名>`，缓存键由调用方以 v3 文件头的 `fileId` 与 `mediaExtension` 构造并全程必传，读取只认新名字，不按路径猜身份也不回退旧名；`PlaybackCacheNaming.isManagedFileName` 同时识别待回收的旧 `play_*.mp4` 供清理使用。除启动清理（延迟 5 秒避免与首屏竞争 IO）外，每次 `PlaybackCacheWriter.decryptToCache` 写入后也触发容量清理；启动清扫另在初始化时单次回收四个应用目录的已知旧新临时件。启动清理在 `VideoListProvider._runStartupCacheCleanup` 编排（延迟 5 秒）：`PlaybackCacheManager.cleanupPlayCache()` + `ThumbnailService.cleanupExpiredCache()`。

### 加解密进度 UI

所有前台加解密操作均有可见进度（底层 Isolate 进度经 `onProgress` 回调逐层上报）：

- **CryptoProgressDialog / VideoToolProgressDialog**（共享外壳：`widgets/app_progress_dialog.dart`；各自 UI：`widgets/crypto_progress_dialog.dart`、`widgets/video_tools/video_tool_progress_dialog.dart`）— 统一展示体、路由所有权与关闭逻辑：标题/文件名/线性进度/百分比/可选操作，batch 显示「第 n/总数 个」；controller 按整数百分比节流，`PopScope` 与遮罩屏蔽返回，关闭只移除自己持有的 Route（即使被其他路由覆盖也不误弹栈顶），controller 在路由完全卸载后才释放。无按钮阻塞 loading 用 `AppProgressDialog.showLoading/runLoading`，缓存清理也使用它
- **加密导入** — `VideoListProvider.pickVideoFiles()` 选文件后由列表页调 `encryptVideos()` 批量加密，全程模态进度对话框（文件名/第 n 个/百分比），完成后 SnackBar 汇总成功/失败数；加密期间视频尚未入列表，不写 processingState
- **解密导出** — 进度双通道：模态进度对话框 + 视频卡片角标徽章（processingState 文本）
- **应用内播放全量解密回退** — 播放页 loading 视图内显示线性进度条，setState 同样按整数百分比节流

### 存储与文件管理

- **`StorageService` / `FolderCoordinator` / `FolderMetadataService`** — 管理加密视频目录（`MewTool/LockVideo/`）和解密导出目录（`MewTool/UnLockVideo/`），扫描加密库根与一层直属文件夹内的 `.enc` 文件（清理历史残留 `.tenc`）并统计，不进入嵌套目录或符号链接；`initDirectories` 进程内只执行一次启动临时件清扫。视频移动用路径预留 + `FolderCoordinator` 写入租约；文件夹增删改与物理目录一致：删除由协调器独占并拒绝有活动写入（notEmpty），物理删除失败会回滚元数据并返回失败。元数据读改写串行，损坏文件唯一备份，瞬态 IO 读取失败不返回可覆盖空表。`V3OutputWriter` 向文件夹分配输出时持有写入租约，删除文件夹不会留下无元数据孤儿视频。文件夹元数据文件为应用私有支持目录的 `folders.json`（旧共享库 `.folders.json` 首次读取一次性迁移并把旧索引/损坏备份移出共享目录）；物理文件夹 ID 必须是单个安全路径段，新文件夹使用 `folder_<32位hex>`，旧 ID 继续有效；所有路径拼接经 `VaultPath`/`PathProviderService` 校验，拒绝穿越、保留名与符号链接。v3 文件命名契约在 `utils/encrypted_file_naming.dart`，显示名称/创建时间只来自名称槽。详见 `docs/storage-layout.md`
- **`PlaybackCacheManager` / `PlaybackCacheWriter`** — 播放缓存清理策略与读/写单元：缓存路径按 `play_<videoId>.<真实扩展名>` 生成（`PlaybackCacheKey` 必传），完整性校验（文件大小比对 = enc 大小 − headerSize，+ 前 64 字节非全零防御性验证）与原子写入在 `PlaybackCacheWriter`（命中 touch 供 LRU、显式 `CacheActivityRegistry` 租约、并发赢家容忍、写后容量清理）；`PlaybackCacheManager` 负责单次目录遍历完成过期清理（3 天）+ LRU 总量淘汰（上限 500MB，支持 exemptPath 豁免）+ 孤儿临时文件回收（1 小时阈值）+ 用户清空，按 `PlaybackCacheNaming.isManagedFileName` 识别新缓存与待回收旧缓存。启动/写入缓存与播放中的缓存均由租约保护，正在写入超过 2 分钟也不会被用户清理误删
- **`ThumbnailService`** — 生成缩略图（对齐 fnEncryptedPlayer：宽度 320px 等比、优先取第 0 秒帧、失败/为空回退第 1 秒帧），只作为可再生的临时缓存存放于应用缓存目录 `thumb_cache/{videoId}.jpg`，**不再在媒体目录生成 `.tenc` 文件**（扫描时清理历史残留 `.tenc`）；历史 480px 旧规格或损坏缓存通过 `utils/jpeg_dimensions.dart` 宽度校验惰性删除并由后台队列按新规格重建。后台通过部分解密（前 30MB）从加密视频生成缩略图，避免全量解密开销；部分解密失败（moov 在尾部）回退全量解密。缩略图落盘为原子暂存 + rename；生成/补全任务按代际与对象身份提交，删视频/清缓存/刷新代际切换时过期结果不写回，且清掉已生成的无主图；扫描后按存活 id 清理孤儿缩略图与元信息
- **视频元信息（时长/分辨率）** — 缩略图生成时在同一次部分解密中顺带读取元信息（`services/video_metadata_service.dart` → 原生 `getVideoMetadata`）；缩略图已缓存但缺元信息的视频由 `ThumbnailLoader` 在缩略图队列之后串行经 `MetadataBackfillLoader` 独立部分解密补全。结果由 `services/video_metadata_store.dart` 经 `JsonMapStore` 持久化到应用支持目录的 `video_metadata.json`，扫描时回填到 `VideoItem`（`durationMs`/`videoWidth`/`videoHeight`）。`JsonMapStore` 是单飞加载、临时文件原子写、损坏先备份、瞬态读失败不把空表写回；调用方对后台写入/删除的瞬态失败只记录日志，避免未处理异常。宽高 <=0 或时长 <=0 视为无效并重试/由播放页补全；详情页随元信息就绪刷新
- **`PathProviderService`** — 统一存储布局入口：从平台外部存储目录推导 `Download`（结构不符直接失败，不写死/不猜路径），提供加密库根、导出根、应用支持目录、文件夹索引、缓存目录、受管目录清单与经校验的加密库路径；`config/storage.dart` 保留 `MewTool`/`LockVideo`/`UnLockVideo` 历史磁盘名
- **`SafeDeleteHelper`** — 安全删除：零覆写（1MB 块，append 模式打开避免 O_TRUNC 截断导致覆写失效）+ 指数退避重试（3s→6s→12s→24s→30s），另有快速删除模式（3 次简单重试）用于播放缓存临时文件

### Android 原生通信

`MainActivity.kt` 通过 `MethodChannel("com.snplayer.sn_player/file")` 提供文件意图/元信息/名称槽写入/画中画/视频处理等原生方法（Dart 侧唯一入口 `services/file_intent_gateway.dart`，统一事件分发 `pipModeChanged` 与 `videoTransform*`）：

- **openFolder** — 打开文件管理器到指定目录：三级降级策略（`file://` URI → SAF `content://` URI → `ACTION_OPEN_DOCUMENT_TREE` + `EXTRA_INITIAL_URI`）
- **getVideoMetadata / getVideoToolProbe / getVideoCompressionCapabilities** — 前两者共用 `video/VideoMetadataExtractor.kt` 的唯一 `MediaMetadataRetriever` 读取器（时长/宽高按旋转角归一，另含轨道/码率/MIME；轨道格式另提供音频码率供 AAC 直通判定），在 MainActivity 单线程执行器上运行、主线程回传 Result，不阻塞平台主线程；能力查询经 `VideoEncoderCapabilityProbe` 在同一执行器枚举并缓存硬件 HEVC 编解码能力（只缓存成功结果，异常不缓存）；轨道探测 `VideoTrackFormatExtractor` 读取失败直接抛错（不返回空格式），Dart 侧快速/合并校验对缺失编码字段直接报探测失败；Dart 侧元信息查询失败返回 null
- **writeFileRange** — 原生 `RandomAccessFile` 原地覆写指定字节范围（不截断、不追加，越界报错），用于名称槽写入，规避 Dart `FileMode.append` 在 POSIX 的 O_APPEND 语义
- **enterPip** — 进入系统画中画（`PictureInPictureParams` + 视频宽高比）；`onPictureInPictureModeChanged` 经同一通道回调 `pipModeChanged` 通知 Dart 隐藏/恢复顶栏与控制栏（`AndroidManifest.xml` 已声明 `supportsPictureInPicture` / `resizeableActivity`）
- **startVideoTransform / cancelVideoTransform** — 原生 Media3 Transformer 1.9.2 视频处理（与 `video_player_android` 的 `exoplayerVersion` 对齐，Gradle 依赖在 `android/app/build.gradle.kts`）：`video/VideoTransformController.kt` 单任务互斥、精确裁剪（`setStartsAtKeyFrame(false)`）、`EditedMediaItemSequence` 合并、`VideoEncoderSettings`/`AudioEncoderSettings` 目标码率 + `Presentation` 缩放；压缩显式请求 VBR、可切 H.265（视频编码固定硬件编码器 `HardwareVideoEncoderSelector` 从 Media3 默认选型结果中仅保留硬件编码器，保留默认能力筛选，硬件失败直接报错，不回退软件编码）、用 `FrameDropEffect` 限制帧率，AAC 音轨在源容器与码率条件满足时通过 transmux 直通；事件 `videoTransformProgress/Completed/Failed/Cancelled`；Dart 侧 `VideoToolRunner` 按 taskId 过滤并加整体/停滞看门狗，取消等待原生 Cancelled 事件（不设超时兜底）

权限模型：声明 `MANAGE_EXTERNAL_STORAGE` 用于完全文件访问；应用内播放，已移除第三方播放器跳转与 FileProvider 配置。

### 权限管理（PermissionService）

权限策略（不再把只读媒体权限当完全访问）：
1. Android 11+（`manageExternalStorage` 状态非 `restricted`）：数据主流程只接受 `manageExternalStorage` 已授予；未授予时展示授权引导，不进入初始化/导入，也不以 `storage`/`videos` 降级为成功。
2. Android 10 及以下（`manageExternalStorage` 为 `restricted`）：使用传统 `storage` 权限。
3. `PermissionService` 只检查/请求，不自行跳设置；页面显式单次跳转。`VideoListScreen` 注册生命周期观察，授权后返回前台自动继续初始化或待执行导入；启动失败显示错误与重试，不会永久停在 loading。

### Design Token 体系

`lib/theme/` 提供完整的语义化 Design Token，禁止在页面/组件中硬编码样式值：

| Token 文件 | 内容 |
|-----------|------|
| `app_colors.dart` | 固定浅色 GitHub Primer 列表色板（brand `#0969da`/success/warning/error/background `#f6f8fa`/surface/border）+ 8 种文件夹预设色 + 播放器深色 GitHub Dark token（`playerBackground #0d1117`/`playerSurface #161b22`/`playerAccent #58a6ff` 等） |
| `app_spacing.dart` | 8 级间距（4/6/8/12/16/20/24/32px） |
| `app_radius.dart` | 圆角 token（sm/md/lg/xl/xxl + GitHub 风格 card/button 6px、menu 8px、modal 12px） |
| `app_font_size.dart` | 字号 token（12/13/14/16/18/20/22px） |
| `app_duration.dart` | 动画时长（standard 120ms） |
| `app_sizes.dart` | 图标、按钮、顶栏高度与播放器触控尺寸 |
| `app_theme.dart` | 固定浅色 GitHub Primer 主题（Material 3 显式 ColorScheme；Card 6px 圆角 + border；Dialog/BottomSheet 12px 白色；SnackBar 深色） |

### 播放器组件架构

播放器视觉与核心交互对齐 fnEncryptedPlayer（不引入 chewie 等第三方播放器 UI 库）：

- **PlayerTopBar** — 顶栏（48px、`#161b22`、底部细边）：返回按钮 36×36、标题单行 16/600；自定义密码文件显示「更换密码」按钮（校验后更新 `V3AccessCache` 并重建播放源）
- **PlayerControls** — 常驻底部控制栏（不再自动隐藏）：进度条 + 操作行（播放/暂停、时间 `m:ss / m:ss`、−10s/+10s 文本按钮、倍速、画中画、全屏）。播放按钮含 500ms 重试机制（流式代理下 seek 后可能暂停）
- **PlayerGesture** — 手势层（对齐 fn）：长按 1s 进入 3x 快进（松手/取消/转拖动恢复原倍速）；单指横滑 seek（按画面宽度 × 时长 × 0.5 比例映射，拖动中仅显示目标时间预览，松手才 seek，避免加密视频频繁 seek 卡死，seek 后 100ms 延迟恢复播放）；单击不切播放、双击不切全屏
- **PlayerProgressBar** — 深色进度条：轨道/缓冲/已播（`#58a6ff`）分层、滑块、点击跳转；拖动时把目标时间回传控制栏时间标签预览，松手提交；时长格式 `m:ss`（超 1 小时 `h:mm:ss`）
- **SpeedSelector** — 倍速选择底部弹窗（8 档 0.5x / 0.75x / 1.0x / 1.25x / 1.5x / 2.0x / 2.5x / 3.0x，`config/playback.dart` 单一定义），选中高亮
- **PlayerLoadingView / PlayerErrorView** — 深色加载态（准备播放/全量解密 xx% 进度）与错误卡片（`#161b22` 圆角 12px + 返回）

断点续播：`services/playback_position_store.dart` 以 `VideoItem.id` 为键把播放位置与总时长持久化到应用支持目录的 `playback_positions.json`（内存缓存 + 串行化写盘，60 天过期、最多 200 条）。续播阈值对齐 fn：时长 ≥ 20 秒且位置 ∈ [10 秒, 时长−10 秒] 才可续播/保存，否则移除条目；播放页初始化后自动跳转到上次位置并提示「已从 m:ss 继续播放」（可点「从头开始」清除记录）；播放中每 5 秒、暂停时及退出页面时保存；视频删除时同步清除记录。

### 关键代码规范

- **if 语句必须有花括号 `{}`**，即使只有一行语句也不能省略（lint 规则强制执行）
- **禁止私自执行 `flutter build` 构建项目**，太慢太卡，由用户自行验证
- 缩略图采用**分批懒加载**策略：只加载可视区内的视频缩略图，滚动时动态加载新进入视口的；缓存文件位于应用缓存目录，清空缓存后可自动重新生成
- 后台缩略图生成使用队列机制，避免并发生成导致性能问题

### 强制规则：文件头注释

所有 `.dart` 文件顶部必须包含注释，简要说明文件功能。禁止遗漏或写 "TODO" 占位。生成文件（如 `*.g.dart`、`generated_plugin_registrant.dart`）不在此规则适用范围内。

格式：

```dart
// lib/services/xxx.dart — 文件功能说明
```

或单行（较短）：

```dart
// 文件功能说明
```

### 强制规则：单文件行数上限

单文件代码行数是衡量可维护性的关键指标。超过阈值必须拆分重构。

#### 分级标准

| 级别 | 行数范围 | 评价 |
|------|---------|------|
| 理想 | ≤ 200 行 | 职责单一，易读易维护 |
| 可接受 | 200 ~ 300 行 | 轻微超限，可留可不拆 |
| 需要关注 | 300 ~ 500 行 | 建议重构，考虑拆分 |
| 严重超标 | 500 ~ 1000 行 | 强烈建议拆分 |
| 必须重构 | ≥ 1000 行 | 不可维护，必须拆分 |

#### 不同场景建议

**UI 层（screens/、widgets/）：**

- 理想范围：200 ~ 300 行
- 可接受：300 ~ 500 行
- 超过 500 行 → 应拆分：提取子 Widget、将大段 `build` 逻辑拆为私有方法或独立组件文件

**业务类/服务层（services/、providers/）：**

- 理想范围：200 ~ 400 行
- 单一职责原则下，一个类不应超过 300 行
- 超过 800 行 → 几乎必然违反单一职责原则

**单一方法/函数：**

- 最佳实践：≤ 30 行（Rule of 30）
- 超过 50 行 → 应考虑提取子函数（`build` 方法尤其如此）

> ESLint 参考：`max-lines` 规则默认建议 300 行触发警告（跳过空行与注释）。

#### 关键考量：不只看行数

行数只是表象，真正需要优化的判断标准包括：

| 指标 | 阈值 |
|------|------|
| 行数 | > 300 行应警觉，> 500 行必须拆 |
| 圈复杂度 | 单个函数 > 10 ~ 15 |
| 嵌套深度 | 超过 4 层 |
| 职责数量 | 一个文件做 > 1 件事 |
| PR 变更行数 | > 400 行 reviewers 开始丧失注意力 |

#### 快速判断法

问自己 3 个问题：

1. **滚轮滑多少次才能看完？** — 超过 3~4 屏（约 300 行）就有问题
2. **能用一个短句说清它的职责吗？** — 如果不能，职责太多
3. **改了需求 A，会不小心影响 B 吗？** — 如果是，耦合太高

**结论**：300 行是警戒线，500 行是必须优化的硬阈值，1000 行以上属于不可维护代码。但更重要的是职责是否单一，而非机械按行数拆分。

### 强制规则：模块提取判定标准

> 核心原则：**重复远比错误抽象便宜。在同一个问题出现 3 次之前，不要抽象。** — Sandi Metz, The Wrong Abstraction (2016)

提取独立文件（模块化）不是"越拆越好"。错误的抽象比重复更难维护——它会固化错误的假设，让后续修改束手束脚。以下规则用于判断**什么条件下必须提取**以及**什么条件下不应提取**。

#### Flutter Widget 提取判定（widgets/ 目录）

**必须提取（高置信度）**

| 条件 | 说明 | 引用 |
|------|------|------|
| 被 2 个以上父 Widget/页面复用 | DRY 原则的最小触发阈值。仅 1 处使用的 Widget 不应提取为独立文件（除非满足以下其他条件） | Rule of Three |
| 文件超过 500 行硬阈值 | 见上方「单文件行数上限」规则 | 项目硬规则 |
| 含有独立复杂的内部状态管理（StatefulWidget 有 ≥3 个状态字段 + 对应的操作方法） | 构成一个可独立理解、独立测试的 UI 概念单元 | 单一职责原则 |
| 通过"紧密耦合组件"测试 | 子 Widget 在父 Widget 语境下有明确独立的子领域含义，且不是单纯的外观包装（如 `VideoCard` 之于 `VideoListScreen`） | Vue 官方风格指南 § 紧密耦合组件（理念通用） |

**不应提取（过度模块化）**

| 条件 | 说明 |
|------|------|
| 仅被 1 个父 Widget 使用且是薄壳包装 | 仅含 `child` 透传 + 极简状态（≤2 个状态字段）+ 简单样式外壳。提取后父 Widget 反而更难阅读（需跨文件跳跃理解完整 UI 流） |
| Widget ≤80 行且无独立业务逻辑 | 拆分带来的文件碎片化成本超过可读性收益；优先在同文件内提取私有 Widget 类或 build 子方法 |
| 仅是对原生 Widget 的简单封装 | 如 `Container` 包一层 `child`，没有独立的数据/行为逻辑 |
| 提取后父 Widget 反而更难阅读 | 代码阅读者需要在 2 个文件间来回跳跃才能理解一个完整的 UI 区域 |

> 反面案例（参考）：一个仅被 1 个父组件使用、~50 行、仅含 1 个展开状态 + 切换函数 + 内容透传的折叠区组件。无独立业务逻辑，是典型的薄壳包装，应合并回父组件。

**补充指引**

- **单例组件**（每页只用一次，如全局侧边栏/顶栏）：虽然只出现一次，但代表一个完整的独立 UI 区域（含自己的布局/样式/状态），应独立成文件
- **基础组件**（纯展示、通用可复用，如通用按钮/空态占位）：即使暂时只用一次，因其通用可复用性质，应独立成文件
- **同文件私有 Widget 优先**：仅在当前页面使用、无复用前景的子块，优先提取为同文件内的私有 `_XxxWidget` 类，而非新建 widgets/ 文件
