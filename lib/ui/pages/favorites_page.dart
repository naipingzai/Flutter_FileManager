import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../core/app_state.dart';
import '../../core/file_service.dart';
import '../../core/models.dart';
import '../file_tiles.dart';
import '../page_nav.dart';
import '../popups/anchored_popup.dart';
import '../popups/toast.dart';
import '../theme.dart';
import '../viewers/file_open.dart';
import '../widgets.dart';

/// 收藏页：收藏的目录（点击跳浏览页）与文件（点击应用内打开）
class FavoritesPage extends StatefulWidget {
  const FavoritesPage({super.key, required this.onOpenBrowse});

  final ValueChanged<String> onOpenBrowse;

  @override
  State<FavoritesPage> createState() => _FavoritesPageState();
}

class _FavoritesPageState extends State<FavoritesPage> {
  final _scrollCtrl = ScrollController();
  final _removePopup = AnchoredPopup();
  List<FileEntry> _entries = [];
  Set<String> _missing = {};
  List<String> _lastFavorites = const [];
  bool _loading = true;
  int _loadSeq = 0;

  AppState get _state => AppState.instance;

  @override
  void initState() {
    super.initState();
    pageTopNotifier.addListener(_onTopRequest);
    _state.addListener(_onStateChanged);
    _loadEntries();
  }

  @override
  void dispose() {
    pageTopNotifier.removeListener(_onTopRequest);
    _state.removeListener(_onStateChanged);
    _removePopup.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _onTopRequest() {
    if (pageTopNotifier.page == Dest.favorites) {
      scrollControllerToTop(_scrollCtrl);
    }
  }

  void _onStateChanged() {
    if (!mounted) return;
    final favorites = _state.favorites;
    var changed = favorites.length != _lastFavorites.length;
    if (!changed) {
      for (var i = 0; i < favorites.length; i++) {
        if (favorites[i] != _lastFavorites[i]) {
          changed = true;
          break;
        }
      }
    }
    if (changed) {
      _loadEntries();
    } else {
      setState(() {});
    }
  }

  Future<void> _loadEntries() async {
    final seq = ++_loadSeq;
    final favorites = List<String>.of(_state.favorites);
    _lastFavorites = favorites;
    if (!_loading) setState(() => _loading = true);
    try {
      final raw = favorites.isEmpty
          ? const <Map<String, dynamic>>[]
          : await _resolveFavorites(favorites);
      if (!mounted || seq != _loadSeq) return;
      final entries = <FileEntry>[];
      final missing = <String>{};
      for (final item in raw) {
        final path = item['path'] as String;
        if (item['missing'] == true) {
          missing.add(path);
          entries.add(_missingEntry(path));
        } else {
          entries.add(
            FileEntry.fromMap((item['entry'] as Map).cast<String, dynamic>()),
          );
        }
      }
      setState(() {
        _entries = entries;
        _missing = missing;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || seq != _loadSeq) return;
      setState(() => _loading = false);
    }
  }

  void _remove(String path) {
    _state.toggleFavorite(path);
    showToast(context, '已取消收藏');
  }

  Future<void> _confirmRemove(FileEntry e) async {
    final ok = await showConfirmDialog(
      context,
      title: '取消收藏',
      content: '将「${e.name}」从收藏中移除？',
      confirmLabel: '移除',
      destructive: true,
    );
    if (ok != true || !mounted) return;
    _remove(e.path);
  }

  void _openEntryMenu(FileEntry e, BuildContext anchorContext) {
    _removePopup.toggle(
      context,
      anchorContext: anchorContext,
      panelBuilder: (_) => GlassMenuPanel(
        width: 190,
        children: [
          GlassMenuItem(
            icon: Icons.star_border,
            label: '取消收藏',
            iconColor: AppColors.favorite,
            onTap: () {
              _removePopup.close();
              _remove(e.path);
            },
          ),
        ],
      ),
    );
  }

  Future<void> _cleanMissing() async {
    if (_missing.isEmpty) return;
    final ok = await showConfirmDialog(
      context,
      title: '清理失效收藏',
      content: '将移除 ${_missing.length} 个路径已不存在的收藏，无法恢复。',
      confirmLabel: '清理',
      destructive: true,
    );
    if (ok != true || !mounted) return;
    for (final path in _missing) {
      await _state.toggleFavorite(path);
    }
    showToast(context, '已清理失效收藏 ${_missing.length} 项');
  }

  Future<void> _open(FileEntry e, bool exists) async {
    if (!exists) {
      showToast(context, '文件不存在或无法访问');
      return;
    }
    if (e.isDirectory) {
      widget.onOpenBrowse(e.path);
      return;
    }
    final changed = await FileOpenService.open(context, e);
    if (changed && mounted) setState(() {});
  }

  FileEntry _missingEntry(String path) {
    final name = p.basename(path);
    return FileEntry(
      name: name,
      path: path,
      isDirectory: false,
      size: 0,
      modified: DateTime.fromMillisecondsSinceEpoch(0),
      isHidden: name.startsWith('.'),
      extension: p.extension(name).replaceFirst('.', '').toLowerCase(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final favorites = _state.favorites;
    final listTop = glassTopInset(context) + 8;
    final settings = _state.settings;
    return Scaffold(
      backgroundColor: Colors.transparent,
      extendBodyBehindAppBar: true,
      appBar: GlassAppBar(
        actions: [
          if (_missing.isNotEmpty)
            GlassButton(
              icon: Icons.cleaning_services_outlined,
              label: '清理失效',
              compact: true,
              framed: false,
              onPressed: _cleanMissing,
            ),
        ],
      ),
      body: favorites.isEmpty
          ? ListView(
              padding: EdgeInsets.only(top: glassTopInset(context)),
              children: const [
                SizedBox(height: 180),
                EmptyPlaceholder(
                  icon: Icons.star_border,
                  text: '在浏览列表中点星标即可收藏',
                ),
              ],
            )
          : _loading
          ? const CenteredLoadingBox(label: '正在加载收藏…')
          : FileEntriesView(
              entries: _entries,
              controller: _scrollCtrl,
              viewMode: settings.viewMode,
              gridColumns: settings.gridColumns,
              borderless: settings.borderless,
              topPadding: listTop,
              onTap: (e) => _open(e, !_missing.contains(e.path)),
              onMore: _openEntryMenu,
              onLongPress: _confirmRemove,
              subtitleOf: (e) => _missing.contains(e.path) ? '路径已不存在' : null,
              isDimmedOf: (e) => _missing.contains(e.path),
            ),
    );
  }
}

List<Map<String, dynamic>> _resolveFavoritesSync(List<String> paths) {
  final out = <Map<String, dynamic>>[];
  for (final path in paths) {
    final entry = FileService.entryOf(path);
    if (entry == null) {
      out.add({'path': path, 'missing': true});
    } else {
      out.add({'path': path, 'missing': false, 'entry': entry.toMap()});
    }
  }
  return out;
}

Future<List<Map<String, dynamic>>> _resolveFavorites(List<String> paths) {
  return Isolate.run(() => _resolveFavoritesSync(paths));
}
