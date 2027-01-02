import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../core/file_service.dart';
import '../../state/models.dart';
import '../operation_progress.dart';
import '../pages/paste_target_page.dart';
import '../popups/anchored_popup.dart';
import '../popups/toast.dart';
import '../theme.dart';
import '../widgets.dart';

/// 压缩包内容预览与解压（当前目录 / 指定目录）
class ArchiveViewerPage extends StatefulWidget {
  const ArchiveViewerPage({super.key, required this.entry});

  final FileEntry entry;

  @override
  State<ArchiveViewerPage> createState() => _ArchiveViewerPageState();
}

class _ArchiveViewerPageState extends State<ArchiveViewerPage> {
  final _morePopup = AnchoredPopup();
  List<({String name, int size, bool isDirectory})> _entries = [];
  bool _loading = true;
  String _error = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _morePopup.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final entries = await FileService.listArchive(widget.entry.path);
      if (!mounted) return;
      setState(() {
        _entries = entries;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Future<void> _extractHere() async {
    try {
      final count = await runWithProgress<int>('正在解压', (onProgress) async {
        onProgress(0, 0);
        return FileService.extractArchive(
          widget.entry.path,
          p.dirname(widget.entry.path),
        );
      });
      if (!mounted) return;
      showToast(context, '已解压 $count 个文件');
      Navigator.pop(context, true);
    } catch (e) {
      if (mounted) showToast(context, '解压失败：$e');
    }
  }

  Future<void> _extractToChosen() async {
    final ok = await Navigator.push<bool>(
      context,
      glassPageRoute<bool>(
        builder: (_) => PasteTargetPage(
          initialPath: p.dirname(widget.entry.path),
          actionLabel: '解压到这里',
          onConfirm: (dir) =>
              FileService.extractArchive(widget.entry.path, dir),
        ),
      ),
    );
    if (ok == true && mounted) Navigator.pop(context, true);
  }

  void _openMoreMenu(BuildContext anchorContext) {
    final panel = GlassMenuPanel(
      width: 210,
      children: [
        GlassMenuItem(
          icon: Icons.unarchive_outlined,
          label: '解压到当前目录',
          onTap: () {
            _morePopup.close();
            _extractHere();
          },
        ),
        GlassMenuItem(
          icon: Icons.folder_open_outlined,
          label: '解压到指定目录',
          onTap: () {
            _morePopup.close();
            _extractToChosen();
          },
        ),
      ],
    );
    _morePopup.toggle(
      context,
      anchorContext: anchorContext,
      panelBuilder: (_) => panel,
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final listTop = glassTopInset(context) + 8;
    return Scaffold(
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
          Builder(
            builder: (anchor) => CompactIconButton(
              icon: Icons.more_vert,
              tooltip: '更多操作',
              onPressed: () => _openMoreMenu(anchor),
            ),
          ),
        ],
      ),
      body: _loading
          ? const CenteredLoadingBox(label: '正在解析压缩包…')
          : _error.isNotEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  _error,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            )
          : ListView.separated(
              padding: EdgeInsets.fromLTRB(16, listTop, 16, 20),
              itemCount: _entries.length,
              separatorBuilder: (_, __) => const SizedBox(height: 6),
              itemBuilder: (context, i) {
                final entry = _entries[i];
                return CardBox(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        entry.isDirectory
                            ? Icons.folder_outlined
                            : Icons.insert_drive_file_outlined,
                        size: 18,
                        color: entry.isDirectory
                            ? AppColors.folder
                            : scheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          entry.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                      if (!entry.isDirectory)
                        Text(
                          FileService.formatSize(entry.size),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}
