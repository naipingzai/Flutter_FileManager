import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../core/pdf_service.dart';
import '../popups/anchored_popup.dart';
import '../widgets.dart';

/// PDF 页面渲染查看：按页渲染为图片纵向滚动浏览
class PdfViewerPage extends StatefulWidget {
  const PdfViewerPage({super.key, required this.entry});

  final FileEntry entry;

  @override
  State<PdfViewerPage> createState() => _PdfViewerPageState();
}

class _PdfViewerPageState extends State<PdfViewerPage> {
  final _scrollCtrl = ScrollController();
  final _columnsPopup = AnchoredPopup();
  final _columnsBtnKey = GlobalKey();
  int? _pageCount;
  String _error = '';

  int get _columns => AppState.instance.settings.pdfColumns.clamp(1, 4);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _columnsPopup.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _setColumns(int value) {
    AppState.instance.setPdfColumns(value);
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    try {
      final count = await PdfService.pageCount(widget.entry.path);
      if (!mounted) return;
      setState(() {
        _pageCount = count;
        _error = '';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      extendBodyBehindAppBar: false,
      appBar: GlassAppBar(
        leading: [
          CompactIconButton(
            icon: Icons.arrow_back,
            tooltip: '返回',
            onPressed: () => Navigator.pop(context),
          ),
        ],
        actions: [
          if (_pageCount != null) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Text(
                '$_pageCount 页',
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            CompactIconButton(
              key: _columnsBtnKey,
              icon: Icons.grid_view_outlined,
              tooltip: '多列显示（${_columns} 列）',
              onPressed: () => _columnsPopup.toggle(
                context,
                anchorContext: _columnsBtnKey.currentContext,
                panelBuilder: (_) => GlassMenuPanel(
                  width: 150,
                  children: [
                    for (var n = 1; n <= 4; n++)
                      GlassMenuItem(
                        icon: Icons.view_column_outlined,
                        label: '$n 列',
                        selected: _columns == n,
                        onTap: () {
                          _columnsPopup.close();
                          _setColumns(n);
                        },
                      ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
      body: _error.isNotEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.picture_as_pdf_outlined,
                      size: 42,
                      color: Theme.of(context).colorScheme.outline,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      _error,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 12),
                    GlassButton(
                      icon: Icons.refresh,
                      label: '重试',
                      onPressed: _load,
                    ),
                  ],
                ),
              ),
            )
          : _pageCount == null
          ? const CenteredLoadingBox(label: '正在读取 PDF…')
          : LayoutBuilder(
              builder: (context, constraints) {
                final columns = _columns;
                const horizontalPadding = 12.0;
                const gap = 12.0;
                final available = (constraints.maxWidth - horizontalPadding * 2)
                    .clamp(0.0, double.infinity);
                final pageWidth = ((available - gap * (columns - 1)) / columns)
                    .clamp(120.0, 1000.0);
                final dpr = MediaQuery.devicePixelRatioOf(context);
                final renderWidth = (pageWidth * dpr).clamp(300, 2000).round();
                final pages = _pageCount!;
                final rowCount = (pages + columns - 1) ~/ columns;
                return AppScrollbar(
                  controller: _scrollCtrl,
                  child: ListView.builder(
                    controller: _scrollCtrl,
                    padding: EdgeInsets.fromLTRB(
                      horizontalPadding,
                      12 + MediaQuery.paddingOf(context).top,
                      horizontalPadding,
                      20 + MediaQuery.paddingOf(context).bottom,
                    ),
                    itemCount: rowCount,
                    itemBuilder: (context, row) {
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (var col = 0; col < columns; col++) ...[
                              if (col > 0) const SizedBox(width: gap),
                              Expanded(
                                child: row * columns + col < pages
                                    ? _PdfPageView(
                                        key: ValueKey(
                                          '${widget.entry.path}-${row * columns + col}',
                                        ),
                                        path: widget.entry.path,
                                        page: row * columns + col,
                                        pageCount: pages,
                                        renderWidth: renderWidth,
                                      )
                                    : const SizedBox.shrink(),
                              ),
                            ],
                          ],
                        ),
                      );
                    },
                  ),
                );
              },
            ),
    );
  }
}

class _PdfPageView extends StatefulWidget {
  const _PdfPageView({
    super.key,
    required this.path,
    required this.page,
    required this.pageCount,
    required this.renderWidth,
  });

  final String path;
  final int page;
  final int pageCount;
  final int renderWidth;

  @override
  State<_PdfPageView> createState() => _PdfPageViewState();
}

class _PdfPageViewState extends State<_PdfPageView> {
  Uint8List? _bytes;
  bool _loading = true;
  bool _failed = false;
  int _loadSeq = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _PdfPageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path ||
        oldWidget.page != widget.page ||
        oldWidget.renderWidth != widget.renderWidth) {
      _load();
    }
  }

  Future<void> _load() async {
    final seq = ++_loadSeq;
    setState(() {
      _loading = true;
      _failed = false;
      _bytes = null;
    });
    final bytes = await PdfService.renderPage(
      widget.path,
      widget.page,
      width: widget.renderWidth,
      isCancelled: () => !mounted || seq != _loadSeq,
    );
    if (!mounted || seq != _loadSeq) return;
    setState(() {
      _bytes = bytes;
      _loading = false;
      _failed = bytes == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        Container(
          width: double.infinity,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(kRadiusMedia),
            border: Border.all(color: scheme.outlineVariant),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: .06),
                blurRadius: 8,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: _loading
              ? SizedBox(
                  height: 320,
                  child: CenteredLoadingBox(
                    compact: true,
                    label: '正在渲染第 ${widget.page + 1} 页…',
                  ),
                )
              : _failed || _bytes == null
              ? SizedBox(
                  height: 240,
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.broken_image_outlined,
                          size: 38,
                          color: scheme.outline,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          '第 ${widget.page + 1} 页渲染失败',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        const SizedBox(height: 8),
                        GlassButton(
                          label: '重试',
                          compact: true,
                          onPressed: _load,
                        ),
                      ],
                    ),
                  ),
                )
              : Image.memory(
                  _bytes!,
                  width: double.infinity,
                  fit: BoxFit.fitWidth,
                  gaplessPlayback: true,
                ),
        ),
        const SizedBox(height: 6),
        Text(
          '${widget.page + 1} / ${widget.pageCount}',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}
