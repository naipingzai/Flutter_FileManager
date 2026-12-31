# UI 设计规范（液态玻璃 + 非玻璃语义）

本文档描述 Flutter FileManager 的界面视觉体系：液态玻璃（Liquid Glass）令牌与组件、
非玻璃语义元素、文件条目展示规范、各页面应用方式与交互规则。工程结构与异步解耦规范见
[`DESIGN.md`](DESIGN.md)，功能清单见 [`README.md`](README.md)。

接口文件：

- 液态玻璃：`lib/ui/glass.dart`（令牌、`GlassShape`、`GlassSpec`、`GlassSurface`、`GlassTap`、
  `CompactIconButton`、`GlassToolbar`、`GlassTitle`、`GlassBackButton`、`GlassNavLeading`、
  `GlassAppBar`、`GlassButton`、`GlassChip`、`GlassSwitch`、`GlassDialogFrame`、`GlassMenuPanel`、
  `GlassMenuItem`、`GlassDarkScope`、`glassPageRoute`）。
- 非玻璃语义：`lib/ui/no_glass.dart`（`NoGlass` 统一接口）。
- 通用组件与弹窗：`lib/ui/widgets.dart`（`AppScrollbar`、`showGlassDialog` / `showConfirmDialog` /
  `showInfoDialog` / `showInputDialog`、`CardBox`、`SettingTile` / `SettingRow`、`NumberStepper`、
  `StatusChip`、`CountBadge`、`EntryThumbnail`、`EmptyPlaceholder`、`CenteredLoadingBox`、
  `FramedScrollArea`、`VerticalScrollProgress`）。
- 文件展示：`lib/ui/file_visual.dart`（`visualFor`、`FileTypeBadge`、双色文件夹图标）与
  `lib/ui/file_tiles.dart`（`FileEntriesView`、`_FileTile`、`_SwipeActionTile`）。

所有玻璃 UI 通过 `GlassSurface` 构建，非玻璃内容统一走 `NoGlass`；页面不手写玻璃模糊、
透明度或渐变参数。

## 0. UI 目录结构

```
lib/ui/
├── glass.dart                 # 液态玻璃接口：令牌 / GlassShape / GlassSpec / GlassSurface / 组件 / 路由
├── no_glass.dart              # 非玻璃语义：实底卡片 / 图标调色 / 圆形底
├── widgets.dart               # 通用组件与弹窗路由（CardBox / SettingTile / EntryThumbnail 等）
├── theme.dart                 # 主题令牌 / 语义色 AppColors / 背景预设
├── backdrop.dart              # AppBackground 应用背景 / MediaBackdrop 媒体模糊背景
├── page_nav.dart              # Dest 枚举 / 页面事件总线
├── file_visual.dart           # 文件类型图标配色 / FileTypeBadge / 双色文件夹图标
├── file_tiles.dart            # FileEntriesView 列表 / 网格展示与拓展功能按钮
├── app_image.dart             # 通用图片显示（直读 / SVG / 转换解码）
├── operation_progress.dart    # 全局操作进度层 / runWithProgress / runWithBusy
├── video_controls.dart        # 视频控制条
├── popups/                    # anchored_popup / sort_panel / toast / convert_dialog / file_dialogs / file_info_dialog
├── viewers/                   # file_open 与各查看器（文本 / Markdown / 文档 / 十六进制 / PDF / 图片 / 音视频 / 瀑布流 / 压缩包）
└── pages/                     # main / home / browse / favorites / recycle / search / settings / paste_target / tools_pages
```

## 1. 设计原则

- **中性玻璃**：所有玻璃层只使用中性白 / 黑 `BackdropFilter` 模糊 + 纯色低透明度填充 + 1px 浅色描边，
  不使用色彩或透明度渐变、顶部高光；彩色仅来自下方内容或主色 / 危险色强调（按钮 tint、文字、选中态）。
- **透明度固定 72**：全局常量 `kGlassTransparency = 72`（0 不透明 ~ 100 完全透明），
  不提供设置项；所有弹窗、弹层、卡片、工具栏使用同一透明度，保证观感一致、文字可读。
- **无外阴影**：玻璃外层不允许 `BoxShadow`（会透出灰白蒙版）；玻璃边缘只使用 1px 描边。
  外阴影只允许出现在底部 dock 的选中 / 按压指示框上。
- **参数统一**：所有正常玻璃表面使用同一组填充 alpha、模糊 sigma 与描边 alpha，不按卡片 / 弹窗 / 弹层区分加强或减弱；
  仅禁用态组件按 `kGlassDisabledStrength = 0.45` 同比降低填充、模糊、描边与图标透明度。图片、视频画面本身
  保持不透明或纯黑底；深色画面上使用黑色 tint（`GlassDarkScope` 或背景预设「深色」）。
- **统一形态语言**：`GlassSurface` 通过 `GlassShape` 配置形状，描边用 `foregroundDecoration` 绘制
  且不占用布局尺寸（圆角与尺寸令牌按外框计算）：`panel`（圆角 20，用于卡片 / 弹层 / 弹窗 /
  Toast / 菜单面板 / 控制条）、`inner`（圆角 14，用于设置项 / 输入框 / 弹层选中项 / 面板内轻玻璃）、
  `thumb`（圆角 10，用于预览条当前项玻璃边）、`pill`（全胶囊，用于标题 / 工具栏 / 标签 / 按钮 / 图标 /
  底部 dock / 预览条 / 页码）；页面不直接传圆角或透明度。
- **性能优先**：文件列表 / 网格条目使用 `NoGlass` 实底卡片，不叠加 `BackdropFilter`；
  玻璃模糊只用于数量有限的悬浮控件、工具栏、弹层与卡片。

## 2. 参数系统（GlassSpec）

实现：`lib/ui/glass.dart`。所有组件通过 `GlassSpec.of(context, enabled: ...)` 获取固定字段。

固定输入：`kGlassTransparency = 72` → `opacity = 1 - 72 / 100 = 0.28`。

| 字段 | 公式（`op = 0.28`） | 值 | 说明 |
|---|---|---|---|
| `opacity` | `1 - kGlassTransparency / 100` | `0.28` | 不透明度系数 |
| `blurSigma` | `op * 12` | `3.36` | `BackdropFilter` 高斯模糊 sigma |
| `fillAlpha` | `clamp(op * 0.80, 0, 1)` | `0.224` | 玻璃纯色填充 alpha |
| `borderAlpha` | `clamp(op * 0.65, 0, 1)` | `0.182` | 1px 描边 alpha |
| `borderColor` | `Color.lerp(白, outlineVariant, 0.55) + borderAlpha` | — | 白底 / 浅底上均可辨识的描边色 |

