import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../core/app_state.dart';
import '../../core/conversion_service.dart';
import '../../core/file_types.dart';
import '../../core/file_service.dart';
import '../../core/import_service.dart';
import '../../core/models.dart';
import '../file_tiles.dart';
import '../operation_progress.dart';
import '../page_nav.dart';
import '../popups/anchored_popup.dart';
import '../popups/sort_panel.dart';
import '../popups/convert_dialog.dart';
import '../popups/file_dialogs.dart';
import '../popups/file_info_dialog.dart';
import '../popups/toast.dart';
import '../theme.dart';
import '../viewers/file_open.dart';
import '../viewers/waterfall_page.dart';
import '../widgets.dart';
import 'paste_target_page.dart';
import 'search_page.dart';

class BrowsePage extends StatefulWidget {
  const BrowsePage({super.key});

  @override
  State<BrowsePage> createState() => _BrowsePageState();
}

class _BrowsePageState extends State<BrowsePage> {
  static const _breadcrumbHeight = 34.0;

  final _stack = <String>[];
  List<FileEntry> _entries = [];
  bool _loading = false;
  String _error = '';
  ScrollController _scrollCtrl = ScrollController(keepScrollOffset: false);
  String _scrollCtrlDir = '';
  final _sortPopup = AnchoredPopup();
  final _sortBtnKey = GlobalKey();
  final _createPopup = AnchoredPopup();
  final _createBtnKey = GlobalKey();
  final _entryMenuPopup = AnchoredPopup();
  final _crumbCtrl = ScrollController();
  bool _selecting = false; // 多选模式
  final Set<String> _selected = {};
  bool? _lastShowHidden;
  String? _lastSortMode;
  bool? _lastSortReverse;
  final Map<String, double> _scrollOffsets = {};
  final List<String> _forwardStack = [];

  AppState get _state => AppState.instance;
  String get _currentPath => _stack.isEmpty ? '' : _stack.last;

