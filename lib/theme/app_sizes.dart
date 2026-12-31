/// 尺寸 Design Token
///
/// 用于图标、按钮、容器等固定尺寸场景，避免在组件中直接书写像素值。
/// 注意：本文件与 AppSpacing/AppRadius 互补，只定义独立的尺寸常量。
class AppSizes {
  AppSizes._();

  /// 12px — 微型图标（如状态徽标内图标）
  static const double iconXxs = 12.0;

  /// 16px — 图标按钮内图标（Codex R6 标准）
  static const double iconXs = 16.0;

  /// 20px — 小图标/卡片内图标
  static const double iconSm = 20.0;

  /// 22px — 列表/弹窗内图标
  static const double iconMd = 22.0;

  /// 24px — 标准图标
  static const double iconLg = 24.0;

  /// 28px — 播放器内大图标
  static const double iconXl = 28.0;

  /// 40px — 占位图标/大状态图标
  static const double iconXxl = 40.0;

  /// 28px — 紧凑图标按钮容器（弹窗菜单项图标底板）
  static const double iconButtonXs = 28.0;

  /// 36px — 小图标按钮容器
  static const double iconButtonSm = 36.0;

  /// 44px — 标准图标按钮容器/播放器主按钮
  static const double iconButtonMd = 44.0;

  /// 32px — 颜色选择色块
  static const double colorSwatch = 32.0;

  /// 120px — 文件夹标签最大宽度（超长名省略）
  static const double folderTabMaxWidth = 120.0;

  /// 64px — 空列表大图标
  static const double emptyListIcon = 64.0;

  /// 10px — 徽章内嵌迷你进度圈
  static const double badgeIndicator = 10.0;

  /// 1.5px — 状态徽标内迷你进度圈线宽
  static const double badgeStrokeWidth = 1.5;

  /// 8px — 连接状态圆点
  static const double statusDot = 8.0;

  /// 18px — 路径/列表分隔箭头
  static const double chevronIcon = 18.0;

  /// 44px — 文件夹标签栏高度（含上下留白，保证中文单行不裁切）
  static const double folderTabsHeight = 44.0;

  /// 220px — 播放页线性进度条宽度
  static const double linearProgressWidth = 220.0;

  /// 72px — 详情弹窗左侧标签列宽
  static const double detailLabelWidth = 72.0;

  /// 6px — 线性进度条高度（默认与对话框/播放页统一）
  static const double progressBarHeight = 6.0;

  /// 40px — 播放器进度条点击/拖动命中高度
  static const double playerControlHitHeight = 40.0;

  /// 4px — 播放器进度条轨道高度（轨道圆角取高度一半）
  static const double playerTrackHeight = 4.0;

  /// 14px — 播放器进度条滑块静止直径
  static const double playerThumbIdleSize = 14.0;

  /// 18px — 播放器进度条滑块拖动直径
  static const double playerThumbActiveSize = 18.0;

  /// 36px — 标准按钮/顶栏小按钮高度（GitHub 风格）
  static const double buttonHeight = 36.0;

  /// 48px — 播放器顶栏高度
  static const double playerTopBarHeight = 48.0;

  /// 36px — 播放器顶栏返回/更换密码按钮尺寸
  static const double playerTopBarButton = 36.0;

  /// 18px — 播放器顶栏返回图标
  static const double playerTopBarIcon = 18.0;

  /// 44px — 播放器触控按钮命中高度
  static const double playerTouchHeight = 44.0;

  /// 48px — 播放器进度条两端时间标签固定宽度（避免时间变化时进度条抖动）
  static const double playerTimeWidth = 48.0;

  /// 44px — 紧凑列表行高度
  static const double compactRowHeight = 44.0;

  /// 32px — 缩略图占位图标尺寸
  static const double thumbnailPlaceholderIcon = 32.0;

  /// 52px — 列表工具条（搜索/排序/视图切换）高度
  static const double toolbarHeight = 52.0;

  /// 36px — 工具条搜索框/控件高度
  static const double toolbarControlHeight = 36.0;

  /// 40px — 裁剪工具条步进/取点按钮高度
  static const double trimControlHeight = 40.0;
}