禁用态：`enabled: false` 时上述模糊、填充、描边统一乘以 `kGlassDisabledStrength = 0.45`，
图标 / 文字使用 `onSurface` alpha 0.38，且不响应点击。

## 3. 令牌（lib/ui/glass.dart）

| 令牌 | 值 | 用途 |
|---|---|---|
| `kGlassTransparency` | 72 | 固定透明度（全局） |
| `kGlassRadius` | 20 | `GlassShape.panel` 圆角（卡片 / 弹层 / 弹窗 / Toast / 菜单 / 控制条） |
| `kGlassInnerRadius` | 14 | `GlassShape.inner` 圆角（设置项 / 输入框 / 弹层选中项） |
| `kGlassThumbRadius` | 10 | `GlassShape.thumb` 圆角（预览条当前项玻璃边） |
| `kGlassPillRadius` | 999 | `GlassShape.pill` 胶囊圆角（标题 / 工具栏 / 标签 / 按钮 / 图标 / dock / 页码） |
| `kGlassIconButtonSize` | 36 | 图标按钮点击区域 |
| `kGlassIconButtonIconSize` | 20 | 图标按钮图标尺寸 |
| `kGlassIconButtonInsetRatio` | 0.11 | 玻璃圆内缩比例（36 → 玻璃圆直径约 28） |
| `kGlassToolbarPadding` | 3 | 工具栏内边距（按钮高 36 → 总高 42） |
| `kGlassPageBarInset` | 8 | 页面顶栏左右安全间距 |
| `kGlassButtonHeight` | 40 | 标准按钮高度 |
| `kGlassButtonCompactHeight` | 34 | 紧凑按钮高度 |
| `kGlassButtonPadding` | 16 | 标准按钮水平内边距 |
| `kGlassButtonCompactPadding` | 10 | 紧凑按钮水平内边距 |
| `kGlassChipHeight` | 32 | 胶囊标签高度 |
| `kGlassChipPadding` | 12 | 胶囊标签 / 设置分组标题水平内边距 |
| `kGlassMediaControlSize` | 44 | 视频快退 / 快进等次要按钮尺寸 |
| `kGlassMediaPrimarySize` | 52 | 视频播放 / 暂停主按钮尺寸 |
| `kGlassSwitchWidth` | 46 | 玻璃开关宽度 |
| `kGlassSwitchHeight` | 26 | 玻璃开关高度（滑块 18） |
| `kGlassPreviewThumbSize` | 46 | 预览条正方形缩略图边长 |
| `kGlassDockHeight` | 58 | 底部 dock 高度（胶囊圆角 29） |
| `kGlassDisabledStrength` | 0.45 | 禁用态强度 |
| `kGlassPressScale` | 1.10 | 按钮 / 图标 / 可点击项按压放大倍数 |
| `kGlassPressInDuration` | 110ms | 按下动画时长 |
| `kGlassPressOutDuration` | 230ms | 松手回弹动画时长 |
| `kGlassPressInCurve` | `easeOutCubic` | 按下曲线 |
| `kGlassPressOutCurve` | `easeOutBack` | 松手回弹曲线 |

通用圆角 / 交互令牌：

| 令牌 | 值 | 用途 |
|---|---|---|
| `kRadiusButton` | 12 | 输入框 / 非玻璃小控件 |
| `kRadiusCard` | 14 | 非玻璃卡片 / 文件条目 / 弹层面板内容框 |
| `kRadiusMedia` | 8 | 封面 / 缩略图 / 视频框圆角 |
| `kRadiusBadge` | 6 | 状态徽标 / 错误详情框 |
| `kTapAlpha` | 0.15 | 选中 / 按压态的 primary 不透明度 |

语义色令牌（`lib/ui/theme.dart` 的 `AppColors`，跨页面统一配色）：

| 令牌 | 值 | 用途 |
|---|---|---|
| `AppColors.favorite` | `0xFFE2A04A` | 收藏星标 / 收藏反馈 |
| `AppColors.copy` | `0xFF4A8FE7` | 复制操作（功能菜单） |
| `AppColors.move` | `0xFFE0A458` | 移动操作 |
| `AppColors.success` | `0xFF3A9E74` | 成功状态 / 跳转操作 |
| `AppColors.folder` | `0xFFE5A24B` | 文件夹主色（双色图标前片） |
| `AppColors.badge` | `0xFFE0475B` | 数量角标 |
| `AppColors.matchCurrent` / `matchOther` | `0xFFFFB74D` / `0xFFFFF176` | 查找替换当前 / 其余匹配高亮 |

## 4. 公共组件

### 4.1 GlassSurface（玻璃底层）
- 结构：`Material(transparency)` → `ClipRRect(shape.borderRadius)` → 可选 `BackdropFilter`
  （`blur: true` 且 `blurSigma > 0.01`）→ `Container`（`tintColor` alpha `fillAlpha` 纯色填充，
  `foregroundDecoration` 绘制 1px `borderColor` 描边，描边不占布局尺寸）。不使用任何渐变或高光线。
- 参数：`shape`（默认 `GlassShape.panel`）、`tintColor`（默认深色背景黑 / 浅色背景白）、
  `enabled`（默认 true；false 时按 0.45 降低）、`padding`、`border`（默认 true）、`blur`（默认 true）、
  `width` / `height`。
- 约束：禁止外层叠加 `BoxShadow`；禁止手写玻璃 alpha / 模糊值；禁止添加渐变 / 高光装饰。

### 4.2 GlassTap（按压交互）
- 不使用 Material 水波纹与点击底色；`MouseRegion` + `GestureDetector` + `AnimatedScale`。
- 按下：`kGlassPressInDuration = 110ms` `easeOutCubic` 放大到 `kGlassPressScale = 1.10`；
  松手：单段 `kGlassPressOutDuration = 230ms` `easeOutBack` 回到 1.0。
- `onTap` 与 `onLongPress` 均为空时不响应、不缩放；桌面悬停显示点击光标；
  `scale: false` 用于列表项 / 弹层选项等不希望整体缩放的场景。

### 4.3 CompactIconButton（图标按钮）
- 点击区固定 36×36；`glass: true`（默认在工具栏外）时内部 `GlassSurface(shape: pill)` 圆形，
  直径 `36 × (1 - 2 × 0.11) ≈ 28`；图标默认 20。
