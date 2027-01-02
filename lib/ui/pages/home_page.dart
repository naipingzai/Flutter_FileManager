import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../core/file_info_service.dart';
import '../../core/file_service.dart';
import '../../core/file_types.dart';
import '../../core/native/native_core.dart';
import '../../core/platform_paths.dart';
import '../file_tiles.dart';
import '../page_nav.dart';
import '../popups/anchored_popup.dart';
import '../popups/toast.dart';
import '../theme.dart';
import '../viewers/file_open.dart';
import '../widgets.dart';
import 'settings_page.dart';
import 'paste_target_page.dart';
import 'tools_pages.dart';

/// 首页：最近图片（多列网格）+ 最近文件（按日期分组的单行列表），
/// 右上角为工具入口与设置按钮
class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.onOpenBrowse});

  final ValueChanged<String> onOpenBrowse;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  static const _contentKinds = [
    'files',
    'docs',
    'documents',
    'downloads',
    'pictures',
    'music',
    'videos',
  ];
  static const _maxItems = 100;

  final _bodyScrollCtrl = ScrollController();
  final _recentPopup = AnchoredPopup();
  final _actionPopup = AnchoredPopup();
  List<FileEntry> _entries = [];
  List<FileLocation> _quickPlaces = [];
  List<FileEntry> _images = [];
  List<MapEntry<String, List<FileEntry>>> _fileGroups = [];
  final Map<String, ({int size, int files, int dirs})?> _placeStats = {};
  bool _loading = false;
  bool _showPlaces = true;
  bool _showStats = true;
  bool _showImages = true;
  bool _showFiles = true;
  bool? _lastShowHidden;
  String _error = '';
  int _loadSeq = 0;

  AppState get _state => AppState.instance;

  /// 行对齐基准边距：与文件行（borderless ? 12 : 16）一致
  double get _pad => _state.settings.borderless ? 12 : 16;

  @override
  void initState() {
    super.initState();
    pageTopNotifier.addListener(_onTopRequest);
    _state.addListener(_onStateChanged);
    _lastShowHidden = _state.settings.showHidden;
    _refreshQuickPlaces();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  void _refreshQuickPlaces() {
    _quickPlaces = PlatformPaths.quickLocations(
      _state.appDataRoot,
      _state.locations,
    );
    _loadPlaceStats();
  }

  /// 逐个加载常用位置的容量统计（isolate 计算 + 服务层缓存，不阻塞 UI）
  Future<void> _loadPlaceStats() async {
    for (final place in _quickPlaces) {
      if (_placeStats.containsKey(place.path)) continue;
      _placeStats[place.path] = null;
      final s = await FileInfoService.recursiveStatsCached(place.path);
      if (!mounted) return;
      setState(() => _placeStats[place.path] = s);
    }
  }

  @override
  void dispose() {
    pageTopNotifier.removeListener(_onTopRequest);
    _state.removeListener(_onStateChanged);
    _actionPopup.dispose();
    _recentPopup.dispose();
    _bodyScrollCtrl.dispose();
    super.dispose();
  }

  void _onStateChanged() {
    if (!mounted) return;
    final showHidden = _state.settings.showHidden;
    if (showHidden != _lastShowHidden) {
      _lastShowHidden = showHidden;
      _load();
      return;
    }
    _recomputeSections();
    setState(() {});
  }

  void _onTopRequest() {
    if (pageTopNotifier.page == Dest.home) {
      scrollControllerToTop(_bodyScrollCtrl);
    }
  }

  Future<void> _load() async {
    final seq = ++_loadSeq;
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final showHidden = _state.settings.showHidden;
      final roots = <String>[];
      for (final location in _state.locations) {
        if (!_contentKinds.contains(location.kind)) continue;
        if (await Directory(location.path).exists()) roots.add(location.path);
      }
      final raw = roots.isEmpty
          ? const <Map<String, dynamic>>[]
          : await _scanRecentsInIsolate(roots, showHidden, _maxItems);
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _refreshQuickPlaces();
        _entries = raw.map(FileEntry.fromMap).toList();
        _recomputeSections();
        _loading = false;
      });
    } catch (e) {
      if (!mounted || seq != _loadSeq) return;
      setState(() {
        _error = e.toString().split('\n').first.trim();
        _loading = false;
      });
    }
  }

  /// 按设置切分图片 / 文件分组：仅在数据或设置变化时计算，不随每次 build 重算
  void _recomputeSections() {
    final settings = _state.settings;
    final sorted = List.of(_entries)
      ..sort(
        (a, b) => FileService.compareEntries(
          a,
          b,
          settings.sortMode,
          reverse: settings.sortReverse,
        ),
      );
    _images = sorted.where((e) => FileTypes.isImage(e.extension)).toList();
    final files = sorted
        .where((e) => !FileTypes.isImage(e.extension))
        .toList();
    _fileGroups = _groupByDate(files);
  }

  Future<void> _openFile(FileEntry e) async {
    final changed = await FileOpenService.open(context, e);
    if (changed && mounted) _load();
  }

  void _jumpToLocation(FileEntry e) {
    widget.onOpenBrowse(p.dirname(e.path));
  }

  void _toggleFavorite(FileEntry e) {
    final fav = _state.isFavorite(e.path);
    _state.setFavorites([e.path], !fav);
    showCenteredPopup(
      context,
      message: fav ? '已取消收藏' : '已收藏',
      icon: fav ? Icons.star_border : Icons.star,
      iconColor: AppColors.favorite,
    );
  }

  void _openEntryMenu(FileEntry e, BuildContext anchorContext) {
    final fav = _state.isFavorite(e.path);
    _actionPopup.toggle(
      context,
      anchorContext: anchorContext,
      panelBuilder: (_) => GlassMenuPanel(
        width: 210,
        children: [
          GlassMenuItem(
            icon: fav ? Icons.star : Icons.star_border,
            label: fav ? '取消收藏' : '收藏',
            iconColor: AppColors.favorite,
            onTap: () {
              _actionPopup.close();
              _toggleFavorite(e);
            },
          ),
          GlassMenuItem(
            icon: Icons.folder_open_outlined,
            label: '跳转到所在目录',
            onTap: () {
              _actionPopup.close();
              _jumpToLocation(e);
            },
          ),
        ],
      ),
    );
  }

  /// 清理工具扫描根：优先第一个常用内容目录，回退用户主目录
  String get _cleanupRoot {
    for (final location in _state.locations) {
      if (_contentKinds.contains(location.kind)) return location.path;
    }
    return Platform.environment['HOME'] ?? Directory.systemTemp.path;
  }

  void _showRecentLocations() {
    final dirs = List<String>.of(_state.settings.recentDirs);
    if (dirs.isEmpty) {
      showToast(context, '暂无最近访问目录');
      return;
    }
    _recentPopup.toggle(
      context,
      centered: true,
      panelBuilder: (popupContext) {
        final width = (MediaQuery.sizeOf(popupContext).width - 48).clamp(
          260.0,
          420.0,
        );
        return GlassMenuPanel(
          width: width,
          padding: const EdgeInsets.fromLTRB(6, 8, 6, 6),
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(10, 4, 10, 8),
              child: Text(
                '最近位置',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 360),
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: dirs.length,
                separatorBuilder: (_, __) => Divider(
                  height: 1,
                  color: Theme.of(popupContext).dividerColor,
                ),
                itemBuilder: (context, i) {
                  final dir = dirs[i];
                  final name = p.basename(dir);
                  final fg = Theme.of(context).colorScheme.onSurfaceVariant;
                  return GlassTap(
                    onTap: () {
                      _recentPopup.close();
                      widget.onOpenBrowse(dir);
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.folder_outlined, size: 18, color: fg),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  name.isEmpty ? dir : name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 14),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  FileService.displayPath(
                                    dir,
                                    locations: _state.locations,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }

  void _pushPage(Widget page) {
    Navigator.push(context, glassPageRoute<void>(builder: (_) => page));
  }

  /// 粘贴目标选择的起始目录：第一个常用内容目录，回退应用数据根
  String get _pasteFallbackPath {
    for (final location in _state.locations) {
      if (_contentKinds.contains(location.kind)) return location.path;
    }
    return _state.appDataRoot;
  }

  Future<void> _pasteFromClipboard() async {
    final pasted = await Navigator.push<int>(
      context,
      glassPageRoute<int>(
        builder: (_) => PasteTargetPage(initialPath: _pasteFallbackPath),
      ),
    );
    if (pasted != null && pasted > 0 && mounted) {
      showToast(context, '已粘贴 $pasted 项');
      _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = _state.settings;
    final images = _images;
    final files = _fileGroups.fold<int>(0, (n, g) => n + g.value.length);
    final fileGroups = _fileGroups;
    return Scaffold(
      backgroundColor: Colors.transparent,
      extendBodyBehindAppBar: true,
      appBar: GlassAppBar(
        actions: [
          CompactIconButton(
            icon: Icons.history,
            tooltip: '最近位置',
            onPressed: _showRecentLocations,
          ),
          CompactIconButton(
            icon: Icons.task_alt,
            tooltip: '任务中心',
            onPressed: () => _pushPage(const TaskCenterPage()),
          ),
          CompactIconButton(
            icon: Icons.restore,
            tooltip: '操作记录',
            onPressed: () => _pushPage(const HistoryPage()),
          ),
          CompactIconButton(
            icon: Icons.cleaning_services_outlined,
            tooltip: '清理工具',
            onPressed: () => _pushPage(CleanupPage(rootPath: _cleanupRoot)),
          ),
          CompactIconButton(
            icon: Icons.settings_outlined,
            tooltip: '设置',
            onPressed: () => _pushPage(const SettingsPage()),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: CustomScrollView(
          controller: _bodyScrollCtrl,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPadding(
              padding: EdgeInsets.fromLTRB(
                0,
                glassTopInset(context) + 8,
                0,
                16 + DockSpace.of(context),
              ),
              sliver: SliverMainAxisGroup(
                slivers: [
                  SliverToBoxAdapter(
                    child: _sectionTitle(
                      '常用位置',
                      _quickPlaces.length,
                      expanded: _showPlaces,
                      onToggle: () => setState(() => _showPlaces = !_showPlaces),
                    ),                  ),
                  if (_showPlaces)
                    SliverToBoxAdapter(
                      child: _quickPlaces.isEmpty
                          ? Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: _pad,
                                vertical: 24,
                              ),
                              child: const Text('暂无可访问的常用目录',
                                  style: TextStyle(fontSize: 12)),
                            )
                          : Padding(
                              padding: EdgeInsets.symmetric(horizontal: _pad),
                              child: _quickPlacesGrid(context),
                            ),
                    ),
                  const SliverToBoxAdapter(child: SizedBox(height: 18)),
                  if (FileService.clipboardHasContent)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(_pad, 0, _pad, 0),
                        child: GlassRow(
                          child: Row(
                            children: [
                              Icon(
                                FileService.clipboardCut
                                    ? Icons.content_cut
                                    : Icons.content_paste,
                                size: 18,
                                color: Theme.of(context).colorScheme.primary,
                              ),
                              const SizedBox(width: 9),
                              Expanded(
                                child: Text(
                                  '剪贴板有 ${FileService.clipboardPaths.length} 项'
                                  '${FileService.clipboardCut ? '（剪切）' : '（复制）'}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              GlassButton(
                                icon: Icons.drive_file_move_outline,
                                label: '粘贴到…',
                                compact: true,
                                onPressed: _pasteFromClipboard,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  if (FileService.clipboardHasContent)
                    const SliverToBoxAdapter(child: SizedBox(height: 18)),
                  SliverToBoxAdapter(
                    child: _sectionTitle(
                      '存储概览',
                      _quickPlaces.length,
                      expanded: _showStats,
                      onToggle: () => setState(() => _showStats = !_showStats),
                    ),
                  ),
                  if (_showStats)
                    SliverToBoxAdapter(
                      child: _quickPlaces.isEmpty
                          ? Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: _pad,
                                vertical: 24,
                              ),
                              child: const Text('暂无可统计的目录',
                                  style: TextStyle(fontSize: 12)),
                            )
                          : Padding(
                              padding: EdgeInsets.symmetric(horizontal: _pad),
                              child: _storageOverview(context),
                            ),
                    ),
                  const SliverToBoxAdapter(child: SizedBox(height: 18)),
                  if (_loading && _entries.isEmpty)
                    const SliverToBoxAdapter(
                      child: SizedBox(
                        height: 200,
                        child: CenteredLoadingBox(label: '正在扫描最近文件…'),
                      ),
                    )
                  else if (_error.isNotEmpty)
                    SliverToBoxAdapter(child: _errorView(context))
                  else ...[
                    SliverToBoxAdapter(
                      child: _sectionTitle(
                        '最近图片',
                        images.length,
                        expanded: _showImages,
                        onToggle: () =>
                            setState(() => _showImages = !_showImages),
                      ),
                    ),
                    if (_showImages)
                      if (images.isEmpty)
                      if (images.isEmpty)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(_pad, 24, _pad, 24),
                            child: const Text('暂无最近图片',
                                style: TextStyle(fontSize: 12)),
                          ),
                        )
                      else
                        FileEntriesView(
                          entries: images,
                          viewMode: 'grid',
                          gridColumns: settings.gridColumns,
                          borderless: settings.borderless,
                          topPadding: 0,
                          sliver: true,
                          bottomPadding: 0,
                          onTap: _openFile,
                          onMore: _openEntryMenu,
                        ),
                    const SliverToBoxAdapter(child: SizedBox(height: 18)),
                    SliverToBoxAdapter(
                      child: _sectionTitle(
                        '最近文件',
                        files,
                        expanded: _showFiles,
                        onToggle: () => setState(() => _showFiles = !_showFiles),
                      ),
                    ),
                    if (_showFiles)
                      if (files == 0)
                      if (files == 0)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(_pad, 24, _pad, 24),
                            child: const Text('暂无最近文件',
                                style: TextStyle(fontSize: 12)),
                          ),
                        )
                      else
                        for (final group in fileGroups) ...[
                          SliverToBoxAdapter(child: _dateHeader(group.key)),
                          FileEntriesView(
                            entries: group.value,
                            viewMode: 'list',
                            gridColumns: settings.gridColumns,
                            borderless: settings.borderless,
                            topPadding: 0,
                            sliver: true,
                            bottomPadding: 0,
                            onTap: _openFile,
                            onMore: _openEntryMenu,
                          ),
                        ],
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _quickPlacesGrid(BuildContext context) {
    const spacing = 8.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final cols = width >= 600
            ? 4
            : width >= 420
            ? 3
            : 2;
        final itemWidth = (width - spacing * (cols - 1)) / cols;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            for (final place in _quickPlaces)
              SizedBox(
                width: itemWidth,
                child: _QuickPlaceTile(
                  place: place,
                  onTap: () => widget.onOpenBrowse(place.path),
                ),
              ),
          ],
        );
      },
    );
  }

  /// 存储概览列表：每个常用位置一行，显示总大小与文件 / 目录数
  Widget _storageOverview(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = glassIsDark(context);
    final fg = dark ? Colors.white : scheme.onSurface;
    final sub = dark
        ? Colors.white.withValues(alpha: .62)
        : scheme.onSurfaceVariant;
    return GlassSurface(
      shape: GlassShape.inner,
      blur: false,
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      child: Column(
        children: [
          for (final place in _quickPlaces) ...[
            GlassTap(
              onTap: () => widget.onOpenBrowse(place.path),
              child: Padding(
                padding:
                    kRowPadding,
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            place.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: fg,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _placeStats[place.path] == null
                                ? '统计中…'
                                : '${_placeStats[place.path]!.files} 个文件 · '
                                    '${_placeStats[place.path]!.dirs} 个目录',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11, color: sub),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      _placeStats[place.path] == null
                          ? '—'
                          : FileService.formatSize(_placeStats[place.path]!.size),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: scheme.primary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (place != _quickPlaces.last)
              Divider(height: 1, color: Theme.of(context).dividerColor),
          ],
        ],
      ),
    );
  }

  Widget _sectionTitle(
    String title,
    int count, {
    required bool expanded,
    required VoidCallback onToggle,
  }) {
    return Padding(
      padding: EdgeInsets.fromLTRB(_pad, 0, _pad, 4),
      child: Row(
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
          const SizedBox(width: 6),
          Text('$count 项', style: Theme.of(context).textTheme.bodySmall),
          const Spacer(),
          CompactIconButton(
            icon: expanded ? Icons.expand_less : Icons.expand_more,
            tooltip: expanded ? '隐藏' : '显示',
            onPressed: onToggle,
          ),
        ],
      ),
    );
  }

  Widget _dateHeader(String label) {
    return Padding(
      padding: EdgeInsets.fromLTRB(_pad, 2, _pad, 6),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }

  /// 按修改日期分组（今天 / 昨天 / M月d日 / yyyy年M月d日），保持时间倒序
  List<MapEntry<String, List<FileEntry>>> _groupByDate(List<FileEntry> files) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final groups = <String, List<FileEntry>>{};
    for (final e in files) {
      final m = e.modified;
      final day = DateTime(m.year, m.month, m.day);
      final String label;
      if (day == today) {
        label = '今天';
      } else if (day == yesterday) {
        label = '昨天';
      } else if (day.year == now.year) {
        label = '${day.month}月${day.day}日';
      } else {
        label = '${day.year}年${day.month}月${day.day}日';
      }
      groups.putIfAbsent(label, () => []).add(e);
    }
    return groups.entries.toList();
  }

  Widget _errorView(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 42),
            const SizedBox(height: 10),
            Text(
              '扫描失败：$_error',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            GlassButton(icon: Icons.refresh, label: '重试', onPressed: _load),
          ],
        ),
      ),
    );
  }
}

/// 首页常用位置快捷卡片：轻玻璃底（无模糊）+ 类型图标 + 名称 / 路径
class _QuickPlaceTile extends StatelessWidget {
  const _QuickPlaceTile({required this.place, required this.onTap});

  final FileLocation place;
  final VoidCallback onTap;

  IconData get _icon {
    switch (place.kind) {
      case 'home':
        return Icons.home_outlined;
      case 'desktop':
        return Icons.desktop_windows_outlined;
      case 'documents':
      case 'docs':
        return Icons.description_outlined;
      case 'downloads':
        return Icons.download_outlined;
      case 'pictures':
        return Icons.image_outlined;
      case 'music':
        return Icons.music_note_outlined;
      case 'videos':
        return Icons.movie_outlined;
      case 'files':
        return Icons.folder_outlined;
      case 'data':
      case 'root':
        return Icons.storage_outlined;
      default:
        return Icons.folder_outlined;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = glassIsDark(context);
    final fg = dark ? Colors.white : scheme.onSurface;
    final sub = dark
        ? Colors.white.withValues(alpha: .62)
        : scheme.onSurfaceVariant;
    return GlassTap(
      onTap: onTap,
      child: GlassRow(
        padding: kRowPadding,
        child: Row(
          children: [
            NoGlass.circle(
              size: 32,
              color: scheme.primary.withValues(alpha: dark ? .22 : .14),
              child: Icon(_icon, size: 18, color: scheme.primary),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    place.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: fg,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    place.description,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: sub),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 4),
            Icon(Icons.chevron_right, size: 16, color: sub),
          ],
        ),
      ),
    );
  }
}

Future<List<Map<String, dynamic>>> _scanRecentsInIsolate(
  List<String> roots,
  bool showHidden,
  int maxItems,
) async {
  // 功能核心层（Rust）优先
  final nativeJson = NativeCore.scanRecents(
    roots.join(';'),
    showHidden: showHidden,
    max: maxItems,
  );
  if (nativeJson != null) {
    try {
      final raw = jsonDecode(nativeJson) as List;
      return raw
          .map((e) => {
                'name': e['name'],
                'path': e['path'],
                'isDirectory': false,
                'size': e['size'],
                'modified': e['mtime_ms'],
                'isHidden': e['is_hidden'],
                'extension': e['ext'],
              })
          .toList();
    } catch (_) {}
  }
  return Isolate.run(() => _scanRecentsSync(roots, showHidden, maxItems));
}

/// 后台 isolate 扫描常用目录（顶层文件 + 一层子目录），按修改时间倒序取前 [maxItems] 项
List<Map<String, dynamic>> _scanRecentsSync(
  List<String> roots,
  bool showHidden,
  int maxItems,
) {
  final out = <Map<String, dynamic>>[];
  for (final root in roots) {
    final dir = Directory(root);
    if (!dir.existsSync()) continue;
    List<FileSystemEntity> entities;
    try {
      entities = dir.listSync(followLinks: false);
    } catch (_) {
      continue;
    }
    for (final entity in entities) {
      final name = p.basename(entity.path);
      final hidden = name.startsWith('.');
      if (hidden && !showHidden) continue;
      try {
        final stat = entity.statSync();
        if (stat.type == FileSystemEntityType.directory) {
          List<FileSystemEntity> children;
          try {
            children = Directory(entity.path).listSync(followLinks: false);
          } catch (_) {
            continue;
          }
          for (final child in children) {
            final childName = p.basename(child.path);
            if (childName.startsWith('.') && !showHidden) continue;
            try {
              final cs = child.statSync();
              if (cs.type == FileSystemEntityType.directory) continue;
              out.add(
                FileEntry(
                  name: childName,
                  path: child.path,
                  isDirectory: false,
                  size: cs.size,
                  modified: cs.modified,
                  isHidden: childName.startsWith('.'),
                  extension: p
                      .extension(childName)
                      .replaceFirst('.', '')
                      .toLowerCase(),
                ).toMap(),
              );
            } catch (_) {}
          }
        } else {
          out.add(
            FileEntry(
              name: name,
              path: entity.path,
              isDirectory: false,
              size: stat.size,
              modified: stat.modified,
              isHidden: hidden,
              extension: p.extension(name).replaceFirst('.', '').toLowerCase(),
            ).toMap(),
          );
        }
      } catch (_) {}
    }
  }
  out.sort((a, b) {
    final am = a['modified'] as int? ?? 0;
    final bm = b['modified'] as int? ?? 0;
    return bm.compareTo(am);
  });
  return out.take(maxItems).toList();
}
