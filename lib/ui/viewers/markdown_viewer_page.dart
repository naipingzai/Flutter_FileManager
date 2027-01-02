import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:path/path.dart' as p;

import '../../core/file_service.dart';
import '../../core/markdown_service.dart';
import '../../core/text_search_service.dart';
import '../../core/file_types.dart';
import '../../state/models.dart';
import '../../core/text_file_service.dart';
import '../app_image.dart';
import '../popups/anchored_popup.dart';
import '../popups/toast.dart';
import '../operation_progress.dart';
import '../theme.dart';
import '../widgets.dart';

/// Markdown 文档预览 / 源码编辑：支持源码、预览、左右分栏实时联动与保存
class MarkdownViewerPage extends StatefulWidget {
  const MarkdownViewerPage({super.key, required this.entry, this.initial});

  final FileEntry entry;
  final MarkdownDocument? initial;

  @override
  State<MarkdownViewerPage> createState() => _MarkdownViewerPageState();
}

class _MarkdownViewerPageState extends State<MarkdownViewerPage> {
  static const _maxBytes = MarkdownService.defaultMaxBytes;
  static const _mono = TextStyle(
    fontSize: 13,
    height: 1.55,
    fontFamily: 'monospace',
    fontFamilyFallback: [
      'DejaVu Sans Mono',
      'Noto Sans Mono',
      'Consolas',
      'Courier New',
    ],
  );

  final _sourceCtrl = _MatchHighlightController();
  final _sourceScrollCtrl = ScrollController();
  final _previewScrollCtrl = ScrollController();
  final _findCtrl = TextEditingController();
  final _replaceCtrl = TextEditingController();
  final _sourceFocus = FocusNode();
  final _findFocus = FocusNode();
  final _morePopup = AnchoredPopup();
  String _originalText = '';
  String _error = '';
  String _encoding = 'utf8';
  String _lineEnding = '\n';
  bool _loaded = false;
  bool _truncated = false;
  bool _dirty = false;
  bool _saving = false;
  bool _saved = false;
  bool _allowPop = false;
  bool _popping = false;
  bool _showSource = false;
  bool _split = false;
  List<_TextMatch> _matches = const [];
  bool _matchesTruncated = false;
  int _currentMatch = -1;
  int _findSeq = 0;
  Timer? _findDebounce;
  bool _findOpen = false;
  bool _suppressSourceListener = false;
  double _sourceTextWidth = 0;
  double _sourceViewportHeight = 0;
  MarkdownStyleSheet? _mdStyle;
  List<List<md.Node>>? _chunks;
  String _parsedText = '';
  Timer? _parseDebounce;
  int _parseSeq = 0;
  static const _maxMatches = 500;

  @override
  void initState() {
    super.initState();
    _sourceCtrl.addListener(_onTextChanged);
    _findCtrl.addListener(_onFindChanged);
    final initial = widget.initial;
    if (initial != null) {
      _applyDocument(initial);
    } else {
      _load();
    }
  }

  void _applyDocument(MarkdownDocument doc) {
    _encoding = doc.content.encoding;
    _lineEnding = doc.content.lineEnding;
    _loaded = false;
    _originalText = doc.content.text;
    _sourceCtrl.value = TextEditingValue(
      text: doc.content.text,
      selection: const TextSelection.collapsed(offset: 0),
    );
    _chunks = doc.chunks;
    _parsedText = doc.content.text;
    _loaded = true;
    _truncated = doc.content.truncated;
    _dirty = false;
    _error = '';
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _mdStyle = _styleSheet(context);
  }

  @override
  void dispose() {
    _findDebounce?.cancel();
    _parseDebounce?.cancel();
    _sourceCtrl.removeListener(_onTextChanged);
    _sourceCtrl.dispose();
    _sourceScrollCtrl.dispose();
    _previewScrollCtrl.dispose();
    _findCtrl.removeListener(_onFindChanged);
    _findCtrl.dispose();
    _replaceCtrl.dispose();
    _sourceFocus.dispose();
    _findFocus.dispose();
    _morePopup.dispose();
    super.dispose();
  }