- 外层 `Align(widthFactor: 1, heightFactor: 1)` + `Tooltip`，可直接放入 `AppBar.leading` 等紧约束槽位。
- 禁用态：不缩放，图标 alpha 0.38，玻璃 `enabled: false`。
- 位于 `GlassToolbar` 内时自动不重复画玻璃底（`GlassToolbarScope`）；`overlay: false` 显式关闭玻璃圆。

### 4.4 GlassButton（图文按钮）
- 标准高 40、水平内边距 16、`GlassShape.panel`（圆角 20）、字号 14 w600；内容为可选图标（18）+
  6px 间距 + 文字。
- 紧凑用法：`compact: true`（高 34、内边距 10、字号 12）；`expand: true` 占满父级宽度（弹窗按钮）。
- `accent` 同时作为 `tintColor` 与前景色；`foregroundColor` 可单独指定前景色；
  `framed: false` 用于工具栏 / 卡片内部（不重复画玻璃底）。
- 禁用态：文字 / 图标 alpha 0.38，玻璃 `enabled: false`。

### 4.5 GlassChip（胶囊标签）
- 高 32、`GlassShape.pill`、水平内边距 12、字号 13；`Center(widthFactor: 1)` 按内容自适应宽度。
- 选中：`tintColor: primary`，文字 primary w600；未选中：默认白 / 黑玻璃，文字 `onSurfaceVariant` w400。
- 使用：设置页视图 / 排序选择、搜索类型筛选。

### 4.6 GlassToolbar（顶部 / 统一操作胶囊）
- 单个 `GlassSurface(shape: pill)`：内边距 3，内部按钮高 36，按钮间 1px 间距。
- 内部按钮使用 `CompactIconButton`（自动 `glass: false`）或 `GlassButton(framed: false)`。

### 4.7 GlassTitle（状态标题胶囊）
- `GlassSurface(shape: pill)`，内边距 12/5，标题字号 16 w600，单行省略（默认最大宽 260）。
- 仅用于多选计数等临时状态（如「已选 N 项」）；页面进入时左上角不显示页面名称。
- 深色背景 / `GlassDarkScope` 下 tint 黑、文字白。

### 4.8 GlassBackButton / GlassNavLeading / GlassAppBar
- `GlassBackButton`：`Align(widthFactor: 1, heightFactor: 1)` → `GlassToolbar` 单按钮，
  整体 42×42；默认 `Icons.arrow_back`、tooltip「返回」。用于覆盖在媒体画面上的悬浮返回。
- `GlassNavLeading`：页面顶栏左侧统一容器，距屏幕左缘 8px，`widthFor(count)` 计算宽度，
  内部为单个 `GlassToolbar`。
- `GlassAppBar`：页面 / 查看器统一顶栏：
  - `automaticallyImplyLeading: false`、`centerTitle: false`；
  - 左侧 `leading` 只放导航类按钮（返回 / 前进 / 关闭 / 退出多选），无 leading 时 `titleSpacing = 8`；
  - `title` 默认为空：进入页面不显示页面名称，仅多选计数等临时状态传入 `GlassTitle`；
  - 右侧 `actions` 永远收进单个 `GlassToolbar`，外层左右各 8px 内边距；
  - 操作区只保留高频必要按钮（排序、视图切换、查找、保存等），其余功能收进「更多」
    `Icons.more_vert` 锚定菜单（见 §4.19、§5.3）。

### 4.9 GlassSwitch（玻璃开关）
- `GlassTap` → `GlassSurface(shape: pill, 46×26, padding 3, tintColor: 开启 primary / 关闭 onSurfaceVariant)`
  → 18×18 白色圆形滑块（开启 alpha 0.95 / 关闭 0.55）。
- 滑块切换动画 180ms `easeOutCubic`；禁用态 `enabled: false` 且不响应。

### 4.10 CardBox（内容卡片）
- `GlassSurface(shape: panel)` + 内层 `Container`：`padding` 默认 16；可指定 `height` / `minHeight`
  （设置时内容垂直居中偏左）。
- 使用：设置分组卡、工具页卡片、错误 / 提示卡片等。

### 4.11 SettingTile / SettingRow（设置项轻玻璃）
- `SettingTile`：外层上下 4px 间距；内部 `GlassSurface(shape: inner, padding: 10/8, blur: false)`
  （保留 1px 描边与纯色底）。
- `SettingRow`：`SettingTile` + Row（标题 14、可选副标题 `bodySmall`、12px 间距、trailing）。
- 设置页内所有内容（含自定义内容块）都使用 `SettingTile` / `SettingRow`。

### 4.12 showGlassDialog / GlassDialogFrame / 提示弹窗
- `showGlassDialog`：统一弹窗路由 `showGeneralDialog`（`barrierColor: Colors.transparent`、
  `barrierDismissible: true`、120ms 淡入）；底层全屏透明点击层（点击面板外空白关闭），
  上层 `SafeArea → Center → Padding(水平 32 / 垂直 24)`；面板外层 `HitTestBehavior.opaque`
  吸收点击，防止点面板空白处穿透关闭。
- `GlassDialogFrame`：`Material(transparency)` → `ConstrainedBox(maxWidth: 360)` →
  `GlassSurface(shape: panel, padding: 20/20/20/16)` → 标题 16 w600 + 12px + 内容
  （默认 13/1.45，`Flexible(loose)` 包裹，可滚动内容在超长时自动收缩滚动，不溢出屏幕）
  + 16px + 按钮行（`Expanded` 等分，间距 10）。
- `showConfirmDialog`：`showGlassDialog` + `GlassDialogFrame`；按钮 `GlassButton(fontSize: 14)`，
  确认按钮 `accent` 为主色（危险操作 `error`）；点击面板外空白关闭。
- `showInfoDialog`：先收起键盘；`showGlassDialog(dismissOnTapInside: true)` →
  `GlassSurface(shape: panel, padding: 20/18)` → 居中文字 14/1.45；点击任意位置关闭。
- `showInputDialog`：`GlassDialogFrame` + `TextField` + 取消 / 确认按钮，返回输入文本。
- 约束：遮罩必须透明（禁止整页变暗），禁止全屏 `BackdropFilter` 普通模糊；模糊由面板自身
  `GlassSurface` 提供；面板外层必须吸收点击。

### 4.13 GlassMenuPanel / GlassMenuItem（弹层菜单）
- `GlassMenuPanel`：`Material(transparency)` + `GlassSurface(shape: panel, padding: 6)`，
  宽度由调用方指定。