  @override
  void initState() {
    super.initState();
    pageTopNotifier.addListener(_onTopRequest);
    browseOpenLocationRequest.addListener(_onOpenLocation);
    browseBackRequest.addListener(_onBackRequest);
    _state.addListener(_onStateChanged);
    _lastShowHidden = _state.settings.showHidden;
    _lastSortMode = _state.settings.sortMode;
    _lastSortReverse = _state.settings.sortReverse;
    _stack.add(_state.locations.first.path);
    _scrollCtrlDir = _stack.first;
    _loading = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _load();
      _createPopup.toggle(
        context,
        anchorContext: _createBtnKey.currentContext,
        panelBuilder: (_) => _CreatePanel(
          onSelected: (v) {
            _createPopup.close();
            _handleCreateAction(v);
          },
        ),
      );
    });
  }

  @override
  void dispose() {
    pageTopNotifier.removeListener(_onTopRequest);
    browseOpenLocationRequest.removeListener(_onOpenLocation);
    browseBackRequest.removeListener(_onBackRequest);
    _state.removeListener(_onStateChanged);
    _sortPopup.dispose();
    _crumbCtrl.dispose();
    _createPopup.dispose();
    _entryMenuPopup.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _onTopRequest() {
    if (pageTopNotifier.page == Dest.browse) {
      _scrollOffsets[_currentPath] = 0;
      scrollControllerToTop(_scrollCtrl);
    }
  }

  void _onOpenLocation() {
    final path = browseOpenLocationRequest.value;
    if (path == null) return;
    browseOpenLocationRequest.value = null;
    _navigateTo(path);
  }

  void _onBackRequest() => _goBack();

  void _onStateChanged() {
    if (!mounted) return;
    final settings = _state.settings;
    if (settings.showHidden != _lastShowHidden ||
        settings.sortMode != _lastSortMode ||
        settings.sortReverse != _lastSortReverse) {
      _lastShowHidden = settings.showHidden;
      _lastSortMode = settings.sortMode;
      _lastSortReverse = settings.sortReverse;
      _load();
    } else {
      setState(() {});
    }
  }

  void _saveScroll() {
    if (_stack.isEmpty || !_scrollCtrl.hasClients) return;
    _scrollOffsets[_currentPath] = _scrollCtrl.offset;
  }

  void _prepareDirScroll(String dir) {
    if (_scrollCtrlDir == dir) return;
    final old = _scrollCtrl;
    _scrollCtrl = ScrollController(
      initialScrollOffset: _scrollOffsets[dir] ?? 0.0,
      keepScrollOffset: false,
    );
    _scrollCtrlDir = dir;
    WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
  }

  void _navigateTo(String path) {
    _saveScroll();
    _forwardStack.clear();
    final normalized = p.normalize(path);
    final crumbs = FileService.crumbs(normalized, locations: _state.locations);
    _stack
      ..clear()
      ..addAll(crumbs.isEmpty ? [normalized] : crumbs.map((c) => c.$2));
    _selecting = false;
    _selected.clear();
    _load();
  }

  void _openDir(String path) {
    _saveScroll();
    _forwardStack.clear();
    _stack.add(path);
    _load();
  }

  void _goBack() {
    if (_stack.length <= 1) return;
    _saveScroll();
    final current = _currentPath;
    _stack.removeLast();
    _forwardStack.remove(current);
    _forwardStack.add(current);
    _load();
  }

  void _goForward() {
    if (_forwardStack.isEmpty) return;
    _saveScroll();
    final next = _forwardStack.removeLast();
    final crumbs = FileService.crumbs(next, locations: _state.locations);
    _stack
      ..clear()
      ..addAll(crumbs.isEmpty ? [next] : crumbs.map((c) => c.$2));
    _load();
  }

  void _jumpCrumb(int index) {
    final crumbs = FileService.crumbs(
      _currentPath,
      locations: _state.locations,
    );
    if (index < 0 || index >= crumbs.length) return;
    final target = crumbs[index].$2;
    if (target == _currentPath) return;
    _navigateTo(target);
  }

  Future<void> _load({bool forceRefresh = false}) async {
    if (_stack.isEmpty) return;
    final dir = _currentPath;
    final dirChanged = dir != _scrollCtrlDir;
    final restoreOffset = dirChanged ? _scrollOffsets[dir] : null;
    if (dirChanged) _prepareDirScroll(dir);
    setState(() {
      _loading = true;
      _error = '';
      if (dirChanged) _entries = [];
    });
    try {
      final entries = await FileService.listDirectory(
        dir,
        showHidden: _state.settings.showHidden,
        sortMode: _state.settings.sortMode,
        sortReverse: _state.settings.sortReverse,
        foldersFirst: _state.settings.foldersFirst,
        forceRefresh: forceRefresh,
      );
      if (!mounted || _currentPath != dir) return;
      setState(() {
        _entries = entries;
        _loading = false;
      });
      if (restoreOffset != null && restoreOffset > 0) {
        _restoreScrollOffset(dir, restoreOffset);
      }
      _state.addRecentDir(dir);
      _scrollCrumbToEnd();
    } catch (e) {
      if (!mounted || _currentPath != dir) return;
      setState(() {
        _entries = [];
        _error = e.toString();
        _loading = false;
      });
      _scrollCrumbToEnd();
    }
    browseCanGoBack.value = _stack.length > 1;
  }

  void _restoreScrollOffset(String dir, double offset) {
    var attempts = 0;
    void attempt() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _scrollCtrlDir != dir || !_scrollCtrl.hasClients) {
          return;
        }
        final pos = _scrollCtrl.position;
        if (!pos.hasContentDimensions) {
          if (attempts++ < 3) attempt();
          return;
        }
        final target = offset.clamp(0.0, pos.maxScrollExtent).toDouble();
        if ((pos.pixels - target).abs() > 0.5) {
          _scrollCtrl.jumpTo(target);
        }
      });
    }

    attempt();
  }

  /// 面包屑滚动到最右端，保证当前目录名完整可见
  void _scrollCrumbToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_crumbCtrl.hasClients) return;
      _crumbCtrl.jumpTo(_crumbCtrl.position.maxScrollExtent);
    });
  }

  String get _folderName {
    if (_currentPath.isEmpty) return '浏览';
    return FileService.labelFor(_currentPath, _state.locations);
  }

  /// 非多选状态的操作按钮：仅保留一级按钮（单击直接生效，不弹出二级菜单）
  List<Widget> _normalActions(BuildContext context, AppSettings settings) {
    final viewMode = _state.viewModeFor(_currentPath);
    return [
      CompactIconButton(
        icon: settings.showHidden ? Icons.visibility : Icons.visibility_off,
        tooltip: settings.showHidden ? '不显示隐藏文件' : '显示隐藏文件',
        onPressed: () {
          _state.setShowHidden(!settings.showHidden);
          _load();
        },
      ),
      CompactIconButton(
        key: _sortBtnKey,
        icon: Icons.sort,
        tooltip: '排序方式',
        onPressed: () => _sortPopup.toggle(
          context,
          anchorContext: _sortBtnKey.currentContext,
          panelBuilder: (_) => SortPanel(
            current: settings.sortMode,
            reverse: settings.sortReverse,
            foldersFirst: settings.foldersFirst,
            onToggleFoldersFirst: () {
              _sortPopup.close();
              _state.setFoldersFirst(!settings.foldersFirst);
            },
            onToggleReverse: () {
              _sortPopup.close();
              _state.setSortReverse(!settings.sortReverse);
            },
            onSelected: (v) {
              _sortPopup.close();
              _state.setSortMode(v);
            },
          ),
        ),
      ),
      CompactIconButton(
        icon: viewMode == 'grid'
            ? Icons.view_list_outlined
            : Icons.grid_view_outlined,
        tooltip: viewMode == 'grid' ? '列表视图' : '网格视图',
        onPressed: () => _state.setDirViewMode(
          _currentPath,
          viewMode == 'grid' ? 'list' : 'grid',
        ),
      ),
      CompactIconButton(
        icon: Icons.slideshow_outlined,
        tooltip: '瀑布流显示',
        onPressed: _entries.isEmpty ? null : _openWaterfall,
      ),
      CompactIconButton(
        icon: Icons.search,
        tooltip: '搜索文件',
        onPressed: _openSearch,
      ),
      CompactIconButton(
        icon: Icons.refresh,
        tooltip: '刷新',
        onPressed: _loading ? null : () => _load(forceRefresh: true),
      ),
    ];
  }

  /// 多选状态的按钮：全选 + 拓展菜单（文件操作与批量处理分组）
  List<Widget> _selectActions(BuildContext context) {
    return [
      CompactIconButton(
        icon: Icons.select_all,
        tooltip: '全选',
        onPressed: _selectAll,
      ),
      Builder(
        builder: (anchor) => CompactIconButton(
          icon: Icons.more_vert,
          tooltip: '更多操作',
          onPressed: () => _openSelectionMenu(anchor),
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final settings = _state.settings;
    final scheme = Theme.of(context).colorScheme;
    final topInset = 0.0;
    final showCrumb = settings.showBreadcrumb;
    final crumbTop = topInset + 4;
    var listTop = topInset + 8;
    if (showCrumb) listTop = crumbTop + _breadcrumbHeight + 8;
    final crumbs = FileService.crumbs(
      _currentPath,
      locations: _state.locations,
    );
    final canBack = _stack.length > 1;
    final canForward = _forwardStack.isNotEmpty;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyC, control: true):
            _copySelected,
        const SingleActivator(LogicalKeyboardKey.keyX, control: true):
            _cutSelected,
        const SingleActivator(LogicalKeyboardKey.keyA, control: true):
            _shortcutSelectAll,
        const SingleActivator(LogicalKeyboardKey.f2): _shortcutRename,
        const SingleActivator(LogicalKeyboardKey.delete): _shortcutDelete,
        const SingleActivator(LogicalKeyboardKey.enter): _shortcutOpen,
        const SingleActivator(LogicalKeyboardKey.backspace): _goBack,
        const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true): _goBack,
        const SingleActivator(LogicalKeyboardKey.arrowRight, alt: true):
            _goForward,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          extendBodyBehindAppBar: false,
          floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
          floatingActionButton: Padding(
            padding: EdgeInsets.only(bottom: DockSpace.of(context)),
            child: SizedBox(
              key: _createBtnKey,
              width: 52,
              height: 52,
              child: GlassTap(
                onTap: () => _createPopup.toggle(
                  context,
                  anchorContext: _createBtnKey.currentContext,
                  panelBuilder: (_) => _CreatePanel(
                    onSelected: (v) {
                      _createPopup.close();
                      _handleCreateAction(v);
                    },
                  ),
                ),
                child: GlassSurface(
                  shape: GlassShape.pill,
                  padding: const EdgeInsets.all(14),
                  child: Icon(Icons.add, color: scheme.primary, size: 24),
                ),
              ),
            ),
          ),
          appBar: GlassAppBar(
            title: _selecting ? '已选 ${_selected.length} 项' : null,
            leading: _selecting
                ? [
                    CompactIconButton(
                      icon: Icons.close,
                      tooltip: '退出多选',
                      onPressed: _exitSelect,
                    ),
                  ]
                : [
                    if (canBack)
                      CompactIconButton(
                        icon: Icons.arrow_back,
                        tooltip: '返回上一级',
                        onPressed: _goBack,
                      ),
                    if (canForward)
                      CompactIconButton(
                        icon: Icons.arrow_forward,
                        tooltip: '前进',
                        onPressed: _goForward,
                      ),
                  ],
            actions: _selecting
                ? _selectActions(context)
                : _normalActions(context, settings),
          ),
          body: Stack(
            children: [
              Positioned.fill(
                child: _buildBody(context, settings, listTopPadding: listTop),
              ),
              if (showCrumb)
                Positioned(
                  top: crumbTop,
                  left: 16,
                  right: 16,
                  child: GlassSurface(
                    shape: GlassShape.pill,
                    padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
                    child: SingleChildScrollView(
                      controller: _crumbCtrl,
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (var i = 0; i < crumbs.length; i++) ...[
                            GlassTap(
                              onTap: () => _jumpCrumb(i),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                  vertical: 3,
                                ),
                                child: Text(
                                  crumbs[i].$1,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: i == crumbs.length - 1
                                        ? FontWeight.w600
                                        : FontWeight.normal,
                                    color: i == crumbs.length - 1
                                        ? scheme.primary
                                        : scheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ),
                            if (i != crumbs.length - 1)
                              Icon(
                                Icons.chevron_right,
                                size: 15,
                                color: scheme.outline,
                              ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    AppSettings settings, {
    double listTopPadding = 8,
  }) {
    final viewMode = _state.viewModeFor(_currentPath);
    if (_loading && _entries.isEmpty) {
      return const CenteredLoadingBox(label: '正在读取目录…');
    }
    if (_error.isNotEmpty) {
      final scheme = Theme.of(context).colorScheme;
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline, size: 44, color: scheme.outline),
              const SizedBox(height: 10),
              Text(
                '无法读取目录：$_error',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              GlassButton(
                icon: Icons.refresh,
                label: '重试',
                onPressed: () => _load(forceRefresh: true),
              ),
            ],
          ),
        ),
      );
    }
    if (_entries.isEmpty) {
      return RefreshIndicator(
        onRefresh: () => _load(forceRefresh: true),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          children: const [
            SizedBox(height: 180),
            EmptyPlaceholder(icon: Icons.folder_open_outlined, text: '空文件夹'),
          ],
        ),
      );
    }
    return FileEntriesView(
      entries: _entries,
      controller: _scrollCtrl,
      viewMode: viewMode,
      gridColumns: settings.gridColumns,
      borderless: settings.borderless,
      topPadding: listTopPadding,
      selected: _selected,
      selecting: _selecting,
      onTap: (e) => _onTapEntry(context, e),
      onLongPress: _enterSelect,
      onMore: (e, anchor) => _openEntryMenu(e, anchor),
      onRefresh: () => _load(forceRefresh: true),
    );
  }

  Future<void> _onTapEntry(BuildContext context, FileEntry e) async {
    if (_selecting) {
      _toggleSelect(e.path);
      return;
    }
    if (e.isDirectory) {
      _openDir(e.path);
      return;
    }
    final changed = await FileOpenService.open(context, e);
    if (changed && mounted) _load();
  }

  // ============================== 多选操作 ==============================

  void _enterSelect(FileEntry e) {
    if (_selecting) {
      _toggleSelect(e.path);
      return;
    }
    setState(() {
      _selecting = true;
      _selected.clear();
      _selected.add(e.path);
    });
  }

  void _toggleSelect(String path) {
    setState(() {
      if (!_selected.remove(path)) _selected.add(path);
    });
  }

  void _exitSelect() {
    setState(() {
      _selecting = false;
      _selected.clear();
    });
  }

  void _selectAll() {
    setState(() {
      for (final e in _entries) {
        _selected.add(e.path);
      }
    });
  }

  void _toggleFavoriteSelection() {
    if (_selected.isEmpty) return;
    final allFav = _selected.every(_state.isFavorite);
    _state.setFavorites(_selected.toList(), !allFav);
    showToast(context, allFav ? '已取消收藏' : '已收藏');
  }

  void _copySelected() => _copyPaths(_selected.toList());

  void _cutSelected() => _movePaths(_selected.toList());

  Future<void> _copyPaths(List<String> paths) async {
    if (_selecting) _exitSelect();
    FileService.copyToClipboard(paths);
    setState(() {});
    await _openPasteTarget();
  }

  Future<void> _movePaths(List<String> paths) async {
    if (_selecting) _exitSelect();
    FileService.cutToClipboard(paths);
    setState(() {});
    await _openPasteTarget();
  }

  Future<void> _openPasteTarget() async {
    final pasted = await Navigator.push<bool>(
      context,
      glassPageRoute<bool>(
        builder: (_) => PasteTargetPage(initialPath: _currentPath),
      ),
    );
    if (!mounted) return;
    // 粘贴窗口关闭即结束本次复制 / 移动，不保留剪贴板与顶部粘贴提示
    FileService.clearClipboard();
    setState(() {});
    if (pasted == true) _load();
  }

  Future<void> _deleteSelected() async {
    final entries = _entries.where((e) => _selected.contains(e.path)).toList();
    await _confirmDelete(entries);
  }

  Future<void> _confirmDelete(List<FileEntry> entries) async {
    if (entries.isEmpty) return;
    final ok = await showConfirmDialog(
      context,
      title: '删除',
      content: entries.length == 1
          ? '「${entries.first.name}」将移入回收站，可随时恢复。'
          : '选中的 ${entries.length} 项将移入回收站，可随时恢复。',
      confirmLabel: '删除',
      destructive: true,
    );
    if (ok != true || !mounted) return;
    var count = 0;
    await runWithProgress('正在移入回收站', (onProgress) async {
      final total = entries.length;
      onProgress(0, total > 1 ? total : 0);
      for (var i = 0; i < total; i++) {
        final entry = entries[i];
        try {
          await FileService.moveToTrash(entry.path, _state.trashRoot);
          if (_state.isFavorite(entry.path)) {
            _state.toggleFavorite(entry.path);
          }
          count++;
        } catch (_) {}
        onProgress(i + 1, total > 1 ? total : 0);
      }
    });
    if (!mounted) return;
    showToast(context, '已移入回收站 $count 项');
    trashChangedRequest.value++;
    _exitSelect();
    _load();
  }

  void _openEntryMenu(FileEntry e, BuildContext anchorContext) {
    final scheme = Theme.of(context).colorScheme;
    final isFav = _state.isFavorite(e.path);
    final extractable =
        !e.isDirectory && FileService.isExtractable(e.extension);
    final convertible =
        !e.isDirectory && ConversionService.targetsFor(e).isNotEmpty;
    final hasExtra = extractable || convertible;
    final panel = GlassMenuPanel(
      width: 220,
      children: [
        _menuItem(context, Icons.content_copy, '复制', () {
          _entryMenuPopup.close();
          _copyPaths([e.path]);
        }),
        _menuItem(context, Icons.drive_file_move_outline, '移动', () {
          _entryMenuPopup.close();
          _movePaths([e.path]);
        }),
        _menuItem(context, Icons.delete_outline, '删除', () {
          _entryMenuPopup.close();
          _confirmDelete([e]);
        }, color: scheme.error),
        Divider(height: 8, color: scheme.outlineVariant),
        _menuHeader(context, '文件'),
        _menuItem(context, Icons.info_outline, '属性', () {
          _entryMenuPopup.close();
          _showFileInfo(context, e);
        }),
        _menuItem(context, Icons.drive_file_rename_outline, '重命名', () {
          _entryMenuPopup.close();
          _renameEntry(e);
        }),
        _menuItem(
          context,
          isFav ? Icons.star : Icons.star_border,
          isFav ? '取消收藏' : '收藏',
          () {
            _entryMenuPopup.close();
            final fav = _state.isFavorite(e.path);
            _state.setFavorites([e.path], !fav);
            showToast(context, fav ? '已取消收藏' : '已收藏');
          },
          iconColor: AppColors.favorite,
        ),
        if (hasExtra) ...[
          Divider(height: 8, color: scheme.outlineVariant),
          _menuHeader(context, '其他'),
          if (extractable)
            _menuItem(context, Icons.file_download_outlined, '解压到此处', () {
              _entryMenuPopup.close();
              _extractEntry(e);
            }),
          if (convertible)
            _menuItem(context, Icons.transform, '格式转换', () {
              _entryMenuPopup.close();
              _convertEntry(e);
            }),
        ],
      ],
    );
    _entryMenuPopup.toggle(
      context,
      anchorContext: anchorContext,
      panelBuilder: (_) => panel,
    );
  }

  void _openSelectionMenu(BuildContext anchorContext) {
    final single = _primaryEntry();
    if (single != null) {
      _openEntryMenu(single, anchorContext);
      return;
    }
    final entries = _entries.where((e) => _selected.contains(e.path)).toList();
    if (entries.isEmpty) return;
    final scheme = Theme.of(context).colorScheme;
    final allFav = _selected.isNotEmpty && _selected.every(_state.isFavorite);
    final convertible = entries.any(
      (e) => !e.isDirectory && ConversionService.targetsFor(e).isNotEmpty,
    );
    final extractable = entries.any(
      (e) => !e.isDirectory && FileService.isExtractable(e.extension),
    );
    final panel = GlassMenuPanel(
      width: 220,
      children: [
        _menuItem(context, Icons.content_copy, '复制', () {
          _entryMenuPopup.close();
          _copySelected();
        }),
        _menuItem(context, Icons.drive_file_move_outline, '移动', () {
          _entryMenuPopup.close();
          _cutSelected();
        }),
        _menuItem(
          context,
          allFav ? Icons.star : Icons.star_border,
          allFav ? '取消收藏' : '收藏',
          () {
            _entryMenuPopup.close();
            _toggleFavoriteSelection();
          },
          iconColor: AppColors.favorite,
        ),
        _menuItem(context, Icons.delete_outline, '删除', () {
          _entryMenuPopup.close();
          _deleteSelected();
        }, color: scheme.error),
        Divider(height: 8, color: scheme.outlineVariant),
        _menuHeader(context, '批量处理'),
        _menuItem(context, Icons.text_fields, '批量重命名', () {
          _entryMenuPopup.close();
          _batchRename(entries);
        }),
        if (convertible)
          _menuItem(context, Icons.transform, '批量转换', () {
            _entryMenuPopup.close();
            _batchConvert(entries);
          }),
        if (extractable)
          _menuItem(context, Icons.unarchive_outlined, '批量解压', () {
            _entryMenuPopup.close();
            _batchExtract(entries);
          }),
        _menuItem(context, Icons.folder_zip_outlined, '创建压缩包', () {
          _entryMenuPopup.close();
          _createArchive(entries);
        }),
      ],
    );
    _entryMenuPopup.toggle(
      context,
      anchorContext: anchorContext,
      panelBuilder: (_) => panel,
    );
  }

  FileEntry? _primaryEntry() {
    if (_selected.length != 1) return null;
    final path = _selected.first;
    for (final e in _entries) {
      if (e.path == path) return e;
    }
    return null;
  }

  void _shortcutSelectAll() {
    if (!_selecting) {
      setState(() {
        _selecting = true;
        _selected.clear();
        for (final e in _entries) {
          _selected.add(e.path);
        }
      });
    } else {
      _selectAll();
    }
  }

  void _shortcutRename() {
    final e = _primaryEntry();
    if (e != null) _renameEntry(e);
  }

  void _shortcutDelete() {
    if (_selecting && _selected.isNotEmpty) _deleteSelected();
  }

  void _shortcutOpen() {
    final e = _primaryEntry();
    if (e != null) _onTapEntry(context, e);
  }

  Future<void> _openSearch() async {
    final path = await Navigator.push<String>(
      context,
      glassPageRoute<String>(
        builder: (_) => SearchPage(rootPath: _currentPath),
      ),
    );
    if (path != null && mounted) _navigateTo(path);
  }

  Future<void> _batchRename(List<FileEntry> entries) async {
    if (entries.isEmpty) return;
    final options = await showBatchRenameDialog(context);
    if (options == null || !mounted) return;
    final valid = entries.where((e) => !e.isDirectory).toList();
    final targets = valid.isEmpty ? entries : valid;
    var count = 0;
    await runWithProgress('正在批量重命名', (onProgress) async {
      final total = targets.length;
      onProgress(0, total > 1 ? total : 0);
      for (var i = 0; i < total; i++) {
        final e = targets[i];
        final ext = p.extension(e.name);
        var base = p.basenameWithoutExtension(e.name);
        if (options.find.isNotEmpty) {
          base = base.replaceAll(options.find, options.replace);
        }
        final newName = '${options.prefix}$base${options.suffix}$ext';
        if (newName.trim().isEmpty ||
            newName.contains('/') ||
            newName.contains('\\')) {
          onProgress(i + 1, total > 1 ? total : 0);
          continue;
        }
        try {
          final newPath = await FileService.rename(e.path, newName);
          if (_state.isFavorite(e.path)) {
            _state.setFavorites([e.path, newPath], false);
            _state.setFavorites([newPath], true);
          }
          count++;
        } catch (_) {}
        onProgress(i + 1, total > 1 ? total : 0);
      }
    });
    if (!mounted) return;
    showToast(context, '已重命名 $count 项');
    _exitSelect();
    _load();
  }

  Future<void> _batchConvert(List<FileEntry> entries) async {
    final convertible = entries
        .where(
          (e) => !e.isDirectory && ConversionService.targetsFor(e).isNotEmpty,
        )
        .toList();
    if (convertible.isEmpty) {
      showToast(context, '所选文件不支持格式转换');
      return;
    }
    var targets = ConversionService.targetsFor(convertible.first).toSet();
    for (final e in convertible.skip(1)) {
      targets = targets.intersection(ConversionService.targetsFor(e).toSet());
    }
    if (targets.isEmpty) {
      showToast(context, '所选文件类型不一致，没有共同目标格式');
      return;
    }
    final first = convertible.first;
    final isMedia =
        FileTypes.isVideo(first.extension) ||
        FileTypes.isAudio(first.extension);
    final selection = await showConvertDialog(
      context,
      first,
      targets.toList(),
      isMedia: isMedia,
    );
    if (selection == null || !mounted) return;
    var count = 0;
    await runWithProgress('正在批量转换', (onProgress) async {
      final total = convertible.length;
      onProgress(0, total > 1 ? total : 0);
      for (var i = 0; i < total; i++) {
        try {
          await ConversionService.convert(
            convertible[i].path,
            selection.target,
            lossless: selection.lossless,
          );
          count++;
        } catch (_) {}
        onProgress(i + 1, total > 1 ? total : 0);
      }
    });
    if (!mounted) return;
    showToast(context, '已转换 $count 项');
    _exitSelect();
    _load();
  }

  Future<void> _batchExtract(List<FileEntry> entries) async {
    final targets = entries
        .where((e) => !e.isDirectory && FileService.isExtractable(e.extension))
        .toList();
    if (targets.isEmpty) return;
    var count = 0;
    await runWithProgress('正在批量解压', (onProgress) async {
      final total = targets.length;
      onProgress(0, total > 1 ? total : 0);
      for (var i = 0; i < total; i++) {
        try {
          await FileService.extractArchive(targets[i].path, _currentPath);
          count++;
        } catch (_) {}
        onProgress(i + 1, total > 1 ? total : 0);
      }
    });
    if (!mounted) return;
    showToast(context, '已解压 $count 个压缩包');
    _exitSelect();
    _load();
  }

  Future<void> _createArchive(List<FileEntry> entries) async {
    if (entries.isEmpty) return;
    final result = await showArchiveCreateDialog(context);
    if (result == null || !mounted) return;
    try {
      final dest = await runWithProgress<String>('正在创建压缩包', (onProgress) async {
        onProgress(0, 0);
        return FileService.createArchive(
          entries.map((e) => e.path).toList(),
          _currentPath,
          result.name,
          result.format,
        );
      });
      if (!mounted) return;
      showToast(context, '已创建 ${p.basename(dest)}');
      _exitSelect();
      _load();
    } catch (e) {
      if (mounted) showToast(context, '创建失败：$e');
    }
  }

  Widget _menuItem(
    BuildContext context,
    IconData icon,
    String label,
    VoidCallback? onTap, {
    Color? color,
    Color? iconColor,
    bool selected = false,
  }) {
    return GlassMenuItem(
      icon: icon,
      label: label,
      onTap: onTap,
      color: color,
      iconColor: iconColor,
      selected: selected,
    );
  }

  Widget _menuHeader(BuildContext context, String label) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 3),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }

  Future<void> _handleCreateAction(String v) async {
    switch (v) {
      case 'photos':
      case 'files':
      case 'folder_import':
        await _runImport(v);
        return;
    }
    final isFolder = v == 'folder';
    final name = await showInputDialog(
      context,
      title: isFolder ? '新建文件夹' : '新建文件',
      hint: isFolder ? '文件夹名称' : '文件名称',
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    try {
      if (isFolder) {
        await FileService.createFolder(_currentPath, name.trim());
      } else {
        await FileService.createFile(_currentPath, name.trim());
      }
      if (!mounted) return;
      showToast(context, '已创建');
      _load();
    } catch (err) {
      if (mounted) showToast(context, '创建失败：$err');
    }
  }

  Future<void> _convertEntry(FileEntry e) async {
    final targets = ConversionService.targetsFor(e);
    if (targets.isEmpty) {
      showToast(context, '该文件类型暂不支持格式转换');
      return;
    }
    final isMedia =
        FileTypes.isVideo(e.extension) || FileTypes.isAudio(e.extension);
    final selection = await showConvertDialog(
      context,
      e,
      targets,
      isMedia: isMedia,
    );
    if (selection == null || !mounted) return;
    try {
      final dest = await runWithProgress<String>(
        '正在转换格式',
        (onProgress) => ConversionService.convert(
          e.path,
          selection.target,
          lossless: selection.lossless,
          onProgress: onProgress,
        ),
      );
      if (!mounted) return;
      showToast(context, '已生成 ${p.basename(dest)}');
      _load();
    } catch (err) {
      if (mounted) showToast(context, '转换失败：$err');
    }
  }

  Future<void> _renameEntry(FileEntry e) async {
    final name = await showInputDialog(context, title: '重命名', initial: e.name);
    if (name == null || name.trim().isEmpty || name == e.name || !mounted) {
      return;
    }
    try {
      final newPath = await FileService.rename(e.path, name.trim());
      if (_state.isFavorite(e.path)) {
        _state.toggleFavorite(e.path); // 移除旧路径
        _state.toggleFavorite(newPath); // 收藏新路径
      }
      if (!mounted) return;
      showToast(context, '已重命名');
      _load();
    } catch (err) {
      if (mounted) showToast(context, '重命名失败：$err');
    }
  }

  Future<void> _extractEntry(FileEntry e) async {
    try {
      final count = await runWithProgress<int>('正在解压', (onProgress) async {
        onProgress(0, 0);
        return FileService.extractArchive(e.path, _currentPath);
      });
      if (!mounted) return;
      showToast(context, '已解压 $count 个文件');
      _load();
    } catch (err) {
      if (mounted) showToast(context, '解压失败：$err');
    }
  }

  /// 瀑布流：进入独立页面按拼图布局展示当前目录全部条目
  Future<void> _openWaterfall() async {
    if (_entries.isEmpty) return;
    await Navigator.push<void>(
      context,
      glassPageRoute<void>(
        builder: (_) =>
            WaterfallPage(entries: List.of(_entries), title: _folderName),
      ),
    );
  }

  /// 导入：从相册 / 文件应用 / 文件夹拷入当前目录，带全局进度条
  Future<void> _runImport(String action) async {
    if (!mounted) return;
    final dest = _currentPath;
    try {
      final count = await runWithProgress<int>('正在导入', (onProgress) async {
        final service = ImportService();
        switch (action) {
          case 'photos':
            return service.importFromPhotos(
              context,
              dest,
              onProgress: onProgress,
            );
          case 'files':
            return service.importFromFiles(
              context,
              dest,
              onProgress: onProgress,
            );
          default:
            return service.importFolder(context, dest, onProgress: onProgress);
        }
      });
      if (!mounted) return;
      if (count > 0) {
        showToast(context, '已导入 $count 个文件到当前目录');
        _load();
      }
    } catch (e) {
      if (mounted) showToast(context, '导入失败：$e');
    }
  }

  void _showFileInfo(BuildContext context, FileEntry e) {
    showFileInfoDialog(context, e);
  }
}

/// 加号弹层菜单：新建文件夹 / 新建文件 + 导入（相册 / 文件 / 文件夹）
class _CreatePanel extends StatelessWidget {
  const _CreatePanel({required this.onSelected});

  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final mobile = Platform.isAndroid || Platform.isIOS;
    final items = <(String, IconData, String)>[
      ('folder', Icons.create_new_folder_outlined, '新建文件夹'),
      ('file', Icons.note_add_outlined, '新建文件'),
      if (mobile) ('photos', Icons.photo_outlined, '从相册导入'),
      ('files', Icons.file_copy_outlined, '导入文件'),
      ('folder_import', Icons.folder_copy_outlined, '导入文件夹'),
    ];
    return GlassMenuPanel(
      width: 190,
      children: [
        for (final (value, icon, label) in items)
          GlassMenuItem(
            icon: icon,
            label: label,
            onTap: () => onSelected(value),
          ),
      ],
    );
  }
}
