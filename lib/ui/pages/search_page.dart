import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../core/app_state.dart';
import '../../core/file_service.dart';
import '../../core/file_types.dart';
import '../../core/models.dart';
import '../../core/native/native_core.dart';
import '../backdrop.dart';
import '../file_tiles.dart';
import '../widgets.dart';
import '../viewers/file_open.dart';

/// 文件搜索与筛选：支持普通关键字 / 正则表达式、类型筛选、当前目录或递归子目录
class SearchPage extends StatefulWidget {
  const SearchPage({super.key, required this.rootPath});

  final String rootPath;

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _queryCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  List<FileEntry> _results = [];
  bool _loading = false;
  bool _recursive = true;
  bool _regex = false;
  String _type = 'all';
  String _message = '输入文件名关键字开始搜索';
  String _regexError = '';
  int? _resultCount;
  int _searchSeq = 0;
  Timer? _debounce;

  static const _types = [
    ('all', '全部'),
    ('image', '图片'),
    ('video', '视频'),
    ('audio', '音频'),
    ('document', '文档'),
    ('text', '文本'),
    ('archive', '压缩包'),
    ('other', '其他'),
  ];

  @override
  void initState() {
    super.initState();
    _queryCtrl.addListener(_onQueryChanged);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _queryCtrl.removeListener(_onQueryChanged);
    _queryCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _onQueryChanged() {
    if (!mounted) return;
    setState(() {});
    _scheduleSearch();
  }

  void _scheduleSearch({bool immediate = false}) {
    _debounce?.cancel();
    if (immediate) {
      _runSearch();
    } else {
      _debounce = Timer(const Duration(milliseconds: 280), _runSearch);
    }
  }

  void _onFilterChanged(VoidCallback update) {
    setState(update);
    if (_queryCtrl.text.trim().isNotEmpty) _scheduleSearch(immediate: true);
  }

  Future<void> _runSearch() async {
    final query = _queryCtrl.text.trim();
    if (query.isEmpty) {
      _searchSeq++;
      setState(() {
        _results = [];
        _loading = false;
        _resultCount = null;
        _message = '输入文件名关键字开始搜索';
        _regexError = '';
      });
      return;
    }
    if (_regex) {
      try {
        RegExp(query, caseSensitive: false);
      } on FormatException catch (e) {
        _searchSeq++;
        setState(() {
          _results = [];
          _loading = false;
          _resultCount = null;
          _regexError = e.message;
          _message = '正则表达式无效';
        });
        return;
      }
    }
    final seq = ++_searchSeq;
    final showHidden = AppState.instance.settings.showHidden;
    final root = widget.rootPath;
    final type = _type;
    final recursive = _recursive;
    final isRegex = _regex;
    setState(() {
      _loading = true;
      _resultCount = null;
      _message = '';
      _regexError = '';
    });
    try {
      final raw = await _searchInIsolate(
        root,
        query,
        recursive,
        type,
        showHidden,
        isRegex,
      );
      if (!mounted || seq != _searchSeq) return;
      final entries = raw.map(FileEntry.fromMap).toList();
      final settings = AppState.instance.settings;
      entries.sort((a, b) {
        if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
        return FileService.compareEntries(
          a,
          b,
          settings.sortMode,
          reverse: settings.sortReverse,
        );
      });
      setState(() {
        _results = entries;
        _loading = false;
        _resultCount = entries.length;
        if (entries.isEmpty) _message = '没有找到匹配的文件';
      });
    } catch (e) {
      if (!mounted || seq != _searchSeq) return;
      setState(() {
        _loading = false;
        _results = [];
        _resultCount = null;
        if (e is FormatException) {
          _regexError = e.message;
          _message = '正则表达式无效';
        } else {
          _regexError = '';
          _message = '搜索失败：${_briefError(e)}';
        }
      });
    }
  }

  void _clearQuery() {
    _queryCtrl.clear();
    _scheduleSearch(immediate: true);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final topInset = glassTopInset(context);
    final settings = AppState.instance.settings;
    final scopeLabel = FileService.displayPath(
      widget.rootPath,
      locations: AppState.instance.locations,
    );
    return AppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        extendBodyBehindAppBar: true,
        appBar: GlassAppBar(
          leading: [
            CompactIconButton(
              icon: Icons.arrow_back,
              tooltip: '返回',
              onPressed: () => Navigator.pop(context),
            ),
          ],
        ),
        body: SafeArea(
          top: false,
          child: Column(
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(12, topInset + 8, 12, 0),
                child: GlassSurface(
                  shape: GlassShape.pill,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Row(
                    children: [
                      const SizedBox(width: 6),
                      Icon(
                        Icons.search,
                        size: 18,
                        color: scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _queryCtrl,
                          autofocus: true,
                          textInputAction: TextInputAction.search,
                          onSubmitted: (_) => _scheduleSearch(immediate: true),
                          style: const TextStyle(fontSize: 14),
                          decoration: InputDecoration(
                            hintText: _regex ? '输入正则表达式…' : '搜索文件名…',
                            border: InputBorder.none,
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              vertical: 10,
                            ),
                          ),
                        ),
                      ),
                      if (_queryCtrl.text.isNotEmpty)
                        CompactIconButton(
                          icon: Icons.close,
                          tooltip: '清除',
                          overlay: false,
                          onPressed: _clearQuery,
                        ),
                      CompactIconButton(
                        icon: Icons.arrow_forward,
                        tooltip: '搜索',
                        overlay: false,
                        onPressed: () => _scheduleSearch(immediate: true),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 38,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      for (var i = 0; i < _types.length; i++) ...[
                        if (i > 0) const SizedBox(width: 6),
                        GlassChip(
                          label: _types[i].$2,
                          selected: _type == _types[i].$1,
                          onTap: () =>
                              _onFilterChanged(() => _type = _types[i].$1),
                        ),
                      ],
                      Container(
                        width: 1,
                        height: 18,
                        margin: const EdgeInsets.symmetric(horizontal: 10),
                        color: scheme.outlineVariant,
                      ),
                      GlassChip(
                        label: '含子目录',
                        icon: Icons.layers_outlined,
                        selected: _recursive,
                        onTap: () =>
                            _onFilterChanged(() => _recursive = !_recursive),
                      ),
                      const SizedBox(width: 6),
                      GlassChip(
                        label: '正则匹配',
                        icon: Icons.code,
                        selected: _regex,
                        onTap: () => _onFilterChanged(() => _regex = !_regex),
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: Row(
                  children: [
                    Icon(
                      Icons.folder_outlined,
                      size: 14,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        '范围：$scopeLabel',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                    if (_resultCount != null) ...[
                      const SizedBox(width: 8),
                      Text(
                        '${_resultCount!} 项',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: scheme.primary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              SizedBox(
                height: 2,
                child: _loading
                    ? const LinearProgressIndicator(minHeight: 2)
                    : null,
              ),
              if (_regexError.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                  child: Row(
                    children: [
                      Icon(Icons.error_outline, size: 15, color: scheme.error),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '正则表达式错误：$_regexError',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 12, color: scheme.error),
                        ),
                      ),
                    ],
                  ),
                ),
              Expanded(child: _buildResults(context, settings)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildResults(BuildContext context, AppSettings settings) {
    if (_results.isEmpty) {
      if (_loading) {
        return const CenteredLoadingBox(label: '正在搜索…');
      }
      final isError = _message.contains('无效') || _message.contains('失败');
      return Center(
        child: EmptyPlaceholder(
          icon: isError ? Icons.error_outline : Icons.search,
          text: _message.isEmpty ? '输入关键字开始搜索' : _message,
        ),
      );
    }
    return FileEntriesView(
      entries: _results,
      controller: _scrollCtrl,
      viewMode: settings.viewMode,
      gridColumns: settings.gridColumns,
      borderless: settings.borderless,
      topPadding: 8,
      onTap: _open,
    );
  }

  Future<void> _open(FileEntry e) async {
    if (e.isDirectory) {
      Navigator.pop(context, e.path);
      return;
    }
    final changed = await FileOpenService.open(context, e);
    if (changed && mounted) _runSearch();
  }
}

Future<List<Map<String, dynamic>>> _searchInIsolate(
  String root,
  String query,
  bool recursive,
  String type,
  bool showHidden,
  bool isRegex,
) {
  return Isolate.run(
    () => _searchSync(root, query, recursive, type, showHidden, isRegex),
  );
}

String _briefError(Object e) {
  final lines = e.toString().split('\n');
  final first = lines.isEmpty ? '' : lines.first.trim();
  if (first.isEmpty) return '未知错误';
  return first.length > 120 ? '${first.substring(0, 120)}…' : first;
}

List<Map<String, dynamic>> _searchSync(
  String root,
  String query,
  bool recursive,
  String type,
  bool showHidden,
  bool isRegex,
) {
  final results = <Map<String, dynamic>>[];
  const maxResults = 500;
  final lowerQuery = query.toLowerCase();
  final pattern = isRegex ? RegExp(query, caseSensitive: false) : null;

  bool matches(FileEntry e) {
    if (query.isNotEmpty) {
      if (isRegex) {
        if (!pattern!.hasMatch(e.name)) return false;
      } else if (!e.name.toLowerCase().contains(lowerQuery)) {
        return false;
      }
    }
    if (type == 'all') return true;
    final kind = FileTypes.kindOfEntry(e.name, e.extension);
    if (type == 'other') return kind == null && !e.isDirectory;
    if (type == 'document') return kind == 'document' || kind == 'pdf';
    return kind == type;
  }

  // 功能核心层（Rust）：递归遍历，过滤在本层完成
  final nativeJson = NativeCore.search(root, showHidden: showHidden);
  if (nativeJson != null) {
    try {
      final raw = jsonDecode(nativeJson) as List;
      for (final e in raw) {
        if (results.length >= maxResults) break;
        final name = e['name'] as String;
        final ext = e['ext'] as String;
        final isDir = e['is_dir'] as bool;
        final entry = FileEntry(
          name: name,
          path: e['path'] as String,
          isDirectory: isDir,
          size: (e['size'] as num?)?.toInt() ?? 0,
          modified: DateTime.fromMillisecondsSinceEpoch(
            (e['mtime_ms'] as num?)?.toInt() ?? 0,
          ),
          isHidden: e['is_hidden'] as bool? ?? false,
          extension: ext,
        );
        if (!recursive && (e['depth'] as num? ?? 0).toInt() > 0) continue;
        if (matches(entry)) results.add(entry.toMap());
      }
      return results;
    } catch (_) {
      results.clear();
    }
  }

  void walk(Directory dir, int depth) {
    if (results.length >= maxResults) return;
    List<FileSystemEntity> entities;
    try {
      entities = dir.listSync(followLinks: false);
    } catch (_) {
      return;
    }
    for (final entity in entities) {
      if (results.length >= maxResults) return;
      final name = p.basename(entity.path);
      final hidden = name.startsWith('.');
      if (hidden && !showHidden) continue;
      try {
        final stat = entity.statSync();
        final isDir = entity is Directory;
        final entry = FileEntry(
          name: name,
          path: entity.path,
          isDirectory: isDir,
          size: isDir ? 0 : stat.size,
          modified: stat.modified,
          isHidden: hidden,
          extension: isDir ? '' : FileTypes.extensionOf(name),
        );
        if (matches(entry)) results.add(entry.toMap());
        if (isDir && recursive && depth < 12) walk(entity, depth + 1);
      } catch (_) {}
    }
  }

  walk(Directory(root), 0);
  return results;
}