- `GlassMenuItem`：图标 17 + 8px + 文字 14，内边距 10/9；`GlassTap` 缩放；禁用 alpha 0.38；
  选中项使用 `GlassSurface(shape: inner, tintColor: primary, blur: false)`。
- 使用：顶栏更多菜单（查看器 / 回收站多选）、条目拓展功能菜单、新建菜单、最近位置（首页）、
  导入选择、PDF 列数选择；菜单按功能分组，用小标题分隔（如「文件」「操作」「其他」）。

### 4.14 showToast / showCenteredPopup（轻提示）
- `showToast`：根 Overlay `Positioned.fill` + `IgnorePointer` + 底部对齐；
  `GlassSurface(shape: panel, padding: 16/10)` + `maxWidth: 560` + 文字 13；
  距底部 `96 + safeBottom`，2400ms 后移除。
- `showCenteredPopup`：居中 `GlassSurface(shape: panel, padding: 22/14, blur: false)`，
  可选图标 20 + 文字 14，1300ms 后移除；用于收藏等即时反馈。

### 4.15 CenteredLoadingBox / OperationProgressOverlay
- `runWithProgress` 驱动：居中 `GlassSurface(shape: panel, width: 260, padding: 18/16/18/14,
  blur: false)`；标题 14 + 进度条（高 6，圆角）/ busy 26px 旋转；外层 `AbsorbPointer`，
  不使用黑色遮罩。
- `runWithBusy`：延迟 120ms 后出现，短暂操作不闪烁。

### 4.16 VideoSeekControls（视频控制条）
- `GlassSurface(shape: panel, tintColor: black, padding: 14/8/14/8)`，内部 Column：
  上方时间 + 进度条，下方按钮行。
- 进度条：`SliderTheme`（轨道高 3、滑块半径 7、overlay 14、active `foreground`、
  inactive alpha 0.22、overlay alpha 0.14）；拖动中显示本地值，松手提交 `seek`。
- 按钮行：上一个 / 快退（44，图标 26）/ 倍速 / 播放暂停（52，图标 34）/ 快进（44）/ 循环 /
  字幕 / 下一个，均使用 `GlassTap`；播放按钮为前景色圆形底。
- 默认常显、无自动隐藏；点击画面切换显隐（`AnimatedOpacity` + `IgnorePointer`）。
- 使用：媒体查看器与全屏媒体流。

### 4.17 全屏媒体底部预览条（media_feed_page.dart）
- 入口：全屏媒体查看；设置项 `showMediaStrip`（默认开启），仅条目数 > 1 时显示。
- 位置：`Positioned` 水平居中悬于底部（`Align(bottomCenter)`），**不靠左**；媒体画面通过
  `Positioned.fill(PageView)` 铺满整屏居中显示，不受预览条与上下控件排布影响。
- 外观：`GlassSurface(shape: pill, tintColor: black, padding: 5)`，横向 `ListView`。
- 缩略图固定 46×46、`BoxFit.cover`、`ClipRRect(radius 8)`；当前项外层
  `GlassSurface(shape: thumb, tintColor: white, padding: 2, blur: false)` 形成玻璃边，
  非当前项 `Padding(2)`，显示区域一致；每项 `GlassTap` 点击跳转。
- **沉浸模式**：单击画面不退出全屏，而是切换 `_chromeVisible`——隐藏时左上返回按钮、
  底部预览条、视频控制条一并 `AnimatedOpacity` 淡出并 `IgnorePointer`；左右滑动翻页保持隐藏；
  再次单击恢复全部控件。退出仍走返回按钮。

### 4.18 NoGlass（非玻璃语义接口）

实现：`lib/ui/no_glass.dart`。用于不应模糊的语义元素：

- `NoGlass.decoration`：无模糊纯色 / 描边容器装饰（状态徽标、错误块等）。
- `NoGlass.surface`：网格单元格等实底卡片装饰（列表行已改用 `GlassSurface` 轻玻璃，
  见 §5.1）：浅色背景白 `0.78` + 细描边，深色背景黑 `0.34` + 白色 0.12 描边；
  `selected` 叠加 primary `kTapAlpha` 底与 1.4px 描边；`pressed` 叠加 primary alpha 0.10。
- `NoGlass.tint`：类型色调色（浅色背景保持原色，深色背景向白色提亮 35%）。
- `NoGlass.circle`：圆形非玻璃底色（勾选角标底、头像底等）。
使用规则：文字状态、数量角标、平台品牌色、背景色预设、图片 / 视频画面、封面与头像占位、媒体瓦片、
网格单元格卡片、状态徽标等不使用 `GlassSurface`，统一走 `NoGlass`；文件列表行 /
玻璃横幅 / 选中项 / 输入框 / 工具栏 / 弹窗 / 菜单统一走 `GlassSurface`。

### 4.19 弹层定位算法（AnchoredPopup）

实现：`lib/ui/popups/anchored_popup.dart`（`AnchoredPopup` / `clampPanelPosition`）。

- 统一通过 `OverlayEntry` 插入根 Overlay，底部为全屏透明点击关闭层；面板由 `GlassMenuPanel` /
  `GlassMenu` 等内容自行决定尺寸，实测尺寸后定位，不依赖固定估算值。
- **触发控件锚定（`anchorContext`）**：读取触发按钮的 `RenderBox` 实际屏幕矩形
  `(left, top, width, height)`，通过 `CustomSingleChildLayout` 按面板实际尺寸计算位置，
  不再需要 `CompositedTransformTarget` / `LayerLink` 绑定。
  设安全边距 `m = 8`，屏幕尺寸 `W × H`，面板尺寸 `pw × ph`：
  1. 水平：默认放在按钮右侧 `x = left + width + m`；若按钮中心在屏幕右半区
     （`left + width / 2 > W / 2`）则翻到左侧 `x = left - m - pw`；
     再夹紧 `x = clamp(x, m, W - m - pw)`。
  2. 垂直：默认放在按钮下方 `y = top + height + m`；若按钮中心在屏幕下半区
     （`top + height / 2 > H / 2`）则翻到上方 `y = top - m - ph`；
     再夹紧 `y = clamp(y, m, H - m - ph)`。
- **指针锚定（`position`）**：先以指针坐标为面板左上角，右侧 / 下方放不下时分别向左 / 向上
  翻转 `point - panelSize`，最后按 `m = 8` 夹紧屏幕四边。
- **居中模式（`centered`）**：`Center` 居中显示，仅用于没有触发按钮的临时菜单；所有顶栏 /
  条目更多按钮、排序与列数菜单必须传 `anchorContext`，确保弹层在按钮位置展开。
