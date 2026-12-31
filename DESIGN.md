# Flutter FileManager 设计文档

基于 MediaDownloader 工程框架设计的文件管理器（Linux / Android / iOS）。
功能清单见 [`README.md`](README.md)；液态玻璃与非玻璃语义 UI 规范见 [`UI_DESIGN.md`](UI_DESIGN.md)。
本文档记录工程结构、业务设计、异步与 UI 解耦规范，以及 iOS 文件管理策略。

## 分层架构

```
UI（lib/ui）        页面 / 弹层 / 查看器：组织状态、渲染与手势，不写算法、不阻塞 IO
core（lib/core）    业务服务：目录枚举、文件操作、解析、转换、持久化、任务队列
平台层              MethodChannel / ffmpeg / pdftoppm / libmpv 等通过异步接口封装
```

- 页面：首页 / 浏览 / 收藏 / 回收站（底部悬浮 dock 四项）+ 设置（浏览页右上角更多菜单进入）。
- 所有页面 `extendBodyBehindAppBar` 为 `false`，内容从 AppBar 下沿开始排布，顶部不被透明区域遮挡；
  全屏媒体页为唯一 overlay 例外。
- 所有页面进入时不显示页面名称：顶栏左侧只放返回 / 关闭 / 退出多选等导航按钮，右侧操作区只保留
  必要按钮，其余功能收进「更多」按钮并在按钮位置弹出锚定菜单（算法见 `UI_DESIGN.md` §4.19）；
  复制 / 移动 / 删除等同类操作在菜单中分组相邻显示。
- 文件展示统一由 `ui/file_tiles.dart` 的 `FileEntriesView` 提供：
  - 列表行：`GlassSurface` 轻玻璃圆角卡片（禁用模糊保证流畅）+ 左侧 44×44 `FileTypeBadge` 类型徽标（文件夹为双色自绘图标，
    图片 / 视频显示 44×44 圆角缩略图）+ 文件名 / 信息 + 右侧拓展功能按钮；无 Material 水波纹。
  - 网格：1:1 单元格，列数 `gridColumns`，媒体单元格纯封面，非媒体单元格居中类型徽标 + 名称。
  - 多选角标、右侧拓展功能按钮及其分组功能弹层（文件：属性 / 重命名 / 收藏；操作：复制 /
    移动 / 删除；其他：解压 / 格式转换 / 系统打开等）、无边框样式与缩略图配置统一复用，
    手机端与桌面端交互一致；首页 / 浏览 / 收藏 / 回收站共用同一套视图与配置。
- 浏览页按目录记忆显示模式（`AppSettings.dirViewModes`），未记忆的目录回退设置页默认视图；
  每个目录使用独立 `ScrollController` 并保存滚动偏移，进入子目录 / 返回上一级 / 面包屑跳转后恢复。
- 目录枚举内存缓存于 `FileService`（最多 64 个目录，写操作后失效，下拉 / 刷新强制重扫），
  避免导航与滑动反复读盘。
- 耗时操作（导入 / 复制 / 移动 / 删除 / 解压 / 转换 / 批量重命名）通过
  `ui/operation_progress.dart` 的全局进度层展示标签与进度并写入 `TaskCenter`，
  由 `MaterialApp.builder` 覆盖所有路由渲染；`runWithBusy` 提供延迟 120ms 的居中加载层。
- 复制 / 移动触发后进入 `PasteTargetPage` 选择目标目录：仅展示文件夹导航，
  右上角「粘贴」执行并返回原页面；关闭粘贴目标页即清空剪贴板并结束本次复制 / 移动，
  不保留顶部粘贴提示或粘贴按钮，粘贴成功后同样清空剪贴板。
- 文件类型统一由 `core/file_types.dart` 维护扩展名归类；类型图标与配色由
  `ui/file_visual.dart` 的 `visualFor` 提供，`FileTypeBadge` 统一列表 / 网格 / 弹层的徽标外观。
