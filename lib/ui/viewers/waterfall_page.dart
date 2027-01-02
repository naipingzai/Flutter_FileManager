import 'package:flutter/material.dart';

import '../../state/app_state.dart';
import '../../core/file_service.dart';
import '../operation_progress.dart';
import '../../state/models.dart';
import '../../platform/thumb_service.dart';
import '../backdrop.dart';
import '../file_visual.dart';
import '../popups/toast.dart';
import '../widgets.dart';
import 'file_open.dart';
import 'media_feed_page.dart';

/// 瀑布流：把当前目录全部条目按拼图布局铺满行宽（媒体按真实宽高比，
/// 其他条目为方形卡片）；点击媒体进入全屏查看
class WaterfallPage extends StatefulWidget {
  const WaterfallPage({super.key, required this.entries, this.title = ''});

  final List<FileEntry> entries;
  final String title;

  @override
  State<WaterfallPage> createState() => _WaterfallPageState();
}

class _WaterfallPageState extends State<WaterfallPage> {
  final _scrollCtrl = ScrollController();
  final Map<String, double> _aspect = {};

  static bool _isMedia(FileEntry e) =>
      !e.isDirectory &&
      const ['image', 'video'].contains(FileOpenService.kindOf(e.extension));

  @override
  void initState() {
    super.initState();
    _probeAspects();
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _probeAspects() async {
    for (final entry in widget.entries) {
      if (!_isMedia(entry)) continue;
      final aspect = await ThumbService.aspectOf(entry.path);
      if (!mounted) return;
      _aspect[entry.path] = aspect;
      setState(() {});
    }
  }

  double _aspectOf(FileEntry entry) {
    if (!_isMedia(entry)) return 1.0;
    return (_aspect[entry.path] ?? 1.0).clamp(0.3, 3.5).toDouble();
  }

  List<(double, List<FileEntry>)> _buildRows(double rowWidth) {
    const targetH = 160.0;
    const minH = 90.0;
    const maxH = 260.0;
    final rows = <(double, List<FileEntry>)>[];
    var row = <FileEntry>[];
    var sum = 0.0;

    void flush() {
      if (row.isEmpty) return;
      final height = (rowWidth / sum).clamp(minH, maxH).toDouble();
      rows.add((height, List.of(row)));
      row = <FileEntry>[];
      sum = 0;
    }

    for (final entry in widget.entries) {
      row.add(entry);
      sum += _aspectOf(entry);
      if (sum * targetH >= rowWidth) flush();
    }
    flush();
    return rows;
  }

  Future<void> _openEntry(FileEntry entry) async {
    if (entry.isDirectory) {
      try {
        final settings = AppState.instance.settings;
        final children = await runWithBusy(
          '正在打开',
          () => FileService.listDirectory(
            entry.path,
            showHidden: settings.showHidden,
            sortMode: settings.sortMode,
            sortReverse: settings.sortReverse,
          ),
        );
        if (!mounted) return;
        await Navigator.push<void>(
          context,
          glassPageRoute<void>(
            builder: (_) => WaterfallPage(entries: children, title: entry.name),
          ),
        );
      } catch (err) {
        if (mounted) showToast(context, '无法读取目录：$err');
      }
      return;
    }
    if (_isMedia(entry)) {
      final media = widget.entries.where(_isMedia).toList();
      final index = media.indexWhere((e) => e.path == entry.path);
      await Navigator.push<void>(
        context,
        glassPageRoute<void>(
          builder: (_) => MediaFeedPage(
            entries: media.isEmpty ? [entry] : media,
            initialIndex: index < 0 ? 0 : index,
          ),
        ),
      );
      return;
    }
    await FileOpenService.open(context, entry);
  }

  Widget _tile(FileEntry entry) {
    final scheme = Theme.of(context).colorScheme;
    final visual = visualFor(entry);
    final isMedia = _isMedia(entry);
    return GlassTap(
      scale: false,
      onTap: () => _openEntry(entry),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(kRadiusMedia),
        child: isMedia
            ? EntryThumbnail(entry: entry, cover: true)
            : Stack(
                fit: StackFit.expand,
                children: [
                  Container(
                    color: scheme.surfaceContainerHighest.withValues(alpha: .5),
                    child: Center(
                      child: Icon(visual.icon, size: 34, color: visual.color),
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: Container(
                      color: Colors.black.withValues(alpha: .45),
                      padding: const EdgeInsets.fromLTRB(6, 4, 6, 5),
                      child: Text(
                        entry.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _row(BuildContext context, (double, List<FileEntry>) row) {
    final (height, items) = row;
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: SizedBox(
        height: height,
        child: Row(
          children: [
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) const SizedBox(width: 3),
              Expanded(child: _tile(items[i])),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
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
        body: widget.entries.isEmpty
            ? const Center(
                child: EmptyPlaceholder(
                  icon: Icons.grid_view_outlined,
                  text: '当前目录为空',
                ),
              )
            : LayoutBuilder(
                builder: (context, constraints) {
                  final rows = _buildRows(constraints.maxWidth - 8);
                  return AppScrollbar(
                    controller: _scrollCtrl,
                    child: ListView.builder(
                      controller: _scrollCtrl,
                      padding: EdgeInsets.fromLTRB(
                        4,
                        glassTopInset(context) + 8,
                        4,
                        20,
                      ),
                      itemCount: rows.length,
                      itemBuilder: (context, i) => _row(context, rows[i]),
                    ),
                  );
                },
              ),
      ),
    );
  }
}