- 触发控件不可用 / 已卸载时回退居中；点击面板外区域、选择菜单项或系统返回优先关闭弹层。
- 适用范围：条目拓展功能菜单、顶栏排序 / 更多 / 新建 / 导入 / 最近位置、PDF 列数选择等。

## 5. 文件条目展示规范（重点）

文件列表与网格统一由 `lib/ui/file_tiles.dart` 的 `FileEntriesView` 渲染，最近文件 / 浏览 / 收藏 /
回收站共用。视觉规则如下：

### 5.1 列表行

- 容器：`GlassSurface(shape: panel, blur: false)` 轻玻璃圆角卡片（圆角 `kRadiusCard = 14`）：
  使用全局 `GlassSpec` 填充 + 描边但禁用高斯模糊，保证长列表滚动流畅；无边框模式
  （设置项 `borderless`）圆角为 0、不画描边，保留同款轻玻璃填充，行间使用 1px 分隔线
  （深色背景 alpha 0.12）；不叠加 `BackdropFilter`。
- 内边距：左右 10、上下 8；行间间距 8。
- 左侧类型徽标 `FileTypeBadge`：44×44，圆角 12，低透明度类型色底（浅色 13% / 深色 22%）+
  类型色 0.8px 描边；图标 22，颜色取 `visualFor` 类型色（深色背景自动提亮）。
  - **文件夹**：不再使用单色黄色大图标，改为品牌玫粉双色自绘文件夹（`_FolderGlyph` / `_FolderPainter`）：
    前片主色 `#D27CA3`，后片 / 标签片压暗 16%，前片带 20% 白色细描边高光，在浅色圆角徽标底上呈现柔和层次。
  - 其他类型：保持类型图标（图片 / 视频 / 音频 / PDF / 文档 / 表格 / 演示 / 电子书 / 压缩包 /
    代码 / 二进制 / 文本 / 文件）与统一徽标容器，颜色低饱和协调。
- 媒体条目（图片 / 视频）：左侧显示 44×44 圆角 12 缩略图（`_EntryThumb`：`BoxFit.cover` +
  细描边 + 裁切），加载 / 失败占位使用类型色浅底 + 类型图标。
- 文本：文件名 14 w500 单行省略，副标题 12（文件夹 / 大小 + 修改时间），深色背景自动切换白色 / 白色 62%。
- 右侧：多选模式显示勾选图标（`check_circle` / `radio_button_unchecked`），否则在传入 `onMore` 时
  显示拓展功能按钮（`_MoreButton`，36×36 普通图标点击区，不画玻璃圆），点击弹出该条目的功能菜单。
- 选中态：容器叠加 primary `kTapAlpha` 底与 primary 1.4px 描边（由 `GlassSurface` 的
  `tintColor` / `border` 处理）；按压态：primary alpha 0.10 底色，160ms 过渡；**不使用 Material 水波纹**，
  由 `_FileTile` 统一处理点击 / 长按与按压态。

### 5.2 网格单元格

- 1:1 正方形，列数 `gridColumns`（2~5），间距 6（无边框模式 1），圆角 `kRadiusCard = 14`。
- 媒体单元格：缩略图 `BoxFit.cover` 铺满（`EntryThumbnail(cover: true)`），保持纯封面；
  选中时由外层 `foregroundDecoration` 绘制 primary 1.4px 边框。
- 非媒体单元格：实底卡片内居中 `FileTypeBadge`（46×46，图标 24）+ 下方名称 11 单行省略；
  深色背景使用白字。不再使用灰色大色块 + 底部黑色名称条。
- 多选角标：选中为 primary `check_circle`；未选中为半透明黑圆底 + 白色空心圈，保证浅色封面上可见。

### 5.3 拓展功能按钮

- 所有文件条目统一提供右侧拓展功能按钮，手机端与桌面端行为一致；不再支持左滑露出操作按钮与
  桌面端右键弹窗。
- 列表行：条目标题右侧、行内尾部放置 36×36 图标按钮（`Icons.more_horiz`，`overlay: false`，
  不单独画玻璃圆），点击后以按钮为锚点弹出 `GlassMenuPanel` + `GlassMenuItem` 功能菜单
  （通过 `onMore(entry, anchorContext)` 回调，`AnchoredPopup` 按按钮实际矩形定位并夹紧屏幕，
  算法见 §4.19）。
- 网格单元格：右上角显示 22×22 半透明深色圆底 + 白色更多图标（`NoGlass.circle`），
  点击打开同一功能菜单；多选模式下该位置改为勾选角标。
- 各页面功能菜单：
  - 浏览页：分组排列 —— 文件（属性 / 重命名 / 收藏）、操作（复制 / 移动 / 删除）、
    其他（解压到此处 / 格式转换 / 用系统程序打开 / 在文件夹中显示）；复制 / 移动 / 删除固定相邻；
  - 浏览页多选（顶栏更多）：文件操作（复制 / 移动 / 收藏 / 删除）、批量处理（批量重命名 /
    批量转换 / 批量解压 / 创建压缩包）；
  - 最近文件：收藏 / 跳转到所在目录；
  - 收藏页：取消收藏；
  - 回收站：恢复 / 彻底删除（多选顶栏为全选 + 更多：批量恢复 / 批量彻底删除）。
- 长按进入多选（收藏页长按确认移除）保持不变；功能按钮与条目点击互不干扰。

## 6. 页面应用清单

**顶部不遮挡总则**：除全屏媒体查看器（图片 / 音视频流）外，所有页面 `Scaffold.extendBodyBehindAppBar`
固定为 `false`，列表 / 内容区顶部内边距为 8（查看器内容框 12）；内容从 AppBar 下沿开始排布，
上下滚动时不会出现内容被透明 AppBar 区域裁切或穿过的现象。全屏媒体页作为唯一例外保持
overlay 布局，控件悬浮于媒体之上。

### 6.1 主页面（pages/main_page.dart）
- `AppBackground` 提供背景色预设 / 背景图；`SafeArea` + `IndexedStack` 四页 + 底部悬浮 dock；
  页面切换使用 `_AnimatedPage`（淡入 180ms + 轻位移 220ms），内容区通过 `DockSpace` 避让 dock。