- 图片显示走 `ui/app_image.dart`：常规栅格直接渲染、SVG 用 `flutter_svg`、TIFF/ICO/PSD 等
  用 Dart `image` 解码、HEIC/HEIF 等走 Android/iOS 原生 channel（BitmapFactory / UIImage）、
  Linux libheif FFI、桌面 ffmpeg 回退。
- 文本查看器 `TextViewerPage` 支持应用内编辑与保存（1 MB 截断，读取解码与保存编码在
  `TextFileService` isolate 中执行）；保存后失效目录缓存并刷新原列表，
  未保存关闭时二次确认。查找替换为页内面板：全文匹配高亮（当前项橙色、其余黄色），
  结果列表显示行号 / 列号 / 片段摘要，点击结果自动滚动并选中对应文本。
- Markdown 预览 `MarkdownViewerPage` 使用 `flutter_markdown_plus` 渲染；`MarkdownService` 在单个
  后台 isolate 中完成读取、解码、AST 解析与分块，打开耗时文件时通过 `runWithBusy` 居中显示加载弹窗，
  数据完全就绪后再打开页面并立即渲染；解析阶段会把超长列表（>60 项）、表格（>80 行）、
  代码块（>120 行）与纯文本段落（>4000 字符）拆分为多个顶层节点，再按字符预算（约 2600 字 /
  最多 8 节点）分块，主线程按可见块懒构建，块内使用轻量 `Text.rich`（不逐块启用 `SelectableText`），
  长文档打开与拖动保持流畅；使用
  （标题 / 列表 / 表格 / 代码块 / 引用 / 本地图片等，2 MB 截断）；顶栏保留查找替换、源码切换
  与更多菜单（源码与预览同时显示 / 保存 / 复制全部文本），同时显示时左右分栏（左源码编辑、
  右预览实时刷新），源码变化经 280ms 防抖后在 isolate 中重解析（保留旧预览，不阻塞输入），
  源码支持 Ctrl+S 保存（保留原编码与换行符）与未保存返回确认，链接点击复制到剪贴板；
  内容框内禁用默认滚动条，只保留外部进度条。
- 格式转换由 `core/conversion_service.dart` 提供：图片使用 ImageService 解码后由 Dart `image`
  编码为目标格式；桌面端音视频调用 ffmpeg，默认 `-c copy` 无损流复制，失败时提示可关闭无损模式
  重新编码；WAV 目标只支持 PCM，统一使用 `-vn -c:a pcm_s16le`；转换结果显示全局进度，
  产物写入同目录不覆盖原文件。
- 文档预览 `DocumentViewerPage` 调用 `core/document_service.dart` 提取文本：
  docx / xlsx / pptx / odt / ods / odp / rtf / epub 使用 archive + xml 解析；
  文本提取在 `Isolate.run` 中执行；右上角更多菜单提供十六进制查看与复制全文。
- PDF 查看 `PdfViewerPage` 经 `core/pdf_service.dart` 按页渲染为图片并支持 1~4 列显示
  （右上角配置，列数保存在设置 `pdf_columns`）：Android `PdfRenderer`、iOS `PDFKit`、
  桌面端 `pdfinfo` + `pdftoppm`；渲染队列最多同时 2 页，页面滚出视口时取消排队任务，缓存 48 页。
- 文本 / 文档 / 十六进制查看统一使用 `FramedScrollArea`：四边固定间距内容框，
  右侧预留竖直滚动进度条 `VerticalScrollProgress`。
- 原始 PCM（.pcm）不含文件头，`PcmService.analyze` 只解析 WAV 文件头；原始 PCM 在打开前通过
  `showPcmFormatDialog` 让用户选择采样率 / 位深 / 声道数（预设覆盖 1~32 声道，显示预计时长并记住上次选择），
  播放前在 isolate 中生成可播放 WAV 缓存，准备期间居中显示加载中；播放页显示格式信息
  （如「PCM · 16 bit · 44.1kHz · 16声道」）与可横向滚动的声道切换（全部 / 各声道），
  声道提取在 isolate 中完成。
