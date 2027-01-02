import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../state/app_state.dart';
import '../../core/file_service.dart';
import '../../state/models.dart';
import '../backdrop.dart';
import '../file_tiles.dart';
import '../operation_progress.dart';
import '../popups/file_dialogs.dart';
import '../popups/toast.dart';
import '../widgets.dart';

/// 复制 / 移动目标目录选择页：浏览目录，右上角粘贴后返回原页面
class PasteTargetPage extends StatefulWidget {
  const PasteTargetPage({
    super.key,
    required this.initialPath,
    this.actionLabel = '粘贴',
    this.onConfirm,
  });

  final String initialPath;
  final String actionLabel;
  final Future<int> Function(String dir)? onConfirm;

  @override
  State<PasteTargetPage> createState() => _PasteTargetPageState();
}

class _PasteTargetPageState extends State<PasteTargetPage> {
  final _stack = <String>[];
  final _scrollCtrl = ScrollController();
  List<FileEntry> _dirs = [];
  bool _loading = false;
  bool _pasting = false;
  String _error = '';
  String _loadedDir = '';

  AppState get _state => AppState.instance;
  String get _currentPath => _stack.isEmpty ? '' : _stack.last;

  @override
  void initState() {
    super.initState();
    final normalized = p.normalize(widget.initialPath);
    final crumbs = FileService.crumbs(normalized, locations: _state.locations);
    _stack.addAll(crumbs.isEmpty ? [normalized] : crumbs.map((c) => c.$2));
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _load({bool forceRefresh = false}) async {
    if (_stack.isEmpty) return;
    final dir = _currentPath;
    setState(() {
      _loading = true;
      _error = '';
      if (_loadedDir != dir) {
        _loadedDir = dir;
        _dirs = [];
      }
    });
    try {
      final settings = _state.settings;
      final entries = await FileService.listDirectory(
        dir,
        showHidden: settings.showHidden,
        sortMode: settings.sortMode,
        sortReverse: settings.sortReverse,
        forceRefresh: forceRefresh,
      );
      if (!mounted || _currentPath != dir) return;
      setState(() {
        _dirs = entries.where((e) => e.isDirectory).toList();
        _loading = false;
      });
    } catch (e) {
      if (!mounted || _currentPath != dir) return;
      setState(() {
        _dirs = [];
        _error = e.toString();
        _loading = false;
      });
    }
  }

  void _openDir(String path) {
    _stack.add(path);
    _load();
  }

  void _goUp() {
    if (_stack.length <= 1) return;
    _stack.removeLast();
    _load();
  }

  Future<void> _paste() async {
    if (_pasting) return;
    var conflict = ConflictAction.rename;
    if (widget.onConfirm == null) {
      final conflicts = FileService.conflictsFor(
        FileService.clipboardPaths,
        _currentPath,
      );
      if (conflicts.isNotEmpty) {
        final choice = await showConflictDialog(context, conflicts);
        if (choice == null || !mounted) return;
        conflict = choice;
      }
    }
    setState(() => _pasting = true);
    try {
      final count = await runWithProgress<int>(
        widget.actionLabel == '粘贴' ? '正在粘贴' : '正在处理',
        (onProgress) async {
          final custom = widget.onConfirm;
          if (custom != null) {
            return custom(_currentPath);
          }
          return FileService.pasteInto(
            _currentPath,
            conflict: conflict,
            onProgress: onProgress,
          );
        },
      );
      if (!mounted) return;
      if (widget.onConfirm == null) FileService.clearClipboard();
      showToast(
        context,
        widget.onConfirm == null ? '已粘贴 $count 项' : '已完成 $count 项',
      );
      Navigator.pop(context, true);
    } catch (err) {
      if (!mounted) return;
      setState(() => _pasting = false);
      showToast(context, '${widget.actionLabel}失败：$err');
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = _state.settings;
    final viewMode = _state.viewModeFor(_currentPath);
    final topInset = glassTopInset(context);
    return PopScope(
      canPop: _stack.length <= 1,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _goUp();
      },
      child: AppBackground(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          extendBodyBehindAppBar: true,
          appBar: GlassAppBar(
            leading: [
              CompactIconButton(
                icon: Icons.close,
                tooltip: '取消',
                onPressed: () => Navigator.pop(context, false),
              ),
            ],
            actions: [
              if (_stack.length > 1)
                CompactIconButton(
                  icon: Icons.arrow_upward,
                  tooltip: '返回上一级',
                  onPressed: _goUp,
                ),
              GlassButton(
                label: widget.actionLabel,
                compact: true,
                framed: false,
                onPressed: _pasting ? null : _paste,
              ),
            ],
          ),
          body: Column(
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(16, topInset + 4, 16, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    FileService.displayPath(
                      _currentPath,
                      locations: AppState.instance.locations,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ),
              Expanded(child: _buildBody(context, settings, viewMode)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBody(
    BuildContext context,
    AppSettings settings,
    String viewMode,
  ) {
    if (_loading && _dirs.isEmpty) {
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
    if (_dirs.isEmpty) {
      return const Center(
        child: EmptyPlaceholder(
          icon: Icons.folder_open_outlined,
          text: '当前目录没有子文件夹，可直接点击右上角「粘贴」',
        ),
      );
    }
    return FileEntriesView(
      entries: _dirs,
      controller: _scrollCtrl,
      viewMode: viewMode,
      gridColumns: settings.gridColumns,
      borderless: settings.borderless,
      onTap: (e) => _openDir(e.path),
      onRefresh: () => _load(forceRefresh: true),
    );
  }
}