- 底部 dock：`GlassSurface(shape: pill, tintColor: 深色背景黑 / 浅色背景白, height: 58, padding: 5)`，
  不画外阴影；描边通过 `foregroundDecoration` 绘制，不占用布局尺寸。
  - 四个入口：首页 / 浏览 / 收藏 / 回收站；图标 20 + 文字 11；选中或指示框经过时使用主色 w600，
    未选中 `onSurfaceVariant`（深色背景白色 78%）。
  - 选中 / 按压指示框（唯一允许外阴影的位置）：与 dock 外框同心 —— 常态宽 = 单个槽位宽、高 = 内框高 48、
    圆角 24（外圆角 29 - 内边距 5），圆角胶囊纯色（浅色白 `0.16 + op × 0.30`，深色白
    `0.10 + op × 0.16`）+ 白色描边（0.72 / 0.28）+ 黑色外阴影（按压 0.16 / 常态 0.10 / 深色 0.26）；
    按下后 90ms `easeOutCubic` 跟随指针宽 ×1.12 高 ×1.12（允许超出内框 `overflow` 保持同心），
    松手 320ms `easeOutBack` 回到选中项；指示框经过的按钮图标与文字放大到 1.10（`kGlassPress*` 令牌）。
  - 再次点击当前页回顶部；`PopScope` 优先关闭打开的 `AnchoredPopup` / 返回上一级目录。

### 6.2 首页 / 收藏 / 回收站（home_page / favorites_page / recycle_page）
- `GlassAppBar` 不显示页面名称，仅保留返回 / 刷新等必要按钮（右侧收进 `GlassToolbar`）。
- **首页**（`pages/home_page.dart`，由原「最近文件」页升级）：外层 `RefreshIndicator + ListView`
  整页滚动，右上角为工具组（显示隐藏文件开关、最近位置、任务中心、操作记录、清理工具）+ 设置按钮，
  点击直接进入对应页面，不在首页正文直接铺设置项。正文从上到下依次为：
  1. 「常用位置」区块：按平台生成可访问目录快捷跳转（Android / iOS 为应用文件与其中的
     文档 / 下载 / 图片 / 音乐目录；桌面端为主目录 / 桌面 / 文档 / 下载 / 图片 / 音乐 / 视频，
     另含应用数据目录），每个入口为 `GlassTap` + `GlassSurface(shape: inner, blur: false)`
     轻玻璃卡片（图标圆形底走 `NoGlass.circle` + 名称 + 路径），点击直接进入浏览页对应目录，
     卡片按屏宽 2 / 3 / 4 列自适应排列；
  2. 「最近图片」区块：`FileEntriesView(viewMode: grid, shrinkWrap: true)` 多列封面展示，
     按设置页默认排序展示；
  3. 「最近文件」区块：按修改日期分组（今天 / 昨天 / M月d日 / yyyy年M月d日），
     组头为日期小标题，组内 `FileEntriesView(viewMode: list, shrinkWrap: true)` 单行列表、时间倒序。
  区块标题行右侧提供折叠 / 展开按钮（`expand_less` / `expand_more`），折叠后仅保留标题行；
  区块内列表 `NeverScrollable`，滚动统一交给外层，无嵌套滚动条。最近条目扫描在 isolate 中执行，
  扫描期间最近区块显示 `CenteredLoadingBox`，常用位置区块保持可用，不阻塞 UI。
- 收藏页顶栏提供「清理失效」按钮（存在失效条目时显示）：一键移除已不存在的收藏文件。
- 回收站点击条目直接查看：目录弹出文件属性，文件走 `FileOpenService.open` 正常打开；
  恢复 / 彻底删除等操作仅保留在条目右侧功能菜单中，点击不再弹出操作菜单。
- 列表统一使用 `FileEntriesView`（见 §5）；条目右侧功能菜单提供收藏 / 跳转到所在目录（首页）、
  取消收藏（收藏页）、恢复 / 彻底删除（回收站）；回收站多选顶栏为全选 + 更多菜单
  （批量恢复 / 批量彻底删除）；回收站清空按钮保留在顶栏右侧；空态使用 `EmptyPlaceholder`。
- 功能菜单使用 `GlassMenuPanel` + `GlassMenuItem`；确认操作走 `showConfirmDialog`；
  收藏 / 取消收藏反馈走 `showCenteredPopup`。

### 6.3 浏览页（pages/browse_page.dart）
- `GlassAppBar`：leading 为返回 / 前进 / 关闭 `CompactIconButton`（多选时为退出多选）；
  进入页面不显示页面名称，仅多选时用 `GlassTitle` 显示「已选 N 项」。
  右侧 actions 只保留一级按钮（单击直接生效，不弹出二级菜单），单行 `GlassToolbar` 依次为：
  排序（名称 / 时间 / 大小循环切换，tooltip 显示当前排序）、列表 / 网格切换、瀑布流、搜索、刷新；
  多选时为全选 + 更多（批量操作菜单）。工具类入口（最近位置 / 任务中心 / 操作记录 / 清理工具 / 设置）
  与显示隐藏文件开关统一收敛到首页右上角。
- 面包屑（设置开启后显示）：`GlassSurface(shape: pill)` 包裹横向路径片段，`GlassTap` 点击跳转；
  路径以「可访问根目录」为边界（`FileService.crumbs(path, locations: AppState.locations)`）：
  Android / iOS 只显示应用可访问位置（应用文件 / 我的文档 / 应用数据等）以内的路径，
  根节点显示位置名称，不展示沙盒外不可访问的上级目录，导航栈同样以该根为起点；
  Linux 等桌面端以文件系统根为根节点，展示完整可访问路径。
- 右下角悬浮按钮：`GlassSurface(shape: pill)` 52×52 + 加号，点击展开新建文件夹 / 新建文件 /
  导入文件与文件夹菜单（`GlassMenuPanel` + `GlassMenuItem`）。
- 文件列表 / 网格：`FileEntriesView`（§5），条目右侧拓展功能按钮打开统一功能菜单（按文件 / 操作 /
  其他分组，复制 / 移动 / 删除相邻）；批量菜单、导入选择均为玻璃面板；目录读取时显示居中加载圈，
  失败显示原因 + 重试按钮，空目录显示 `EmptyPlaceholder`。
- 快捷键：Ctrl+C/X/V/A、F2、Delete、Enter、Backspace、Alt+←/→。

### 6.4 搜索页（pages/search_page.dart）
- `GlassAppBar` 左侧仅返回按钮，不显示页面名称。
- 搜索输入框：`GlassSurface(shape: pill, padding: 水平 6)` 内无边框 `TextField` + 清除 / 提交
  `CompactIconButton(overlay: false)`；输入 280ms 防抖。