- 二进制文件使用 `HexViewerPage` 十六进制查看，按 64 行分块异步读取、滚动时逐块填充，
  表头与每行按实测等宽字符宽度绘制行 / 列分割横竖线，顶部可切换 ASCII 字符显示；
  文本 / 文档预览的更多菜单提供十六进制查看。
- 设置页按外观 / 文件列表 / 媒体查看 / 存储 / 关于分组并带分组图标；浏览页将设置、刷新、
  任务中心、操作记录、清理工具、搜索与最近位置收进右上角更多菜单。
- 压缩包解压支持 zip / tar / gzip / bzip2 / xz / zstd 各变体（archive 4.x），
  rar / 7z 在桌面端调用系统 7z / unrar；.001/.002 多卷包按前缀自动收集连续分卷
  （点击任一分卷均可），解码与写盘在后台 isolate 执行。
- 打开文件 / 文档等耗时准备阶段超过短暂延迟后显示居中加载层（`runWithBusy`）。
- 背景外观由 `ui/backdrop.dart` 提供：`AppBackground` 全局铺背景色或背景图（主页面 / 设置页）；
  `MediaBackdropWidget` 将背景图预渲染为模糊图供媒体查看器衬底，无背景图时回退背景色。
- 路径边界由 `FileService.accessibleRootOf` / `crumbs(path, locations: ...)` / `displayPath` 计算：
  面包屑、导航栈、粘贴目标页、最近位置、搜索范围、文件属性等 UI 路径都只展示用户可访问根目录
  以内的部分（Android / iOS 以应用可访问位置为根，根节点显示位置名称；Linux 等桌面端以 `/` 为根）；
  不可访问的上级目录不出现在界面中，也无法通过返回键进入。
- 跨页跳转用 `page_nav.dart` 的 ValueNotifier 事件总线；再次点击 dock 项回页面顶部；
  按住 dock 时选中指示框放大并跟随指针移动，经过的按钮图标与文字整体放大，松手选中对应页面。
- UI 基础设施由 `ui/glass.dart`（液态玻璃令牌与组件）、`ui/no_glass.dart`（非玻璃语义）、
  `ui/widgets.dart`（通用组件与弹窗）、`ui/theme.dart`（主题与语义色令牌 `AppColors`）、
  `ui/file_visual.dart`、`ui/file_tiles.dart` 组成，
  详细规范见 [`UI_DESIGN.md`](UI_DESIGN.md)：统一透明度和形态语言、无波纹缩放交互、
  胶囊标题 / 工具栏 / 返回按钮 / 开关 / 菜单面板、透明遮罩玻璃弹窗、玻璃 Toast / 进度层、
  深色媒体场景 `GlassDarkScope`、二级页面 `glassPageRoute` 转场；
  文件列表 / 网格使用实底卡片，不在长列表中逐条模糊。

## 异步与 UI 解耦规范

核心目标：**UI 线程只负责状态渲染与交互响应；任何可能阻塞的操作都异步执行、可取消、
有明确的加载反馈，页面和控件在等待期间保持可操作。**

### 1. 职责边界

- UI 层不得在 `build`、`initState` 或事件回调中执行同步大文件读取、全目录遍历、文本解析、
  图片解码、压缩 / 解压、类型转换或外部进程调用。
- `core` 服务对外暴露异步 API（`Future<T>` / `Stream<T>` / 回调式进度），不依赖 `BuildContext`，
  不弹窗、不导航；需要用户反馈时通过返回值、异常或状态通知交回 UI。
- 状态通过 `AppState`、`ValueNotifier`、`ChangeNotifier`、`OperationProgress`、`TaskCenter`
  等模型传播；页面使用 `AnimatedBuilder` / `ValueListenableBuilder` / `setState` 局部刷新。
