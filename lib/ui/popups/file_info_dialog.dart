import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/file_info_service.dart';
import '../../core/file_service.dart';
import '../../state/app_state.dart';
import '../../core/file_types.dart';
import '../../state/models.dart';
import '../file_visual.dart';
import '../widgets.dart';

Future<void> showFileInfoDialog(BuildContext context, FileEntry entry) {
  return showGlassDialog<void>(
    context,
    builder: (_) => _FileInfoDialog(entry: entry),
  );
}

class _FileInfoDialog extends StatefulWidget {
  const _FileInfoDialog({required this.entry});

  final FileEntry entry;

  @override
  State<_FileInfoDialog> createState() => _FileInfoDialogState();
}

class _FileInfoDialogState extends State<_FileInfoDialog> {
  ({int size, int files, int dirs})? _stats;
  ({int width, int height})? _imageSize;
  Map<String, String>? _mediaInfo;
  String _hashLabel = '';
  String _hashValue = '';
  bool _hashing = false;
  String _permissions = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final e = widget.entry;
    try {
      final stat = await FileStat.stat(e.path);
      if (mounted && stat.type != FileSystemEntityType.notFound) {
        setState(
          () => _permissions = stat.mode.toRadixString(8).padLeft(4, '0'),
        );
      }
    } catch (_) {}
    try {
      final stats = await FileInfoService.recursiveStats(e.path);
      if (mounted) setState(() => _stats = stats);
    } catch (_) {}
    if (FileTypes.isImage(e.extension) && !FileTypes.isSvg(e.extension)) {
      final size = await FileInfoService.imageSize(e.path, e.extension);
      if (mounted) setState(() => _imageSize = size);
    }
    if (FileTypes.isVideo(e.extension) || FileTypes.isAudio(e.extension)) {
      final info = await FileInfoService.mediaInfo(e.path);
      if (mounted) setState(() => _mediaInfo = info);
    }
  }

  Future<void> _computeHash(String algo) async {
    if (_hashing) return;
    setState(() {
      _hashing = true;
      _hashLabel = algo.toUpperCase();
      _hashValue = '计算中…';
    });
    final value = await FileInfoService.hashFile(widget.entry.path, algo);
    if (!mounted) return;
    setState(() {
      _hashing = false;
      _hashValue = value;
    });
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.entry;
    final visual = visualFor(e);
    final stats = _stats;
    final sizeText = e.isDirectory
        ? '${stats == null ? '统计中…' : FileService.formatSize(stats.size)}'
        : FileService.formatSize(e.size);
    final lines = <String>[
      '类型：${visual.label}${e.extension.isEmpty ? '' : ' .${e.extension}'}',
      '大小：$sizeText',
      if (e.isDirectory && stats != null)
        '包含：${stats.files} 个文件，${stats.dirs - 1} 个子文件夹',
      if (_imageSize != null) '尺寸：${_imageSize!.width} × ${_imageSize!.height}',
      if (_mediaInfo != null)
        for (final item in _mediaInfo!.entries) '${item.key}：${item.value}',
      '修改时间：${FileService.formatDate(e.modified)}',
      if (_permissions.isNotEmpty) '权限：$_permissions',
      '路径：${FileService.displayPath(e.path, locations: AppState.instance.locations)}',
    ];
    return GlassDialogFrame(
      titleWidget: Row(
        children: [
          Icon(visual.icon, size: 22, color: visual.color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              e.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(
              lines.join('\n'),
              style: const TextStyle(fontSize: 13, height: 1.5),
            ),
            if (!e.isDirectory) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final algo in ['md5', 'sha1', 'sha256'])
                    GlassButton(
                      label: algo.toUpperCase(),
                      compact: true,
                      onPressed: _hashing ? null : () => _computeHash(algo),
                    ),
                ],
              ),
              if (_hashValue.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  '$_hashLabel：',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 2),
                SelectableText(
                  _hashValue,
                  style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
                ),
              ],
            ],
          ],
        ),
      ),
      actions: GlassButton(
        label: '关闭',
        expand: true,
        onPressed: () => Navigator.pop(context),
      ),
    );
  }
}
