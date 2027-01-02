import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/document_service.dart';
import '../../state/models.dart';
import '../popups/anchored_popup.dart';
import '../popups/toast.dart';
import '../widgets.dart';
import 'hex_viewer_page.dart';

/// 文档预览页：提取 docx / xlsx / pptx / odt / ods / odp / rtf / epub / pdf 文本
class DocumentViewerPage extends StatefulWidget {
  const DocumentViewerPage({super.key, required this.entry});

  final FileEntry entry;

  @override
  State<DocumentViewerPage> createState() => _DocumentViewerPageState();
}

class _DocumentViewerPageState extends State<DocumentViewerPage> {
  final _scrollCtrl = ScrollController();
  final _morePopup = AnchoredPopup();
  String? _content;
  List<String> _chunks = const [];
  String _error = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _morePopup.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final text = await DocumentService.extractText(
        widget.entry.path,
        widget.entry.extension,
      );
      if (!mounted) return;
      final content = text.isEmpty ? '（文档没有可预览的文本内容）' : text;
      final chunks = _splitChunks(content);
      if (!mounted) return;
      setState(() {
        _content = content;
        _chunks = chunks;
        _error = '';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    }
  }

  Future<void> _copyAll() async {
    if (_content == null) return;
    await Clipboard.setData(ClipboardData(text: _content!));
    if (mounted) showToast(context, '已复制全部文本');
  }

  void _openMoreMenu(BuildContext anchorContext) {
    final panel = GlassMenuPanel(
      width: 200,
      children: [
        GlassMenuItem(
          icon: Icons.memory,
          label: '十六进制查看',
          onTap: () {
            _morePopup.close();
            Navigator.push(
              context,
              glassPageRoute<void>(
                builder: (_) => HexViewerPage(entry: widget.entry),
              ),
            );
          },
        ),
        GlassMenuItem(
          icon: Icons.copy_all_outlined,
          label: '复制全部文本',
          onTap: () {
            _morePopup.close();
            _copyAll();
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

  Widget _documentBody(BuildContext context) {
    final list = ListView.builder(
      controller: _scrollCtrl,
      padding: const EdgeInsets.all(16),
      itemCount: _chunks.length,
      itemBuilder: (context, index) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Text(
          _chunks[index],
          style: const TextStyle(fontSize: 13, height: 1.55),
        ),
      ),
    );
    if ((_content?.length ?? 0) > 150000) return list;
    return SelectionArea(child: list);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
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
          if (_content != null)
            Builder(
              builder: (anchor) => CompactIconButton(
                icon: Icons.more_vert,
                tooltip: '更多操作',
                onPressed: () => _openMoreMenu(anchor),
              ),
            ),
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
                      Icons.description_outlined,
                      size: 42,
                      color: scheme.outline,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      _error,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
            )
          : _content == null
          ? const CenteredLoadingBox(label: '正在提取文档文本…')
          : Padding(
              padding: EdgeInsets.only(top: glassTopInset(context)),
              child: FramedScrollArea(
                controller: _scrollCtrl,
                child: _documentBody(context),
              ),
            ),
    );
  }
}

List<String> _splitChunks(String text, {int chunkSize = 4000}) {
  if (text.length <= chunkSize) return [text];
  final chunks = <String>[];
  var start = 0;
  while (start < text.length) {
    var end = start + chunkSize;
    if (end >= text.length) {
      chunks.add(text.substring(start));
      break;
    }
    final nl = text.lastIndexOf('\n', end);
    if (nl > start + chunkSize ~/ 2) end = nl + 1;
    chunks.add(text.substring(start, end));
    start = end;
  }
  return chunks;
}