- 页面间的跳转与刷新通过 `page_nav.dart` 事件总线通知，不在业务层直接操作路由。

### 2. 异步执行规范

#### 2.1 纯 Dart 重计算 → `Isolate.run`

适用：目录递归搜索、清理扫描、文档文本提取、图片编码、压缩包创建与解析、属性统计 / 哈希、
PCM 声道处理等 CPU / 解析工作。

- 参数与返回值必须可跨 isolate 传递，尽量使用基础类型、`List`、`Map`、`Uint8List`。
- `Isolate.run` 的闭包放在顶层 helper 函数中创建，只捕获基础类型参数；
  不得捕获 `State`、`BuildContext`、`AppState`、控制器或回调等不可传递对象。
- UI 只等待 `Future` 结果，期间显示加载状态；结果返回后检查 `mounted` 再 `setState`。
- 当前实现示例：`FileService` 压缩包解析 / 创建、`DocumentService` 文档提取、
  `ConversionService` 图片编码、`ImageService` 扩展图片解码、`PcmService.prepare` 声道缓存、
  `FileInfoService` 统计与哈希。

#### 2.2 外部进程 / 原生通道 → 有界并发队列

适用：ffmpeg / pdftoppm / pdfinfo 等桌面进程，Android/iOS 的 PDF、缩略图、HEIC 等 MethodChannel。

- 必须有并发上限，禁止用户快速滚动 / 连续点击时同时拉起大量进程或通道调用。
- 排队任务必须支持取消或跳过：请求方持有请求序号或取消标记，页面销毁、参数变化、
  元素滚出视口时丢弃过期结果。
- 结果进入有容量上限的缓存，避免重复渲染和无界内存增长。
- 当前实现示例：
  - `PdfService`：最多同时渲染 2 页，页面滚出视口时排队任务直接跳过，缓存 48 页；
  - `ConversionService`：ffmpeg 异步执行并上报进度，WAV 目标固定 PCM 编码保证可播放；
  - 缩略图：磁盘缓存 + 原生抽帧 / ffmpeg 异步回退。

#### 2.3 文件 IO → 异步 API + 尺寸上限

- 读取文件使用 `readAsBytes` / `readAsString` 等异步 API，禁止在 UI 路径使用 `readAsBytesSync`、
  `Directory.listSync` 遍历大目录。
- 大文件预览必须有字节上限（文本 1 MB、Markdown 2 MB 等），超限时截断并显示提示条，
  禁用保存等不可靠操作。
- 目录枚举使用 `await for` 异步流并带内存缓存（`FileService`，最多 64 个目录）；
  写操作后失效相关缓存。

#### 2.4 高频交互 → 防抖 / 节流 / 上限

- 输入驱动的搜索、解析、布局测量必须防抖或节流：搜索输入 280 ms 防抖；
  行号栏测量 40 ms 防抖；PDF 渲染按需排队。
- 结果集必须有上限并提示截断：搜索最多 500 条，查找匹配最多 500 处（显示 `+`）。
- 避免整页重建：预览只在文本变化时重建，列表使用懒加载组件。

#### 2.5 导航与加载反馈

- **先进入页面，再加载数据**：页面切换不等待目录扫描、文件读取、页数统计等异步结果；
  新页面立即渲染骨架 / 顶栏 / 返回按钮，在内容区显示居中加载框或逐项加载占位。
- 无法避免的前置准备工作（如媒体序列打开前的同目录扫描）使用 `runWithBusy` 显示全局居中加载层：
  延迟 120 ms 后出现，短暂操作不闪烁。
- 耗时文件操作（导入 / 复制 / 移动 / 删除 / 解压 / 恢复 / 格式转换）统一走 `runWithProgress`，
  由 `OperationProgressOverlay` 展示标签与进度，同时写入 `TaskCenter`。
