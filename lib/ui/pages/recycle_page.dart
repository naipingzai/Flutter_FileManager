import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../core/app_state.dart';
import '../../core/file_service.dart';
import '../../core/models.dart';
import '../../core/native/native_core.dart';
import '../file_tiles.dart';
import '../operation_progress.dart';
import '../page_nav.dart';
import '../popups/anchored_popup.dart';
import '../popups/toast.dart';
import '../popups/file_info_dialog.dart';
import '../viewers/file_open.dart';
import '../widgets.dart';

/// 回收站：删除的文件 / 目录先移入应用私有目录，可恢复或彻底删除
class RecyclePage extends StatefulWidget {
  const RecyclePage({super.key});

  @override
  State<RecyclePage> createState() => _RecyclePageState();
}

class _RecyclePageState extends State<RecyclePage> {
  final _scrollCtrl = ScrollController();
  final _actionPopup = AnchoredPopup();
  List<FileEntry> _entries = [];
  Map<String, ({String origin, DateTime deletedAt})> _meta = {};
  bool _loading = false;
  bool _selecting = false;
  final Set<String> _selected = {};
  int _loadSeq = 0;

  AppState get _state => AppState.instance;

  @override
  void initState() {
    super.initState();
    pageTopNotifier.addListener(_onTopRequest);
    trashChangedRequest.addListener(_onTrashChanged);
    _state.addListener(_onStateChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    pageTopNotifier.removeListener(_onTopRequest);
    trashChangedRequest.removeListener(_onTrashChanged);
    _state.removeListener(_onStateChanged);
    _actionPopup.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _onStateChanged() {
    if (mounted) setState(() {});
  }

  void _onTrashChanged() {
    if (trashChangedRequest.value > 0) {
      trashChangedRequest.value = 0;
      _load();
    }
  }

  void _onTopRequest() {
    if (pageTopNotifier.page == Dest.trash) {
      scrollControllerToTop(_scrollCtrl);
    }
  }

  Future<void> _load() async {
    final seq = ++_loadSeq;
    setState(() => _loading = true);
    try {
      final raw = await _scanTrashInIsolate(_state.trashRoot);
      if (!mounted || seq != _loadSeq) return;
      final entries = <FileEntry>[];
      final meta = <String, ({String origin, DateTime deletedAt})>{};
      for (final item in raw) {
        final entry = FileEntry.fromMap(
          (item['entry'] as Map).cast<String, dynamic>(),
        );
        entries.add(entry);
        meta[entry.path] = (
          origin: item['origin'] as String? ?? '',
          deletedAt: DateTime.fromMillisecondsSinceEpoch(
            item['deletedAt'] as int? ?? 0,
          ),
        );
      }
      setState(() {
        _entries = entries;
        _meta = meta;
        _loading = false;
        _selected.removeWhere((path) => !entries.any((e) => e.path == path));
        if (_selected.isEmpty) _selecting = false;
      });
    } catch (_) {
      if (!mounted || seq != _loadSeq) return;
      setState(() => _loading = false);
    }
  }

  List<FileEntry> _sortedEntries() {
    final mode = _state.settings.sortMode;
    final list = List.of(_entries);
    list.sort((a, b) {
      if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
      return FileService.compareEntries(
        a,
        b,
        mode,
        reverse: _state.settings.sortReverse,
      );
    });
    return list;
  }

  Future<void> _restore(FileEntry entry) async {
    final origin = _meta[entry.path]?.origin ?? '';
    try {
      final dest = await runWithProgress('正在恢复', (onProgress) async {
        onProgress(0, 0);
        return FileService.restoreFromTrash(entry.path);
      });
      if (!mounted) return;
      showToast(context, '已恢复到 ${p.dirname(dest)}');
      _load();
    } catch (err) {
      if (!mounted) return;
      showToast(
        context,
        '恢复失败：$err${origin.isNotEmpty ? '（原位置 $origin）' : ''}',
      );
    }
  }

  Future<void> _purge(FileEntry entry) async {
    final ok = await showConfirmDialog(
      context,
      title: '彻底删除',
      content: '「${entry.name}」将永久删除，无法恢复。',
      confirmLabel: '彻底删除',
      destructive: true,
    );
    if (ok != true || !mounted) return;
    try {
      await runWithProgress('正在彻底删除', (onProgress) async {
        onProgress(0, 0);
        await FileService.delete(entry.path);
        await _deleteMeta(entry.path);
        onProgress(1, 1);
      });
      if (!mounted) return;
      showToast(context, '已彻底删除');
      _load();
    } catch (err) {
      if (mounted) showToast(context, '删除失败：$err');
    }
  }

  Future<void> _restoreSelected() async {
    final targets = _entries.where((e) => _selected.contains(e.path)).toList();
    if (targets.isEmpty) return;
    var count = 0;
    await runWithProgress('正在批量恢复', (onProgress) async {
      final total = targets.length;
      onProgress(0, total > 1 ? total : 0);
      for (var i = 0; i < total; i++) {
        try {
          await FileService.restoreFromTrash(targets[i].path);
          count++;
        } catch (_) {}
        onProgress(i + 1, total > 1 ? total : 0);
      }
    });
    if (!mounted) return;
    showToast(context, '已恢复 $count 项');
    _exitSelect();
    _load();
  }

  Future<void> _purgeSelected() async {
    final targets = _entries.where((e) => _selected.contains(e.path)).toList();
    if (targets.isEmpty) return;
    final ok = await showConfirmDialog(
      context,
      title: '彻底删除',
      content: '选中的 ${targets.length} 项将永久删除，无法恢复。',
      confirmLabel: '彻底删除',
      destructive: true,
    );
    if (ok != true || !mounted) return;
    await runWithProgress('正在彻底删除', (onProgress) async {
      final total = targets.length;
      onProgress(0, total > 1 ? total : 0);
      for (var i = 0; i < total; i++) {
        try {
          await FileService.delete(targets[i].path);
          await _deleteMeta(targets[i].path);
        } catch (_) {}
        onProgress(i + 1, total > 1 ? total : 0);
      }
    });
    if (!mounted) return;
    showToast(context, '已彻底删除 ${targets.length} 项');
    _exitSelect();
    _load();
  }

  Future<void> _empty() async {
    if (_entries.isEmpty) return;
    final ok = await showConfirmDialog(
      context,
      title: '清空回收站',
      content: '共 ${_entries.length} 项将被永久删除，无法恢复。',
      confirmLabel: '清空',
      destructive: true,
    );
    if (ok != true || !mounted) return;
    final items = List.of(_entries);
    await runWithProgress('正在清空回收站', (onProgress) async {
      final total = items.length;
      onProgress(0, total > 1 ? total : 0);
      for (var i = 0; i < total; i++) {
        try {
          await FileService.delete(items[i].path);
          await _deleteMeta(items[i].path);
        } catch (_) {}
        onProgress(i + 1, total > 1 ? total : 0);
      }
    });
    if (!mounted) return;
    showToast(context, '回收站已清空');
    _load();
  }

  void _showActions(FileEntry entry, {BuildContext? anchorContext}) {
    final scheme = Theme.of(context).colorScheme;
    final panel = GlassMenuPanel(
      width: 200,
      children: [
        GlassMenuItem(
          icon: Icons.restore_from_trash_outlined,
          label: '恢复',
          onTap: () {
            _actionPopup.close();
            _restore(entry);
          },
        ),
        GlassMenuItem(
          icon: Icons.delete_forever_outlined,
          label: '彻底删除',
          color: scheme.error,
          onTap: () {
            _actionPopup.close();
            _purge(entry);
          },
        ),
      ],
    );
    if (anchorContext != null) {
      _actionPopup.toggle(
        context,
        anchorContext: anchorContext,
        panelBuilder: (_) => panel,
      );
    } else {
      _actionPopup.toggle(context, centered: true, panelBuilder: (_) => panel);
    }
  }

  void _openSelectionMenu(BuildContext anchorContext) {
    final scheme = Theme.of(context).colorScheme;
    final panel = GlassMenuPanel(
      width: 210,
      children: [
        GlassMenuItem(
          icon: Icons.restore_from_trash_outlined,
          label: '批量恢复',
          onTap: () {
            _actionPopup.close();
            _restoreSelected();
          },
        ),
        GlassMenuItem(
          icon: Icons.delete_forever_outlined,
          label: '批量彻底删除',
          color: scheme.error,
          onTap: () {
            _actionPopup.close();
            _purgeSelected();
          },
        ),
      ],
    );
    _actionPopup.toggle(
      context,
      anchorContext: anchorContext,
      panelBuilder: (_) => panel,
    );
  }

  void _enterSelect(FileEntry entry) {
    if (_selecting) {
      _toggleSelect(entry.path);
      return;
    }
    setState(() {
      _selecting = true;
      _selected
        ..clear()
        ..add(entry.path);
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
      _selected
        ..clear()
        ..addAll(_entries.map((e) => e.path));
    });
  }

  Future<void> _onTap(FileEntry entry) async {
    if (_selecting) {
      _toggleSelect(entry.path);
      return;
    }
    if (entry.isDirectory) {
      showFileInfoDialog(context, entry);
      return;
    }
    final changed = await FileOpenService.open(context, entry);
    if (changed && mounted) _load();
  }

  String _subtitleOf(FileEntry entry) {
    final meta = _meta[entry.path];
    return meta == null
        ? '删除于未知时间'
        : '原位置 ${meta.origin} · ${FileService.formatDate(meta.deletedAt)}';
  }

  Future<void> _deleteMeta(String path) async {
    try {
      final metaFile = File('$path.__meta');
      if (await metaFile.exists()) await metaFile.delete();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final settings = _state.settings;
    final entries = _sortedEntries();
    final listTop = glassTopInset(context) + 8;
    return Scaffold(
      backgroundColor: Colors.transparent,
      extendBodyBehindAppBar: true,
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
            : const [],
        actions: _selecting
            ? [
                CompactIconButton(
                  icon: Icons.select_all,
                  tooltip: '全选',
                  onPressed: _selectAll,
                ),
                Builder(
                  builder: (anchor) => CompactIconButton(
                    icon: Icons.more_vert,
                    tooltip: '更多操作',
                    onPressed: _selected.isEmpty
                        ? null
                        : () => _openSelectionMenu(anchor),
                  ),
                ),
              ]
            : [
                if (_entries.isNotEmpty)
                  GlassButton(
                    label: '清空',
                    compact: true,
                    framed: false,
                    accent: scheme.error,
                    onPressed: _empty,
                  ),
              ],
      ),
      body: _loading
          ? const CenteredLoadingBox(label: '正在读取回收站…')
          : entries.isEmpty
          ? ListView(
              padding: EdgeInsets.only(top: glassTopInset(context)),
              children: const [SizedBox(height: 180)],
            )
          : FileEntriesView(
              entries: entries,
              controller: _scrollCtrl,
              viewMode: settings.viewMode,
              gridColumns: settings.gridColumns,
              borderless: settings.borderless,
              topPadding: listTop,
              selected: _selected,
              selecting: _selecting,
              subtitleOf: _subtitleOf,
              onMore: (e, anchor) => _showActions(e, anchorContext: anchor),
              onTap: _onTap,
              onLongPress: _enterSelect,
              onRefresh: _load,
            ),
    );
  }
}

List<Map<String, dynamic>> _scanTrashSync(String trashRoot) {
  final out = <Map<String, dynamic>>[];
  final root = Directory(trashRoot);
  if (!root.existsSync()) return out;
  for (final entity in root.listSync(followLinks: false)) {
    if (p.basename(entity.path).endsWith('.__meta')) continue;
    final meta = FileService.trashMeta(entity.path);
    if (meta == null) continue;
    final entry = FileService.entryOf(entity.path);
    if (entry == null) continue;
    out.add({
      'entry': entry.toMap(),
      'origin': meta.origin,
      'deletedAt': meta.deletedAt.millisecondsSinceEpoch,
    });
  }
  return out;
}

Future<List<Map<String, dynamic>>> _scanTrashInIsolate(String trashRoot) async {
  // 功能核心层（Rust）优先：条目格式与 FileEntry.toMap 对齐
  final nativeJson = NativeCore.scanTrash(trashRoot);
  if (nativeJson != null) {
    try {
      final raw = jsonDecode(nativeJson) as List;
      return raw
          .map((e) => {
                'entry': {
                  'name': e['name'],
                  'path': e['path'],
                  'isDirectory': e['is_dir'],
                  'size': e['size'],
                  'modified': e['mtime_ms'],
                  'isHidden': false,
                  'extension': '',
                },
                'origin': e['origin'],
                'deletedAt': e['deleted_at_ms'],
              })
          .toList();
    } catch (_) {}
  }
  return Isolate.run(() => _scanTrashSync(trashRoot));
}