- 筛选行：单行横向滚动的 `GlassChip`，依次为类型筛选（全部 / 图片 / 视频 / 音频 / 文档 / 文本 /
  压缩包 / 其他）、分隔线、`含子目录` 与 `正则匹配` 两个开关胶囊；移动端不换行、不重叠，
  不再使用双开关卡片布局。
- 范围行：文件夹图标 + 可访问根目录边界内的路径（`FileService.displayPath(rootPath, locations)`），
  右侧显示结果数量；非法正则即时显示错误提示。
- 结果区沿用 `FileEntriesView`（`topPadding: 8`）；搜索中显示 2px 进度条，结果上限 500 条；
  页面底部套 `SafeArea(top: false)` 避让移动端手势区。

### 6.5 设置页（pages/settings_page.dart）
- `AppBackground` + `GlassAppBar`（仅返回 `CompactIconButton`，不显示页面名称）。
- 分组 `_section`：`GlassSurface(shape: pill, padding: 12/6)` 胶囊标题（图标 16 primary +
  标题 14 w700）+ `CardBox(padding: 12/10)`，分组间距 14。
- 外观：背景色预设色块（`GlassTap` + 圆角色块，选中 primary 2px 边框）、背景图片
  `GlassButton(compact: true)`；文件列表：`SettingRow` + `GlassChip` / `NumberStepper` /
  `GlassSwitch`；媒体查看：`GlassSwitch`；存储 / 关于：只读 `SettingTile`。
- 无透明度设置项（透明度固定 72）。

### 6.6 查看器（viewers/）
- 文本 / Markdown / 文档 / 十六进制 / PDF：`GlassAppBar` 左侧返回、不显示页面名称，
  右侧 `GlassToolbar` 只放必要按钮，其余收进「更多」锚定菜单：
  - 文本查看器：查找、保存（保存中显示转圈）、更多（编码与换行符 / 十六进制查看）；
  - Markdown 查看器：查找、源码、更多（源码与预览同时显示 / 保存 / 复制全部文本）；
    打开前在后台 isolate 完成读取与 AST 解析分块，未就绪时由 `runWithBusy` 居中显示加载弹窗；
    超长列表 / 表格 / 代码块 / 段落拆分后分块渲染，分栏编辑异步重解析；
  - 文档预览：更多（十六进制查看 / 复制全部文本）；
  - 十六进制：ASCII 字符切换 + 文件大小；表头与每行按实测等宽字符宽度绘制行 / 列分割线
    （偏移列后竖线、字节列之间细竖线、字节区与 ASCII 区之间加强竖线、行间横线），
    懒加载占位行同样保留网格；
  - PDF：页数文本 + 列数菜单（锚定在列数按钮）。
  内容区使用 `FramedScrollArea`（白色实底内容框 + 右侧 `VerticalScrollProgress`），
  正文保持不透明，不套玻璃模糊；弹窗统一 `showGlassDialog` + `GlassDialogFrame`。
- 图片查看器：`GlassDarkScope(dark: true)` + 黑色背景 + `AppImage` + `InteractiveViewer`；
  AppBar 仅返回按钮。
- 媒体查看器 / 全屏媒体流：`GlassDarkScope(dark: true)`；背景使用 `MediaBackdropWidget`
  预渲染模糊图；视频使用 `VideoSeekControls`；顶部 `GlassBackButton` / `GlassToolbar`；
  底部预览条见 §4.17；点击画面切换控制条显隐。音频播放页显示格式信息（如 16 声道），
  声道切换为横向滚动 `GlassChip`（全部 / 各声道）；原始 `.pcm` 打开前使用「PCM 格式设置」弹窗
  （采样率 / 位深 / 声道数，实时显示预计时长，记住上次选择）；WAV 缓存准备与切换声道期间
  内容区居中显示加载圈与格式信息；多声道音频显示横向波形，
  点击波形切换声道，每个声道可设置增益（-24 ~ +24 dB）。
- 瀑布流：`GlassAppBar` + 拼图布局，媒体不透明，点击进入全屏查看。
- 压缩包查看器：`GlassAppBar` 仅返回按钮 + 右上角更多菜单（解压到当前目录 / 解压到指定目录），
  解压走 `runWithProgress` 与确认弹窗。

### 6.7 粘贴目标页 / 工具页（paste_target_page / tools_pages）
- `GlassAppBar` 仅返回按钮，右侧 `GlassToolbar` 为返回上一级（有上级时）与粘贴按钮
  （紧凑 `GlassButton(framed: false)`），不显示页面名称；
  目录列表实底；粘贴结果使用 `showToast`；关闭粘贴目标页即清空剪贴板并结束本次复制 / 移动，
  不保留顶部粘贴提示或按钮。
- 任务中心 / 操作记录 / 清理工具：`GlassAppBar` + 列表卡片 `CardBox` + 条目内
  `CompactIconButton`；清除 / 批量操作使用 `GlassButton` 与 `showConfirmDialog`。

## 7. 深色背景与背景图适配

- 背景预设「深色」（`BackgroundPreset.colors[8] = 0xFF1E1E24`）或 `GlassDarkScope(dark: true)` 判定为深色：
  `glassIsDark(context) = GlassDarkScope.maybeOf(context) ?? (settings.background == 8)`。
- 浅色背景：玻璃 tint 白，文字 `onSurface` / `primary`，文件条目白底；
- 深色背景：玻璃 tint 黑，文字 / 图标白色，文件条目使用半透明黑底 + 白色 0.12 描边，
  类型徽标底色提亮，`FileTypeBadge` 图标向白色提亮 35%。
- 媒体查看器使用 `MediaBackdropWidget` 预渲染模糊背景（全局缓存），不在每帧对原图重新模糊；
  无背景图时回退背景色。

## 8. 交互与动效

| 交互 | 规则 |
|---|---|
| 按钮 / 图标 / 选项点击 | 无 Material 水波纹与按压底色；按下 110ms `easeOutCubic` 放大到 1.10 |
| 松手回弹 | 单段 230ms `easeOutBack` 回到 1.0 |
| 文件条目 | 无波纹；按压显示 primary alpha 0.10 浅底（160ms 过渡），选中 primary `kTapAlpha` 底 + 描边 |
| 底部 dock | 按住指示框放大并跟随指针（1.15×1.12，90ms）；松手 320ms `easeOutBack` 归位；经过项放大 1.10 |
| 弹窗 | 统一 `showGlassDialog` 120ms 淡入，透明遮罩无整页变暗，面板自身模糊 |
| 页面路由 | `glassPageRoute` 纯水平滑动：进入 240ms、退出 200ms `easeOutCubic` |
| 主页面切页 | 淡入 180ms + 轻位移 220ms，使用 `IndexedStack` 保持页面状态 |
| 视频控制条 | 默认常显，点击画面切换显隐（`AnimatedOpacity` + `IgnorePointer`） |
| 禁用态 | 不缩放、无点击响应；图标 alpha 0.38，玻璃强度 0.45 |
| 提示 | 图标按钮保留 `Tooltip` |