- 页面/查看器等待数据时统一在内容区居中显示 `CenteredLoadingBox`（玻璃面板 + 转圈 + 文案）；
  列表、查看器与媒体页加载、PDF 每页渲染、音频准备、最近文件/收藏/回收站/搜索扫描均使用该居中提示框，
  并保留顶栏与返回按钮。
- **任何状态都可退出**：加载、失败、空态都必须保留返回入口；错误态显示原因与重试按钮，
  不允许整页白屏或仅有一行不可见错误文字。
- 明确区分加载态 / 空态 / 错误态，不在加载失败后静默展示空列表。

#### 2.6 取消、竞态与生命周期

- 异步回调返回后必须检查 `mounted`（或 widget key / 请求序号）再更新状态或导航。
- 同一操作的重复触发使用请求序号丢弃旧结果（目录加载、PDF 渲染、搜索、查找替换）。
- `dispose` 中取消定时器、滚动控制器、流订阅、监听器、正在排队的任务。
- 页面销毁后不得调用 `Navigator`、`showToast`、`BuildContext`；使用前检查 `context.mounted`。
- 播放器、文件句柄、临时文件、缓存条目都在完成或异常路径中释放。

#### 2.7 错误处理

- 业务层抛出明确异常（如 `ConversionException`、`PdfException`、`FormatException`），
  UI 层转换为 Toast、内联错误文本或错误状态页面，不向用户暴露未捕获异常。
- 错误信息保留可操作上下文（如「无损转换失败，可关闭无损模式重试」「WAV 目标自动编码为 PCM」）。

### 3. 性能与资源约束

| 项目 | 约束 |
|---|---|
| 单帧预算 | 任何同步逻辑尽量 < 1 帧（16 ms）；可能超过 1 帧的工作移出 UI 线程 |
| Isolate / 进程并发 | CPU isolate 按需使用；外部进程同时最多 2 个（PDF 渲染） |
| 列表渲染 | 文件列表 / 网格 / PDF 页面 / 瀑布流全部懒加载（`ListView.builder`、`GridView.builder`） |
| 内存上限 | 文本 1 MB、Markdown 2 MB 截断；PDF 缓存 48 页；目录缓存 64 个；匹配 / 搜索上限 500 |
| 图片解码 | 使用缩略图缓存、`cacheWidth` 限制解码尺寸；不在列表条目上叠加 `BackdropFilter` |
| 滚动卡顿 | 快速滚动只处理可见项；过期请求取消；页面切换不做透明叠加重排 |

### 4. 代码审查清单

- [ ] `build` / `initState` / 点击回调中没有同步大文件 IO、递归遍历、解析或外部进程调用。
- [ ] 长耗时操作有加载态（局部加载框 / 全局进度条），失败有错误态与重试。
- [ ] 页面切换不等待业务结果；加载中仍可返回与操作。
- [ ] 异步结果使用前检查 `mounted` / 请求序号，过期结果被丢弃。
- [ ] 重复触发、滚动快速划过、弹窗反复打开不会堆积任务或进程。
- [ ] 定时器、监听器、控制器、流订阅在 `dispose` 中释放。
- [ ] 列表用 builder 懒加载，结果集有上限并提示截断。
- [ ] 业务逻辑位于 `core`，UI 不直接拼接文件格式解析、编码或压缩算法。
- [ ] 界面文字与错误提示可读，加载 / 空 / 错误状态区分明确。

### 5. 反例

- 在 `initState` 直接同步遍历整个目录或调用 `Process.run(...).then` 前做大量同步计算。
- 进入页面先长时间转圈才显示页面骨架，或加载失败后只显示无法阅读的文字且没有返回按钮。
- 快速拖动 PDF / 列表时同时发起几十个渲染或解析请求。
- 在 `build` 里创建控制器、启动定时器或发起无缓存请求。
- 异步回调里未检查 `mounted` 就 `setState` / `Navigator.pop`。
- 把 ffmpeg、解压、文档解析逻辑写在页面文件中。

