import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../core/app_state.dart';
import '../../core/file_service.dart';
import '../../core/operation_history.dart';
import '../../core/task_center.dart';
import '../../core/native/native_core.dart';
import '../backdrop.dart';
import '../operation_progress.dart';
import '../popups/toast.dart';
import '../theme.dart';
import '../widgets.dart';

/// 后台任务中心
class TaskCenterPage extends StatelessWidget {
  const TaskCenterPage({super.key});

  @override
  Widget build(BuildContext context) {
    final center = TaskCenter.instance;
    final listTop = glassTopInset(context) + 8;
    return AppBackground(
      child: Scaffold(
        extendBodyBehindAppBar: true,
        appBar: GlassAppBar(
          leading: [
            CompactIconButton(
              icon: Icons.arrow_back,
              tooltip: '返回',
              onPressed: () => Navigator.pop(context),
            ),
          ],
          actions: [
            CompactIconButton(
              icon: Icons.clear_all,
              tooltip: '清除已完成任务',
              onPressed: center.clearFinished,
            ),
          ],
        ),
        body: AnimatedBuilder(
          animation: center,
          builder: (context, _) {
            if (center.tasks.isEmpty) {
              return const Center(
                child: EmptyPlaceholder(icon: Icons.task_alt, text: '暂无任务'),
              );
            }
            return ListView.separated(
              padding: EdgeInsets.fromLTRB(16, listTop, 16, 20.0),
              itemCount: center.tasks.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (context, i) {
                final task = center.tasks[i];
                final running = task.state == TaskState.running;
                final label = switch (task.state) {
                  TaskState.running => '进行中',
                  TaskState.done => '已完成',
                  TaskState.failed => '失败',
                };
                return CardBox(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            running
                                ? Icons.hourglass_top
                                : task.state == TaskState.done
                                ? Icons.check_circle_outline
                                : Icons.error_outline,
                            size: 16,
                            color: running
                                ? Theme.of(context).colorScheme.primary
                                : task.state == TaskState.done
                                ? AppColors.success
                                : Theme.of(context).colorScheme.error,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              task.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 13),
                            ),
                          ),
                          Text(
                            label,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                      if (running) ...[
                        const SizedBox(height: 8),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(kRadiusMedia),
                          child: LinearProgressIndicator(
                            value: task.progress,
                            minHeight: 4,
                          ),
                        ),
                      ],
                    ],
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}

/// 操作历史与撤销
class HistoryPage extends StatelessWidget {
  const HistoryPage({super.key});

  @override
  Widget build(BuildContext context) {
    final history = OperationHistory.instance;
    final listTop = glassTopInset(context) + 8;
    return AppBackground(
      child: Scaffold(
        extendBodyBehindAppBar: true,
        appBar: GlassAppBar(
          leading: [
            CompactIconButton(
              icon: Icons.arrow_back,
              tooltip: '返回',
              onPressed: () => Navigator.pop(context),
            ),
          ],
          actions: [
            CompactIconButton(
              icon: Icons.delete_sweep_outlined,
              tooltip: '清空记录',
              onPressed: () async {
                final ok = await showConfirmDialog(
                  context,
                  title: '清空记录',
                  content: '确定清空全部操作历史？',
                  confirmLabel: '清空',
                  destructive: true,
                );
                if (ok) await history.clear();
              },
            ),
          ],
        ),
        body: AnimatedBuilder(
          animation: history,
          builder: (context, _) {
            final items = history.actions.reversed.toList();
            if (items.isEmpty) {
              return const Center(
                child: EmptyPlaceholder(icon: Icons.history, text: '暂无操作记录'),
              );
            }
            return ListView.separated(
              padding: EdgeInsets.fromLTRB(16, listTop, 16, 20.0),
              itemCount: items.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (context, i) {
                final action = items[i];
                final realIndex = history.actions.length - 1 - i;
                return CardBox(
                  padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              action.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 13),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              FileService.formatDate(action.time),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      GlassButton(
                        label: '撤销',
                        compact: true,
                        framed: false,
                        onPressed: () async {
                          try {
                            final msg = await FileService.undoAction(action);
                            await history.removeAt(realIndex);
                            if (context.mounted) showToast(context, msg);
                          } catch (e) {
                            if (context.mounted) showToast(context, '撤销失败：$e');
                          }
                        },
                      ),
                    ],
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }
}

/// 清理工具：空文件 / 空目录 / 缓存 / 回收站
class CleanupPage extends StatefulWidget {
  const CleanupPage({super.key, required this.rootPath});

  final String rootPath;

  @override
  State<CleanupPage> createState() => _CleanupPageState();
}

class _CleanupPageState extends State<CleanupPage> {
  List<String> _emptyFiles = [];
  List<String> _emptyDirs = [];
  List<String> _thumbsFiles = [];
  List<String> _trashItems = [];
  int _thumbsSize = 0;
  int _trashSize = 0;
  bool _scanning = false;
  bool _scanned = false;

  Future<void> _scan() async {
    if (_scanning) return;
    setState(() => _scanning = true);
    try {
      final rootPath = widget.rootPath;
      final appDataRoot = AppState.instance.appDataRoot;
      final trashRoot = AppState.instance.trashRoot;
      final result = await runWithBusy(
        '正在扫描',
        () => _cleanupScanInIsolate(rootPath, appDataRoot, trashRoot),
      );
      if (!mounted) return;
      setState(() {
        _emptyFiles = (result['emptyFiles'] as List).cast<String>();
        _emptyDirs = (result['emptyDirs'] as List).cast<String>();
        _thumbsFiles = (result['thumbsFiles'] as List).cast<String>();
        _trashItems = (result['trashItems'] as List).cast<String>();
        _thumbsSize = result['thumbsSize'] as int? ?? 0;
        _trashSize = result['trashSize'] as int? ?? 0;
        _scanned = true;
        _scanning = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _scanning = false);
      showToast(context, '扫描失败：${_briefError(e)}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final listTop = glassTopInset(context) + 8;
    return AppBackground(
      child: Scaffold(
        extendBodyBehindAppBar: true,
        appBar: GlassAppBar(
          leading: [
            CompactIconButton(
              icon: Icons.arrow_back,
              tooltip: '返回',
              onPressed: () => Navigator.pop(context),
            ),
          ],
          actions: [
            CompactIconButton(
              icon: Icons.refresh,
              tooltip: _scanning ? '正在扫描' : (_scanned ? '重新扫描' : '开始扫描'),
              onPressed: _scanning ? null : _scan,
            ),
          ],
        ),
        body: ListView(
          padding: EdgeInsets.fromLTRB(16, listTop, 16, 20.0),
          children: [
            if (!_scanned && !_scanning)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: GlassButton(
                  icon: Icons.search,
                  label: '开始扫描',
                  expand: true,
                  onPressed: _scan,
                ),
              ),
            if (_scanning)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: CardBox(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  child: Row(
                    children: const [
                      SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      SizedBox(width: 10),
                      Text('正在扫描当前目录与应用数据…', style: TextStyle(fontSize: 13)),
                    ],
                  ),
                ),
              ),
            _item(
              context,
              icon: Icons.delete_outline,
              title: '回收站占用',
              subtitle: _scanning
                  ? '扫描中…'
                  : (_scanned ? FileService.formatSize(_trashSize) : '未扫描'),
              onView: _scanned ? () => _showList('回收站内容', _trashItems) : null,
            ),
            const SizedBox(height: 10),
            _item(
              context,
              icon: Icons.cached,
              title: '缩略图缓存',
              subtitle: _scanning
                  ? '扫描中…'
                  : (_scanned ? FileService.formatSize(_thumbsSize) : '未扫描'),
              onView: _scanned
                  ? () => _showList('缩略图缓存文件', _thumbsFiles)
                  : null,
              actionLabel: _scanned ? '清空缓存' : null,
              onAction: _clearCache,
            ),
            const SizedBox(height: 10),
            _item(
              context,
              icon: Icons.insert_drive_file_outlined,
              title: '空文件',
              subtitle: _scanning
                  ? '扫描中…'
                  : (_scanned ? '${_emptyFiles.length} 个' : '未扫描'),
              onView: _scanned ? () => _showList('空文件列表', _emptyFiles) : null,
              actionLabel: _scanned && _emptyFiles.isNotEmpty ? '清理' : null,
              onAction: () => _cleanFiles(),
            ),
            const SizedBox(height: 10),
            _item(
              context,
              icon: Icons.folder_delete_outlined,
              title: '空文件夹',
              subtitle: _scanning
                  ? '扫描中…'
                  : (_scanned ? '${_emptyDirs.length} 个' : '未扫描'),
              onView: _scanned ? () => _showList('空文件夹列表', _emptyDirs) : null,
              actionLabel: _scanned && _emptyDirs.isNotEmpty ? '清理' : null,
              onAction: () => _cleanDirs(),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showList(String title, List<String> paths) async {
    await showGlassDialog<void>(
      context,
      builder: (context) => GlassDialogFrame(
        title: '$title（${paths.length}）',
        content: paths.isEmpty
            ? const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Center(child: Text('暂无内容')),
              )
            : ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 360),
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (var i = 0; i < paths.length; i++) ...[
                        if (i > 0)
                          Divider(
                            height: 1,
                            color: Theme.of(context).dividerColor,
                          ),
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 7),
                          child: SelectableText(
                            FileService.displayPath(
                              paths[i],
                              locations: AppState.instance.locations,
                            ),
                            style: const TextStyle(
                              fontSize: 12,
                              fontFamily: 'monospace',
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
        actions: GlassButton(
          label: '关闭',
          expand: true,
          onPressed: () => Navigator.pop(context),
        ),
      ),
    );
  }

  Future<void> _showRemoved(String title, List<String> paths) async {
    if (paths.isEmpty || !mounted) return;
    await showGlassDialog<void>(
      context,
      builder: (context) => GlassDialogFrame(
        title: title,
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 360),
          child: SingleChildScrollView(
            child: Text(
              paths
                  .map(
                    (path) => FileService.displayPath(
                      path,
                      locations: AppState.instance.locations,
                    ),
                  )
                  .join('\n'),
              style: const TextStyle(
                fontSize: 12,
                fontFamily: 'monospace',
                height: 1.5,
              ),
            ),
          ),
        ),
        actions: GlassButton(
          label: '知道了',
          expand: true,
          onPressed: () => Navigator.pop(context),
        ),
      ),
    );
  }

  Future<void> _clearCache() async {
    final removed = List<String>.of(_thumbsFiles);
    final dir = Directory(p.join(AppState.instance.appDataRoot, 'thumbs'));
    await runWithBusy('正在清空缓存', () async {
      try {
        if (await dir.exists()) await dir.delete(recursive: true);
      } catch (_) {}
    });
    if (!mounted) return;
    await _scan();
    if (!mounted) return;
    showToast(context, '缓存已清空（${removed.length} 个文件）');
    await _showRemoved('已清理缩略图缓存', removed);
  }

  Widget _item(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
    String? actionLabel,
    Future<void> Function()? onAction,
    VoidCallback? onView,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return CardBox(
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      child: Row(
        children: [
          Icon(icon, size: 22, color: scheme.onSurfaceVariant),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontSize: 14)),
                const SizedBox(height: 2),
                Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
          if (onView != null)
            GlassButton(
              label: '查看',
              compact: true,
              framed: false,
              onPressed: onView,
            ),
          if (actionLabel != null)
            GlassButton(
              label: actionLabel,
              compact: true,
              accent: Theme.of(context).colorScheme.error,
              onPressed: onAction,
            ),
        ],
      ),
    );
  }

  Future<void> _cleanFiles() async {
    final ok = await showConfirmDialog(
      context,
      title: '清理空文件',
      content: '将删除 ${_emptyFiles.length} 个空文件，是否继续？',
      confirmLabel: '清理',
      destructive: true,
    );
    if (ok != true || !mounted) return;
    final targets = List<String>.of(_emptyFiles);
    final removed = <String>[];
    await runWithProgress('正在清理空文件', (onProgress) async {
      final total = targets.length;
      onProgress(0, total > 1 ? total : 0);
      for (var i = 0; i < total; i++) {
        try {
          await FileService.delete(targets[i]);
          removed.add(targets[i]);
        } catch (_) {}
        onProgress(i + 1, total > 1 ? total : 0);
      }
    });
    if (!mounted) return;
    await _scan();
    if (!mounted) return;
    showToast(context, '空文件已清理（${removed.length} 个）');
    await _showRemoved('已清理空文件', removed);
  }

  Future<void> _cleanDirs() async {
    final ok = await showConfirmDialog(
      context,
      title: '清理空文件夹',
      content: '将删除 ${_emptyDirs.length} 个空文件夹，是否继续？',
      confirmLabel: '清理',
      destructive: true,
    );
    if (ok != true || !mounted) return;
    final targets = List<String>.of(_emptyDirs);
    final removed = <String>[];
    await runWithProgress('正在清理空文件夹', (onProgress) async {
      final total = targets.length;
      onProgress(0, total > 1 ? total : 0);
      for (var i = 0; i < total; i++) {
        try {
          await FileService.delete(targets[i]);
          removed.add(targets[i]);
        } catch (_) {}
        onProgress(i + 1, total > 1 ? total : 0);
      }
    });
    if (!mounted) return;
    await _scan();
    if (!mounted) return;
    showToast(context, '空文件夹已清理（${removed.length} 个）');
    await _showRemoved('已清理空文件夹', removed);
  }
}

String _briefError(Object e) {
  final lines = e.toString().split('\n');
  final first = lines.isEmpty ? '' : lines.first.trim();
  if (first.isEmpty) return '未知错误';
  return first.length > 120 ? '${first.substring(0, 120)}…' : first;
}

Map<String, dynamic> _cleanupScanSync(
  String rootPath,
  String appDataRoot,
  String trashRoot,
) {
  final files = <String>[];
  final dirs = <String>[];
  void walk(Directory dir) {
    try {
      for (final entity in dir.listSync(followLinks: false)) {
        final name = p.basename(entity.path);
        if (name.startsWith('.')) continue;
        if (entity is Directory) {
          final before = dirs.length;
          walk(entity);
          if (before == dirs.length) {
            try {
              if (entity.listSync().isEmpty) dirs.add(entity.path);
            } catch (_) {}
          }
        } else if (entity is File) {
          try {
            if (entity.lengthSync() == 0) files.add(entity.path);
          } catch (_) {}
        }
      }
    } catch (_) {
      try {
        if (dir.listSync().isEmpty) dirs.add(dir.path);
      } catch (_) {}
    }
  }

  if (Directory(rootPath).existsSync()) {
    walk(Directory(rootPath));
  }
  final thumbs = Directory(p.join(appDataRoot, 'thumbs'));
  final trash = Directory(trashRoot);
  List<String> filesIn(Directory dir) {
    final out = <String>[];
    if (!dir.existsSync()) return out;
    try {
      for (final e in dir.listSync(recursive: true, followLinks: false)) {
        if (e is File) out.add(e.path);
      }
    } catch (_) {}
    return out;
  }

  int sizeOf(List<String> paths) {
    var total = 0;
    for (final path in paths) {
      try {
        total += File(path).lengthSync();
      } catch (_) {}
    }
    return total;
  }

  final thumbsFiles = filesIn(thumbs);
  final trashFiles = filesIn(trash)
      .where((path) => !path.endsWith('.__meta'))
      .toList();
  return {
    'emptyFiles': files,
    'emptyDirs': dirs,
    'thumbsFiles': thumbsFiles,
    'trashItems': trashFiles,
    'thumbsSize': sizeOf(thumbsFiles),
    'trashSize': sizeOf(trashFiles),
  };
}

Future<Map<String, dynamic>> _cleanupScanInIsolate(
  String rootPath,
  String appDataRoot,
  String trashRoot,
) {
  // 功能核心层（Rust）优先
  final nativeJson =
      NativeCore.cleanupScan(rootPath, appDataRoot, trashRoot);
  if (nativeJson != null) {
    try {
      final m = jsonDecode(nativeJson) as Map;
      return Future.value({
        'emptyFiles': (m['empty_files'] as List).cast<String>(),
        'emptyDirs': (m['empty_dirs'] as List).cast<String>(),
        'thumbsFiles': (m['thumb_files'] as List).cast<String>(),
        'trashItems': (m['trash_items'] as List).cast<String>(),
        'thumbsSize': m['thumbs_size'],
        'trashSize': m['trash_size'],
      });
    } catch (_) {}
  }
  return Isolate.run(() => _cleanupScanSync(rootPath, appDataRoot, trashRoot));
}