  void _onTextChanged() {
    if (!_loaded || _suppressSourceListener) return;
    final dirty = _sourceCtrl.text != _originalText;
    if (dirty != _dirty) setState(() => _dirty = dirty);
    if (_findOpen && _findCtrl.text.isNotEmpty) _scheduleMatches();
    if (!_showSource || _split) _scheduleMarkdownParse();
  }

  void _scheduleMarkdownParse() {
    _parseDebounce?.cancel();
    _parseDebounce = Timer(const Duration(milliseconds: 280), _reparseMarkdown);
  }

  Future<void> _reparseMarkdown() async {
    final text = _sourceCtrl.text;
    if (text == _parsedText) return;
    final seq = ++_parseSeq;
    try {
      final chunks = await MarkdownService.parseChunks(text);
      if (!mounted || seq != _parseSeq) return;
      _parsedText = text;
      setState(() => _chunks = chunks);
    } catch (_) {}
  }

  Future<void> _load() async {
    try {
      final doc = await MarkdownService.load(
        widget.entry.path,
        maxBytes: _maxBytes,
      );
      if (!mounted) return;
      setState(() => _applyDocument(doc));
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = _briefError(e));
    }
  }

  Future<void> _save() async {
    if (_saving || _truncated || !_dirty) return;
    final text = _sourceCtrl.text;
    setState(() => _saving = true);
    try {
      final file = File(widget.entry.path);
      await runWithBusy('正在保存', () async {
        final bytes = await TextFileService.encode(
          text,
          encoding: _encoding,
          lineEnding: _lineEnding,
        );
        await file.writeAsBytes(bytes, flush: true);
      });
      FileService.invalidateDir(p.dirname(widget.entry.path));
      if (!mounted) return;
      _originalText = text;
      setState(() {
        _dirty = false;
        _saving = false;
        _saved = true;
      });
      showToast(context, '已保存');
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      showToast(context, '保存失败：$e');
    }
  }

  Future<void> _handleBack() async {
    if (_popping) return;
    if (!_dirty) {
      Navigator.of(context).pop(_saved);
      return;
    }
    _popping = true;
    final discard = await showConfirmDialog(
      context,
      title: '放弃修改',
      content: '「${widget.entry.name}」有未保存的修改，确定放弃？',
      confirmLabel: '放弃',
      destructive: true,
    );
    _popping = false;
    if (discard != true || !mounted) return;
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop(_saved);
    });
  }

  void _toggleSource() {
    setState(() {
      _showSource = !_showSource;
      if (!_showSource) _split = false;
    });
    if (!_showSource && _sourceCtrl.text != _parsedText) {
      _reparseMarkdown();
    }
  }

  void _toggleSplit() {
    setState(() {
      _split = !_split;
      if (_split) _showSource = true;
    });
    if (_split && _sourceCtrl.text != _parsedText) {
      _reparseMarkdown();
    }
  }

  Future<void> _copyAll() async {
    await Clipboard.setData(ClipboardData(text: _sourceCtrl.text));
    if (mounted) showToast(context, '已复制全部文本');
  }

  void _onTapLink(String text, String? href, String title) {
    if (href == null || href.isEmpty) return;
    if (href.startsWith('#')) return;
    Clipboard.setData(ClipboardData(text: href));
    showToast(context, '已复制链接：$href');
  }

  Widget _buildImage(Uri uri, String? title, String? alt) {
    if (uri.scheme.isEmpty || uri.scheme == 'file') {
      final raw = uri.scheme == 'file' ? uri.toFilePath() : uri.path;
      final path = p.normalize(
        p.isAbsolute(raw) ? raw : p.join(p.dirname(widget.entry.path), raw),
      );
      final ext = FileTypes.extensionOf(path);
      if (FileTypes.isImage(ext)) {
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 360),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(kRadiusMedia),
              child: AppImage(
                path: path,
                ext: ext,
                fit: BoxFit.contain,
                cacheWidth: 1200,
                errorBuilder: (context, _, __) =>
                    _imagePlaceholder(context, uri, title, alt),
              ),
            ),
          ),
        );
      }
    }
    return _imagePlaceholder(context, uri, title, alt);
  }

  Widget _imagePlaceholder(
    BuildContext context,
    Uri uri,
    String? title,
    String? alt,
  ) {
    final label = (alt != null && alt.isNotEmpty)
        ? alt
        : ((title != null && title.isNotEmpty) ? title : uri.toString());
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest.withValues(alpha: .5),
          borderRadius: BorderRadius.circular(kRadiusMedia),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.image_outlined,
              size: 18,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
      ),
    );
  }

  MarkdownStyleSheet _styleSheet(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = scheme.onSurface;
    final dim = scheme.onSurfaceVariant;
    final codeBg = scheme.surfaceContainerHighest.withValues(alpha: .65);
    return MarkdownStyleSheet(
      p: TextStyle(fontSize: 14, height: 1.65, color: text),
      a: TextStyle(
        fontSize: 14,
        height: 1.65,
        color: scheme.primary,
        decoration: TextDecoration.underline,
        decorationColor: scheme.primary,
      ),
      em: TextStyle(fontStyle: FontStyle.italic, color: text),
      strong: TextStyle(fontWeight: FontWeight.w700, color: text),
      del: TextStyle(decoration: TextDecoration.lineThrough, color: dim),
      h1: TextStyle(
        fontSize: 24,
        fontWeight: FontWeight.w700,
        height: 1.35,
        color: text,
      ),
      h1Padding: const EdgeInsets.only(top: 4, bottom: 8),
      h2: TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w700,
        height: 1.35,
        color: text,
      ),
      h2Padding: const EdgeInsets.only(top: 14, bottom: 6),
      h3: TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.w600,
        height: 1.4,
        color: text,
      ),
      h3Padding: const EdgeInsets.only(top: 12, bottom: 4),
      h4: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w600,
        height: 1.4,
        color: text,
      ),
      h4Padding: const EdgeInsets.only(top: 10, bottom: 4),
      h5: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: text),
      h6: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: dim),
      blockSpacing: 10,
      listIndent: 22,
      listBullet: TextStyle(fontSize: 14, height: 1.65, color: text),
      code: _mono.copyWith(color: text, backgroundColor: codeBg),
      codeblockPadding: const EdgeInsets.all(12),
      codeblockDecoration: BoxDecoration(
        color: codeBg,
        borderRadius: BorderRadius.circular(kRadiusButton),
        border: Border.all(color: scheme.outlineVariant),
      ),
      blockquote: TextStyle(fontSize: 14, height: 1.6, color: dim),
      blockquotePadding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      blockquoteDecoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: .4),
        borderRadius: BorderRadius.circular(kRadiusButton),
        border: Border(left: BorderSide(color: scheme.primary, width: 3)),
      ),
      tableHead: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: text,
      ),
      tableBody: TextStyle(fontSize: 13, height: 1.5, color: text),
      tableBorder: TableBorder.all(color: scheme.outlineVariant, width: 1),
      tableCellsPadding: const EdgeInsets.symmetric(
        horizontal: 10,
        vertical: 6,
      ),
      tableHeadCellsDecoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: .5),
      ),
      horizontalRuleDecoration: BoxDecoration(
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      checkbox: TextStyle(fontSize: 14, color: scheme.primary),
      img: const TextStyle(fontSize: 13),
    );
  }

  void _toggleFindPanel() {
    if (_findOpen) {
      _closeFindPanel();
      return;
    }
    setState(() => _findOpen = true);
    if (_findCtrl.text.isNotEmpty) _recomputeMatches();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _findFocus.requestFocus();
    });
  }

  void _closeFindPanel() {
    setState(() => _findOpen = false);
    _suppressSourceListener = true;
    _sourceCtrl.setHighlights(const [], -1);
    _suppressSourceListener = false;
    if (_showSource) _sourceFocus.requestFocus();
  }

  void _onFindChanged() {
    if (!_findOpen) return;
    _scheduleMatches();
  }

  void _scheduleMatches() {
    _findDebounce?.cancel();
    _findDebounce = Timer(const Duration(milliseconds: 120), _recomputeMatches);
  }

  Future<void> _recomputeMatches() async {
    final query = _findCtrl.text;
    final seq = ++_findSeq;
    if (query.isEmpty) {
      _matches = const [];
      _matchesTruncated = false;
      _currentMatch = -1;
      _suppressSourceListener = true;
      _sourceCtrl.setHighlights(const [], -1);
      _suppressSourceListener = false;
      if (mounted) setState(() {});
      return;
    }
    final text = _sourceCtrl.text;
    final result = await TextSearchService.findMatches(
      text,
      query,
      maxMatches: _maxMatches,
    );
    if (!mounted || seq != _findSeq) return;
    final matches = [
      for (final m in result.matches)
        _TextMatch(
          start: m['start'] as int,
          end: m['end'] as int,
          line: m['line'] as int,
          column: m['column'] as int,
          snippet: m['snippet'] as String,
          snippetStart: m['snippetStart'] as int,
          snippetEnd: m['snippetEnd'] as int,
        ),
    ];
    var current = _currentMatch;
    if (matches.isEmpty) {
      current = -1;
    } else if (current < 0 || current >= matches.length) {
      current = 0;
    }
    _matches = matches;
    _matchesTruncated = result.truncated;
    _currentMatch = current;
    _suppressSourceListener = true;
    _sourceCtrl.setHighlights([
      for (final m in matches) TextRange(start: m.start, end: m.end),
    ], current);
    _suppressSourceListener = false;
    if (mounted) setState(() {});
  }

  void _jumpToMatch(int index) {
    if (index < 0 || index >= _matches.length) return;
    final match = _matches[index];
    setState(() {
      _currentMatch = index;
      if (!_showSource) {
        _showSource = true;
        _split = true;
      }
    });
    _suppressSourceListener = true;
    _sourceCtrl.setHighlights([
      for (final m in _matches) TextRange(start: m.start, end: m.end),
    ], index);
    _suppressSourceListener = false;
    _sourceCtrl.selection = TextSelection(
      baseOffset: match.start,
      extentOffset: match.end,
    );
    _sourceFocus.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _scrollSourceToOffset(match.start);
    });
  }

  void _jumpRelative(int delta) {
    if (_matches.isEmpty) return;
    final base = _currentMatch < 0 ? 0 : _currentMatch + delta;
    final next = ((base % _matches.length) + _matches.length) % _matches.length;
    _jumpToMatch(next);
  }

  void _scrollSourceToOffset(int offset) {
    final width = _sourceTextWidth;
    if (width <= 0 ||
        !_sourceScrollCtrl.hasClients ||
        !_sourceScrollCtrl.position.hasContentDimensions) {
      return;
    }
    final text = _sourceCtrl.text;
    final max = _sourceScrollCtrl.position.maxScrollExtent;
    double caretDy;
    if (text.length > 200000) {
      final lineHeight = (_mono.fontSize ?? 13) * (_mono.height ?? 1.55);
      final limit = offset.clamp(0, text.length);
      var lines = 0;
      for (var i = 0; i < limit; i++) {
        if (text.codeUnitAt(i) == 10) lines++;
      }
      caretDy = 14 + lines * lineHeight;
    } else {
      final painter = TextPainter(
        text: TextSpan(text: text, style: _mono),
        textDirection: TextDirection.ltr,
        textScaler: MediaQuery.textScalerOf(context),
      );
      painter.layout(maxWidth: width);
      caretDy = painter
          .getOffsetForCaret(
            TextPosition(offset: offset.clamp(0, text.length)),
            Rect.zero,
          )
          .dy;
      painter.dispose();
    }
    final target = (caretDy + 14 - _sourceViewportHeight * .30).clamp(0.0, max);
    _sourceScrollCtrl.animateTo(
      target,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _replaceCurrent() async {
    if (_truncated || _matches.isEmpty) return;
    final index = _currentMatch.clamp(0, _matches.length - 1);
    final m = _matches[index];
    final text = _sourceCtrl.text;
    if (m.end > text.length) return;
    final replacement = _replaceCtrl.text;
    final updated = text.replaceRange(m.start, m.end, replacement);
    _suppressSourceListener = true;
    _sourceCtrl.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(offset: m.start + replacement.length),
    );
    _suppressSourceListener = false;
    await _recomputeMatches();
    if (mounted && _matches.isNotEmpty) {
      _jumpToMatch(index.clamp(0, _matches.length - 1));
    }
  }

  Future<void> _replaceAllMatches() async {
    if (_truncated) return;
    final query = _findCtrl.text;
    if (query.isEmpty) return;
    final text = _sourceCtrl.text;
    final count = query.allMatches(text).length;
    if (count == 0) {
      showToast(context, '未找到匹配内容');
      return;
    }
    _suppressSourceListener = true;
    _sourceCtrl.value = TextEditingValue(
      text: text.replaceAll(query, _replaceCtrl.text),
      selection: const TextSelection.collapsed(offset: 0),
    );
    _suppressSourceListener = false;
    await _recomputeMatches();
    if (mounted) showToast(context, '已替换 $count 处');
  }

  Widget _findPanel(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final total = _matches.length;
    final countText = _findCtrl.text.isEmpty
        ? ''
        : total == 0
        ? '无匹配'
        : '${(_currentMatch >= 0 ? _currentMatch + 1 : 0)}/$total${_matchesTruncated ? '+' : ''}';
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(kRadiusCard),
        border: Border.all(color: scheme.outlineVariant),
      ),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _findCtrl,
                  focusNode: _findFocus,
                  style: const TextStyle(fontSize: 13),
                  decoration: const InputDecoration(
                    hintText: '查找内容',
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                  ),
                  onSubmitted: (_) => _jumpRelative(1),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _replaceCtrl,
                  enabled: !_truncated,
                  style: const TextStyle(fontSize: 13),
                  decoration: const InputDecoration(
                    hintText: '替换为',
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              CompactIconButton(
                icon: Icons.keyboard_arrow_up,
                tooltip: '上一个匹配',
                overlay: false,
                onPressed: total == 0 ? null : () => _jumpRelative(-1),
              ),
              CompactIconButton(
                icon: Icons.keyboard_arrow_down,
                tooltip: '下一个匹配',
                overlay: false,
                onPressed: total == 0 ? null : () => _jumpRelative(1),
              ),
              if (countText.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    countText,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              GlassButton(
                label: '替换',
                compact: true,
                onPressed: _truncated || total == 0 ? null : _replaceCurrent,
              ),
              GlassButton(
                label: '全部替换',
                compact: true,
                accent: scheme.primary,
                onPressed: _truncated || total == 0 ? null : _replaceAllMatches,
              ),
              CompactIconButton(
                icon: Icons.close,
                tooltip: '关闭查找',
                overlay: false,
                onPressed: _closeFindPanel,
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (_findCtrl.text.isEmpty)
            Text('输入查找内容后显示匹配结果', style: Theme.of(context).textTheme.bodySmall)
          else if (total == 0)
            Text('未找到匹配内容', style: Theme.of(context).textTheme.bodySmall)
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 132),
              child: ListView.builder(
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                itemCount: _matches.length,
                itemBuilder: (context, i) => _matchRow(context, i),
              ),
            ),
        ],
      ),
    );
  }

  Widget _matchRow(BuildContext context, int index) {
    final scheme = Theme.of(context).colorScheme;
    final m = _matches[index];
    final current = index == _currentMatch;
    final start = m.snippetStart.clamp(0, m.snippet.length);
    final end = m.snippetEnd.clamp(start, m.snippet.length);
    final before = m.snippet.substring(0, start);
    final hit = m.snippet.substring(start, end);
    final after = m.snippet.substring(end);
    return GlassTap(
      scale: false,
      onTap: () => _jumpToMatch(index),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          color: current ? scheme.primary.withValues(alpha: kTapAlpha) : null,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 54,
              child: Text(
                '${m.line}:${m.column}',
                style: TextStyle(
                  fontSize: 11,
                  fontFamily: 'monospace',
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text.rich(
                TextSpan(
                  style: TextStyle(
                    fontSize: 12,
                    fontFamily: 'monospace',
                    color: scheme.onSurface,
                  ),
                  children: [
                    TextSpan(text: before),
                    TextSpan(
                      text: hit,
                      style: TextStyle(
                        backgroundColor: current
                            ? AppColors.matchCurrent
                            : AppColors.matchOther,
                        color: Colors.black87,
                        fontWeight: current ? FontWeight.w700 : FontWeight.w600,
                      ),
                    ),
                    TextSpan(text: after),
                  ],
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _paneBox(BuildContext context, {required Widget child}) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).cardColor,
        borderRadius: BorderRadius.circular(kRadiusCard),
        border: Border.all(color: scheme.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
        child: child,
      ),
    );
  }

  Widget _withProgress(
    BuildContext context, {
    required ScrollController controller,
    required Widget child,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: _paneBox(context, child: child)),
        const SizedBox(width: 8),
        VerticalScrollProgress(controller: controller, width: 10),
      ],
    );
  }

  Widget _sourcePane(BuildContext context) {
    return _withProgress(
      context,
      controller: _sourceScrollCtrl,
      child: LayoutBuilder(
        builder: (context, constraints) {
          _sourceTextWidth = (constraints.maxWidth - 28).clamp(
            0.0,
            double.infinity,
          );
          _sourceViewportHeight = constraints.maxHeight;
          return TextField(
            controller: _sourceCtrl,
            scrollController: _sourceScrollCtrl,
            focusNode: _sourceFocus,
            maxLines: null,
            expands: true,
            textAlignVertical: TextAlignVertical.top,
            keyboardType: TextInputType.multiline,
            style: _mono.copyWith(
              color: Theme.of(context).colorScheme.onSurface,
            ),
            decoration: const InputDecoration(
              border: InputBorder.none,
              contentPadding: EdgeInsets.all(14),
              hintText: 'Markdown 源码…',
            ),
          );
        },
      ),
    );
  }

  Widget _previewPane(BuildContext context) {
    return _withProgress(
      context,
      controller: _previewScrollCtrl,
      child: _AsyncMarkdownBody(
        chunks: _chunks,
        styleSheet: _mdStyle ?? _styleSheet(context),
        imageDirectory: p.dirname(widget.entry.path),
        onTapLink: _onTapLink,
        imageBuilder: _buildImage,
        scrollController: _previewScrollCtrl,
      ),
    );
  }

  Widget _panes(BuildContext context) {
    final showSource = _showSource;
    final showPreview = !_showSource || _split;
    return Row(
      children: [
        if (showSource)
          Expanded(
            key: const ValueKey('md-source-pane'),
            child: _sourcePane(context),
          ),
        if (showSource && showPreview) const SizedBox(width: 10),
        if (showPreview)
          Expanded(
            key: const ValueKey('md-preview-pane'),
            child: _previewPane(context),
          ),
      ],
    );
  }

  void _openMoreMenu(BuildContext anchorContext) {
    final panel = GlassMenuPanel(
      width: 230,
      children: [
        GlassMenuItem(
          icon: Icons.vertical_split_outlined,
          label: _split ? '关闭同时显示' : '源码与预览同时显示',
          selected: _split,
          onTap: () {
            _morePopup.close();
            _toggleSplit();
          },
        ),
        if (_showSource)
          GlassMenuItem(
            icon: Icons.save_outlined,
            label: _saving
                ? '正在保存'
                : (_truncated ? '文件过大，无法保存' : (_dirty ? '保存 (Ctrl+S)' : '已保存')),
            onTap: _dirty && !_saving && !_truncated
                ? () {
                    _morePopup.close();
                    _save();
                  }
                : null,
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

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final media = MediaQuery.paddingOf(context);
    final contentTop = glassTopInset(context);
    return PopScope(
      canPop: !_dirty || _allowPop,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        _handleBack();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyS, control: true): () {
            _save();
          },
          const SingleActivator(LogicalKeyboardKey.keyS, meta: true): () {
            _save();
          },
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            extendBodyBehindAppBar: true,
            appBar: GlassAppBar(
              leading: [
                CompactIconButton(
                  icon: Icons.arrow_back,
                  tooltip: '返回',
                  onPressed: _handleBack,
                ),
              ],
              actions: [
                if (_loaded) ...[
                  CompactIconButton(
                    icon: Icons.find_replace,
                    tooltip: _findOpen ? '关闭查找替换' : '查找替换',
                    color: _findOpen ? scheme.primary : null,
                    onPressed: _toggleFindPanel,
                  ),
                  CompactIconButton(
                    icon: Icons.code,
                    tooltip: _showSource ? '隐藏源码' : '显示源码',
                    color: _showSource ? scheme.primary : null,
                    onPressed: _toggleSource,
                  ),
                  Builder(
                    builder: (anchor) => CompactIconButton(
                      icon: Icons.more_vert,
                      tooltip: '更多操作',
                      onPressed: () => _openMoreMenu(anchor),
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
                : !_loaded
                ? const CenteredLoadingBox(label: '正在加载 Markdown…')
                : Column(
                    children: [
                      if (_truncated)
                        Padding(
                          padding: EdgeInsets.fromLTRB(16, contentTop, 16, 0),
                          child: Row(
                            children: [
                              Icon(
                                Icons.info_outline,
                                size: 15,
                                color: scheme.error,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  '文档较大，仅预览前 2 MB 内容，无法保存',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: scheme.error,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      Expanded(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(
                            12,
                            _truncated ? 8 : contentTop,
                            12,
                            12 + media.bottom,
                          ),
                          child: Column(
                            children: [
                              if (_findOpen) _findPanel(context),
                              if (_findOpen) const SizedBox(height: 8),
                              Expanded(child: _panes(context)),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

class _TextMatch {
  const _TextMatch({
    required this.start,
    required this.end,
    required this.line,
    required this.column,
    required this.snippet,
    required this.snippetStart,
    required this.snippetEnd,
  });

  final int start;
  final int end;
  final int line;
  final int column;
  final String snippet;
  final int snippetStart;
  final int snippetEnd;
}

/// 异步 Markdown 渲染：页面在后台 isolate 中解析并分块，
/// 主线程只按可见块懒构建控件；内容变化后异步重解析并保留旧预览。
class _AsyncMarkdownBody extends StatefulWidget {
  const _AsyncMarkdownBody({
    required this.chunks,
    required this.styleSheet,
    required this.onTapLink,
    required this.imageBuilder,
    required this.scrollController,
    this.imageDirectory,
  });

  final List<List<md.Node>>? chunks;
  final MarkdownStyleSheet styleSheet;
  final String? imageDirectory;
  final void Function(String text, String? href, String title)? onTapLink;
  final MarkdownImageBuilder? imageBuilder;
  final ScrollController scrollController;

  @override
  State<_AsyncMarkdownBody> createState() => _AsyncMarkdownBodyState();
}

class _AsyncMarkdownBodyState extends State<_AsyncMarkdownBody>
    implements MarkdownBuilderDelegate {
  MarkdownStyleSheet? _resolvedStyle;
  final Map<int, Widget> _chunkWidgets = {};
  final List<GestureRecognizer> _recognizers = [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolvedStyle = MarkdownStyleSheet.fromTheme(Theme.of(context))
        .merge(widget.styleSheet);
  }

  @override
  void didUpdateWidget(covariant _AsyncMarkdownBody oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chunks != widget.chunks) {
      _chunkWidgets.clear();
      _disposeRecognizers();
    } else if (oldWidget.styleSheet != widget.styleSheet) {
      _resolvedStyle = MarkdownStyleSheet.fromTheme(Theme.of(context))
          .merge(widget.styleSheet);
      _chunkWidgets.clear();
      _disposeRecognizers();
    }
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  Widget _buildChunk(int index) {
    final chunks = widget.chunks!;
    final style = _resolvedStyle!;
    final builder = MarkdownBuilder(
      delegate: this,
      selectable: false,
      styleSheet: style,
      imageDirectory: widget.imageDirectory,
      imageBuilder: widget.imageBuilder,
      checkboxBuilder: null,
      bulletBuilder: null,
      builders: const {},
      paddingBuilders: const {},
      listItemCrossAxisAlignment: MarkdownListItemCrossAxisAlignment.baseline,
      forceStrutHeight: true,
    );
    final children = builder.build(chunks[index]);
    if (children.length == 1) return children.single;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }

  void _disposeRecognizers() {
    for (final recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  @override
  GestureRecognizer createLink(String text, String? href, String title) {
    final recognizer = TapGestureRecognizer()
      ..onTap = () {
        widget.onTapLink?.call(text, href, title);
      };
    _recognizers.add(recognizer);
    return recognizer;
  }

  @override
  TextSpan formatText(MarkdownStyleSheet styleSheet, String code) {
    return TextSpan(
      style: styleSheet.code,
      text: code.replaceAll(RegExp(r'\n$'), ''),
    );
  }

  @override
  Widget build(BuildContext context) {
    final chunks = widget.chunks;
    if (chunks == null) {
      return const CenteredLoadingBox(label: '正在解析 Markdown…');
    }
    return ListView.builder(
      controller: widget.scrollController,
      padding: const EdgeInsets.all(16),
      itemCount: chunks.length,
      itemBuilder: (context, index) =>
          _chunkWidgets.putIfAbsent(index, () => _buildChunk(index)),
    );
  }
}

String _briefError(Object e) {
  final first = e.toString().split('\n').first.trim();
  if (first.isEmpty) return '未知错误';
  return first.length > 120 ? '${first.substring(0, 120)}…' : first;
}

class _MatchHighlightController extends TextEditingController {
  List<TextRange> _ranges = const [];
  int _current = -1;

  void setHighlights(List<TextRange> ranges, int current) {
    _ranges = List.unmodifiable(ranges);
    _current = current;
    notifyListeners();
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    if (_ranges.isEmpty || text.isEmpty) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    final base = style ?? const TextStyle();
    final spans = <InlineSpan>[];
    var cursor = 0;
    for (var i = 0; i < _ranges.length; i++) {
      final r = _ranges[i];
      final start = r.start.clamp(0, text.length);
      final end = r.end.clamp(0, text.length);
      if (end <= start || start < cursor) continue;
      if (start > cursor)
        spans.add(TextSpan(text: text.substring(cursor, start)));
      final isCurrent = i == _current;
      spans.add(
        TextSpan(
          text: text.substring(start, end),
          style: TextStyle(
            backgroundColor: isCurrent
                ? AppColors.matchCurrent
                : AppColors.matchOther,
            color: Colors.black87,
            fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w600,
          ),
        ),
      );
      cursor = end;
    }
    if (cursor < text.length) spans.add(TextSpan(text: text.substring(cursor)));
    return TextSpan(style: base, children: spans);
  }
}