## 持久化布局

数据根 = 各平台规范的应用私有目录（`core/platform_paths.dart`）：

```
<数据根>/
├── settings.json      # 默认视图 / 按目录视图模式 / 排序 / 隐藏文件 / 网格列数 / 无边框 / 面包屑 / 底部媒体条 / 背景色 / PDF 列数 / 时间显示毫秒
├── favorites.json     # 收藏路径（目录 / 文件）
├── background         # 应用背景图（可选，本地图片拷贝）
└── trash/             # 回收站（每个条目旁伴生 <name>.__meta 元数据）
```

- Android：外部存储应用目录（浏览入口）+ 应用私有目录（数据）
- iOS：沙盒 `Documents`（用户可见）+ 沙盒 `Library/Application Support/FileManager`（数据）
- Linux：`~/.local/share/filemanager`

## iOS 文件管理策略（核心设计）

iOS 的文件访问受沙盒限制，没有系统级文件管理入口，策略围绕
「**用户数据进 Documents（可见可映射）**、**应用数据进 AppSupport（私有）**」展开。

### 1. 沙盒目录职责

| 目录 | 用途 | 对「文件」App 可见 |
|---|---|---|
| `Documents` | 用户数据的家：导入的数据、用户创建的内容 | 直接映射 |
| `AppSupport/FileManager` | 设置、收藏、回收站等应用数据 | 私有 |

### 2. 导入策略（数据从哪来）

- **相册导入**：走 `image_picker`（PHPicker）——系统代理选择，**不需要相册权限弹窗**，
  选中的文件拷贝进沙盒。
- **「文件」App 导入**：文件走 `file_selector`（选中的文件在沙盒临时目录，拷入目标目录）。
- **文件夹导入（iOS 特例）**：`file_selector` 的 iOS 实现未提供目录选择（`getDirectoryPath` 未实现），
  改用原生 channel（`flutter_filemanager/files` 的 `pickFolder`）：
  `UIDocumentPickerViewController(forOpeningContentTypes: [.folder])`，
  选中后 `startAccessingSecurityScopedResource` 授权，Dart 递归拷贝**保留目录结构**，
  完成后 `releaseFolder` 释放授权。
- 重名自动追加 `(1)` 序号，永不覆盖。
- 入口在浏览页右上角「导入」（仅 iOS 显示），导入到当前浏览目录。

### 3. 「文件」App 直接映射

`Info.plist` 声明 `UIFileSharingEnabled` + `LSSupportsOpeningDocumentsInPlace`：

- 沙盒 `Documents` 目录整体出现在「文件」App 的"我的 iPhone"里，**双向实时可见**——
  用户在「文件」里增删改，app 内浏览立即可见，反之亦然。
- 这是官方支持的映射方式，不涉及安全作用域书签等复杂机制。
- 因此：**用户可见的内容必须放 Documents，不要散落到私有目录**。

### 4. 删除与回收站策略

iOS 文件系统没有系统回收站，「文件」App 里的删除不可撤销。策略：

- **任何删除（浏览页 / 媒体浏览页）先移入应用私有回收站** `AppSupport/FileManager/trash/`，
  原条目旁写 `<name>.__meta` 元数据（原始路径 / 删除时间 / 是否目录）。
- 回收站页支持**恢复到原位置**（原父目录不存在则重建，重名自动序号）、
  **彻底删除**、**一键清空**（均二次确认）。
- 回收站在私有目录，外部（「文件」App）不可见——恢复期间用户数据不会被误动。
- 放弃回收站条目即真正释放空间；设置里未提供"立即清空"以外的清理选项。

### 5. 权限矩阵

| 能力 | 弹窗 | 说明 |
|---|---|---|
| 相册导入 | 无 | PHPicker 系统代理选择，官方无需权限 |
| 文件导入 / 映射 | 无 | 文档选择器与 File Sharing 均无需运行时权限 |
| 定位 / 相机 / 麦克风 | 未使用 | Info.plist 不声明 |