## 9. 加载与异步界面规则

对应 `DESIGN.md` 的异步解耦规范，UI 层需保证：

- 先进入页面，再加载数据；页面切换不等待目录扫描 / 文件读取，新页面立即渲染顶栏与返回入口，
  内容区显示居中加载圈或逐项占位。
- 耗时操作（导入 / 复制 / 移动 / 删除 / 解压 / 转换 / 批量重命名）走 `runWithProgress`，
  由 `OperationProgressOverlay` 展示标签与进度并写入任务中心。
- 无法避免的前置准备使用 `runWithBusy`（延迟 120ms 出现，避免闪烁）。
- 明确区分加载态 / 空态 / 错误态；错误态显示原因与重试按钮（只显示首行简短原因，不显示堆栈），
  任何状态都保留返回入口，不允许整页白屏。
- 页面与查看器等待数据时统一在内容区居中显示 `CenteredLoadingBox`（玻璃面板 + 转圈 + 文案，
  如「正在读取目录…」「正在加载 Markdown…」「正在准备音频…」）；不可恢复的等待通过
  `runWithBusy` 显示全局居中玻璃转圈框，长任务使用 `runWithProgress` 进度框。
- 文件查看器加载期间必须在内容区居中显示 `CenteredLoadingBox`：文本 / Markdown 读取与
  编解码在 `TextFileService` isolate 中完成，Markdown 读取、AST 解析与分块由 `MarkdownService`
  在单个 isolate 中完成（打开前经 `runWithBusy` 居中弹窗显示加载；源码修改防抖后在 isolate 重解析），
  超长列表 / 表格 / 代码块 / 段落拆分后按可见块懒渲染，
  解析期间预览区居中显示加载指示；预览按 12 个顶层节点分块用 `ListView.builder` 懒构建，
  文本块使用轻量 `Text.rich`（不逐块创建 `SelectableText`），复制全文由顶部按钮提供，保证
  长文档打开与拖动不卡顿；文档预览长文本同样分块懒渲染；Hex 查看按块异步读取并用占位行填充，
  表头与行背景绘制等宽行列网格线；
  收藏页条目解析、回收站扫描、搜索、清理扫描同样在 isolate 中执行并显示居中加载指示。
- 大量文本查找匹配（文本 / Markdown 查找替换）通过 `TextSearchService` 在 isolate 中计算，
  输入 120ms 防抖，旧请求结果按序号丢弃。
- 异步结果更新前检查 `mounted` / 请求序号；列表全部懒加载；长列表条目不做模糊。

## 10. 使用约束

1. **AppBar.leading / 紧约束槽位**：`CompactIconButton` / `GlassBackButton` 保留
   `Align(widthFactor: 1, heightFactor: 1)`，避免被槽位撑大。
2. **TextField 清空按钮**：`InputDecoration.suffixIcon` 直接放固定尺寸 `CompactIconButton`，
   不再包 `Center`。
3. **弹窗**：统一走 `showGlassDialog`；必须保持透明遮罩、面板自身 `GlassSurface(shape: panel)` 模糊、
   外层 `HitTestBehavior.opaque` 吸收点击。
4. **透明度**：统一使用 `GlassSpec` 固定值，不新增透明度设置项，不在页面手写 alpha。
5. **嵌套玻璃**：卡片内可嵌套玻璃按钮 / 图标；低端设备或长列表中优先 `blur: false` / `glass: false`。
6. **无外阴影**：除 dock 选中指示框外，玻璃组件不得叠加 `BoxShadow`。
7. **图片 / 视频 / 文件条目**：媒体内容本身保持不透明 / 纯黑底，文件条目使用 `NoGlass` 实底卡片，
   不套玻璃模糊。
8. **形态统一**：页面只传 `GlassShape`（panel / inner / thumb / pill），不直接传圆角或透明度。

## 11. 验收清单

- `flutter analyze`：0 issue；
- `flutter build linux --release --no-tree-shake-icons`：通过；
- 桌面运行冒烟：无 Flutter 运行时异常；
- 手工检查：
  - 进入任何页面时左上角不显示页面名称；浏览页右侧操作区为单个 `GlassToolbar` 且只含一级按钮
    （排序循环 / 视图切换 / 瀑布流 / 搜索 / 刷新），工具类入口统一在首页右上角；
    条目级功能（复制 / 移动 / 删除分组相邻）仍从条目右侧更多按钮展开锚定菜单；
  - 十六进制查看器表头与行显示清晰的横竖分割网格线；
  - 原始 PCM 打开前弹出格式设置（含 16 声道等预设），播放页显示格式信息与所有声道切换；
    Markdown 打开与拖动时居中显示加载提示且无明显卡顿；
  - 文件列表行左侧为统一类型徽标，文件夹为双色自绘图标，图片 / 视频为圆角缩略图；
  - 列表行 / 网格为实底圆角卡片，无 Material 水波纹，选中态为 primary 浅底 + 描边；
  - 长列表滚动流畅，条目内部没有 `BackdropFilter`；
  - 弹窗居中、透明遮罩、无整页变暗，面板自身为液态玻璃模糊 + 纯色填充 + 描边（panel 圆角 20）；
  - 底部 dock 为单块玻璃胶囊，选中指示框可跟随指针放大，无其他外阴影；
  - 深色背景下 dock / 工具栏 / 文件条目文字与图标清晰可见；
  - 全屏媒体底部预览条水平居中显示，为正方形缩略图，当前项外部玻璃边；视频控制条完整可用；
  - 全屏媒体单击进入沉浸模式：返回按钮 / 预览条 / 控制条全部隐藏且翻页保持隐藏，再次单击恢复；
  - 普通页面滚动时内容不被顶部透明区域遮挡，内容从 AppBar 下沿开始；
  - 首页为常用位置（按系统跳转指定目录）+ 最近图片（多列）+ 最近文件（单行）结构；
    回收站 / 收藏点击条目直接查看；应用启动默认停留在首页，浏览页不自动弹出新建菜单。
