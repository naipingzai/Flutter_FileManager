class FileEntry {
  FileEntry({
    required this.name,
    required this.path,
    required this.isDirectory,
    required this.size,
    required this.modified,
    required this.isHidden,
    required this.extension,
  });

  final String name;
  final String path;
  final bool isDirectory;
  final int size;
  final DateTime modified;
  final bool isHidden;
  final String extension;

  Map<String, dynamic> toMap() => {
    'name': name,
    'path': path,
    'isDirectory': isDirectory,
    'size': size,
    'modified': modified.millisecondsSinceEpoch,
    'isHidden': isHidden,
    'extension': extension,
  };

  static FileEntry fromMap(Map<String, dynamic> j) => FileEntry(
    name: j['name'] as String,
    path: j['path'] as String,
    isDirectory: j['isDirectory'] as bool,
    size: (j['size'] as num).toInt(),
    modified: DateTime.fromMillisecondsSinceEpoch(
      (j['modified'] as num).toInt(),
    ),
    isHidden: j['isHidden'] as bool,
    extension: j['extension'] as String,
  );
}

class FileLocation {
  const FileLocation({
    required this.id,
    required this.name,
    required this.path,
    required this.description,
    required this.kind,
  });

  final String id;
  final String name;
  final String path;
  final String description;
  final String kind;
}

class AppSettings {
  String viewMode; // list / grid
  String sortMode; // name / time / size
  bool showHidden;
  int background;
  int gridColumns;
  bool showBreadcrumb;
  bool borderless; // 去掉圆角卡片边框：多列矩形紧排、单行用分隔线
  bool showMediaStrip; // 全屏媒体查看时底部显示前后媒体缩略图条
  bool showProgressMs; // 播放进度时间显示到毫秒（默认关闭）
  bool sortReverse; // 排序结果反向（升序 / 降序切换）
  bool foldersFirst; // 列表排序时文件夹排在文件前面
  int pdfColumns; // PDF 阅读多列显示列数（1 ~ 4）
  int glassLevel; // 液态玻璃液态程度（0 ~ 100，控制模糊强度）
  bool glassAdaptiveColor; // 动态取色：玻璃从覆盖内容中提取实际颜色渲染
  bool showLineNumbers; // 文本编辑器显示行号（默认关闭）
  bool preferNativePlayer; // 视频播放优先走系统原生（ExoPlayer / AVPlayer），关闭则走 media_kit (mpv)
  List<String> recentDirs; // 最近访问目录
  Map<String, int> videoPositions; // 视频路径 → 上次播放位置（毫秒）
  Map<String, String> dirViewModes; // 目录路径 → 该目录最近使用的显示模式

  AppSettings({
    this.viewMode = 'list',
    this.sortMode = 'name',
    this.showHidden = false,
    this.background = 0,
    this.gridColumns = 3,
    this.showBreadcrumb = false,
    this.borderless = false,
    this.showMediaStrip = true,
    this.showProgressMs = false,
    this.sortReverse = false,
    this.foldersFirst = true,
    this.pdfColumns = 1,
    this.glassLevel = 100,
    this.glassAdaptiveColor = false,
    this.showLineNumbers = false,
    this.preferNativePlayer = true,
    List<String>? recentDirs,
    Map<String, int>? videoPositions,
    Map<String, String>? dirViewModes,
  }) : recentDirs = recentDirs ?? [],
       videoPositions = videoPositions ?? {},
       dirViewModes = dirViewModes ?? {};

  factory AppSettings.fromJson(Map<String, dynamic> j) {
    final modes = <String, String>{};
    final rawModes = j['dir_view_modes'];
    if (rawModes is Map) {
      rawModes.forEach((key, value) {
        if (value == 'list' || value == 'grid') {
          modes[key.toString()] = value as String;
        }
      });
    }
    final recentDirs =
        (j['recent_dirs'] as List?)?.whereType<String>().toList() ?? <String>[];
    final videoPositions = <String, int>{};
    final rawPositions = j['video_positions'];
    if (rawPositions is Map) {
      rawPositions.forEach((key, value) {
        final ms = (value as num?)?.toInt();
        if (ms != null) videoPositions[key.toString()] = ms;
      });
    }
    return AppSettings(
      viewMode: j['view_mode'] as String? ?? 'list',
      sortMode: j['sort_mode'] as String? ?? 'name',
      showHidden: j['show_hidden'] as bool? ?? false,
      background: (j['background'] as num?)?.toInt() ?? 0,
      gridColumns: (j['grid_columns'] as num?)?.toInt() ?? 3,
      showBreadcrumb: j['show_breadcrumb'] as bool? ?? false,
      borderless: j['borderless'] as bool? ?? false,
      showMediaStrip: j['show_media_strip'] as bool? ?? true,
      showProgressMs: j['show_progress_ms'] as bool? ?? false,
      sortReverse: j['sort_reverse'] as bool? ?? false,
      foldersFirst: j['folders_first'] as bool? ?? true,
      pdfColumns: ((j['pdf_columns'] as num?)?.toInt() ?? 1).clamp(1, 4),
      glassLevel: ((j['glass_level'] as num?)?.toInt() ?? 100).clamp(0, 100),
      glassAdaptiveColor: j['glass_adaptive_color'] as bool? ?? false,
      showLineNumbers: j['show_line_numbers'] as bool? ?? false,
      preferNativePlayer: j['prefer_native_player'] as bool? ?? true,
      recentDirs: recentDirs,
      videoPositions: videoPositions,
      dirViewModes: modes,
    );
  }

  Map<String, dynamic> toJson() => {
    'view_mode': viewMode,
    'sort_mode': sortMode,
    'show_hidden': showHidden,
    'background': background,
    'grid_columns': gridColumns,
    'show_breadcrumb': showBreadcrumb,
    'borderless': borderless,
    'show_media_strip': showMediaStrip,
    'show_progress_ms': showProgressMs,
    'sort_reverse': sortReverse,
    'folders_first': foldersFirst,
    'pdf_columns': pdfColumns,
    'glass_level': glassLevel,
    'glass_adaptive_color': glassAdaptiveColor,
    'show_line_numbers': showLineNumbers,
    'prefer_native_player': preferNativePlayer,
    'recent_dirs': recentDirs,
    'video_positions': videoPositions,
    'dir_view_modes': dirViewModes,
  };
}