### 6. 后台与挂起限制

iOS 无后台保活机制：退后台 / 锁屏后 app 被系统挂起（长操作会中断）。
文件操作均为短事务（拷贝 / 移动 / 解压），正常操作不受影响；大文件夹导入请在前台完成。

### 7. 媒体瀑布流与全屏查看

- 浏览页顶部按钮进入独立的 `WaterfallPage`：当前目录全部条目按拼图布局铺满行宽
  （媒体按真实宽高比 `ThumbService.aspectOf`，其他条目为方形卡片），点击媒体进入全屏。
- 点击浏览列表中的图片 / 视频进入 `MediaFeedPage` 全屏查看同目录媒体序列，左右滑动切换；
  瀑布流页面与多列网格互不复用布局。
- 设置项 `showMediaStrip`（默认开启）：全屏查看时在底部显示前后媒体缩略图条，
  横向滚动并自动居中当前项，点击缩略图跳转。

### 8. 视频播放集成

- `core/video_meta.dart` 解析 mp4/mov 容器 `tkhd` 视频宽高，播放前定显示比例；
  播放中再以 `videoParams` 修正，避免预览 / 播放跳变。
- `ui/video_controls.dart` 统一玻璃控制条：当前时长 / 总时长 + 可拖动进度条，
  上一个 / 下一个媒体、快退 / 播放暂停 / 快进、倍速、循环、字幕；点击画面切换显隐。
- 音视频播放页顶栏返回按钮始终悬浮可见；播放失败显示暗色背景上的错误说明与重试按钮，
  不遮蔽返回入口；只有视频才创建 `VideoController`；WAV 解析文件头并单独处理 PCM 声道，
  原始 PCM 使用用户选择的格式；音频准备 / 切换声道期间内容区居中显示加载圈与格式信息。
- 播放页监听应用生命周期：hidden / inactive / paused 时记录并暂停，resumed 时恢复播放。
- 视频渲染兼容：Linux 上 `media_kit_video 2.0.1` 的 H/W EGL 纹理不可用（黑屏/蓝屏），
  S/W 纹理 `rgb0` 的 alpha 为 0 又会透明白屏；工程通过 `dependency_overrides` 引入
  `third_party/media_kit_video`（将 S/W 像素 alpha 补为 0xFF，并使用渲染 / 显示双缓冲交换，
  避免 mpv 写入与 Flutter 读取竞争导致闪屏），Linux 入口关闭 Impeller 使用 Skia，Linux 播放
  强制 `enableHardwareAcceleration: false` 走 S/W 纹理，其他平台保持 H/W；
  `Video` 使用 `fill: Colors.transparent`，视频按 `BoxFit.contain` 缩放后留白透出模糊玻璃背景。

### 9. 后续演进方向

- 「文件」App 内**就地编辑**（security-scoped resource 直接读写外部文件，而非拷贝入沙盒）——
  需要原生 channel 实现 `startAccessingSecurityScopedResource`。
- iCloud Drive 目录（ubiquity container）接入。
- 大文件导入进度与取消。

## 协作守则

- 改动后 `flutter analyze` 0 issue；每轮迭代 Linux 构建 + 冒烟验证。
- 注释只写接口说明，不写修复记录与过程描述；不引入迁移 / 兼容代码。
- UI 迭代遵循 [`UI_DESIGN.md`](UI_DESIGN.md)：玻璃组件走 `GlassSurface`，非玻璃语义走 `NoGlass`，
  不手写模糊 / 透明度 / 渐变，不在长列表中逐条叠加 `BackdropFilter`。
- 异步与加载行为遵循本文档「异步与 UI 解耦规范」。
- 行为与策略变更后同步更新本文件、`README.md` 与 `UI_DESIGN.md`。
