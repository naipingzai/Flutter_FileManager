import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../state/app_state.dart';
import '../../core/file_service.dart';
import '../../core/text_search_service.dart';
import '../../core/text_file_service.dart';
import '../../state/models.dart';
import '../popups/anchored_popup.dart';
import '../popups/toast.dart';
import '../operation_progress.dart';
import '../theme.dart';
import 'hex_viewer_page.dart';
import '../widgets.dart';

/// 应用内文本查看 / 编辑：支持修改保存、撤销未保存提示与 Ctrl+S 快捷键
class TextViewerPage extends StatefulWidget {
  const TextViewerPage({super.key, required this.entry});

  final FileEntry entry;

  @override
  State<TextViewerPage> createState() => _TextViewerPageState();
}

class _TextViewerPageState extends State<TextViewerPage> {
  static const _maxBytes = 1 << 20; // 1 MB，超出截断
  static const _gutterWidth = 54.0;
  static const _contentStyle = TextStyle(
    fontSize: 14,
    height: 1.65,
    letterSpacing: 0.6,
    wordSpacing: 4,
    fontFamily: 'monospace',
    fontFamilyFallback: [
      'DejaVu Sans Mono',
      'Noto Sans Mono',
      'Consolas',
      'Courier New',
    ],
    color: Colors.black87,
  );

  final _scrollCtrl = ScrollController();
  final _morePopup = AnchoredPopup();
  final _controller = _MatchHighlightController();
  String _originalText = '';
  String? _content;
  bool _truncated = false;
  bool _loaded = false;
  bool _dirty = false;
  bool _formatDirty = false;
  String _encoding = 'utf8';
  String _lineEnding = '\n';
  bool _saving = false;
  bool _saved = false;
  bool _allowPop = false;
  bool _popping = false;
  String _error = '';
  final _findCtrl = TextEditingController();
  final _replaceCtrl = TextEditingController();
  final _fieldFocus = FocusNode();
  final _findFocus = FocusNode();
  List<_TextMatch> _matches = const [];
  bool _matchesTruncated = false;
  int _currentMatch = -1;
  int _findSeq = 0;
  Timer? _findDebounce;
  bool _findOpen = false;
  bool _suppressTextListener = false;
  double _editorTextWidth = 0;
  double _editorViewportHeight = 0;
  static const _maxMatches = 500;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_onTextChanged);
    _findCtrl.addListener(_onFindChanged);
    _load();
  }

  @override
  void dispose() {
    _findDebounce?.cancel();
    _controller.removeListener(_onTextChanged);
    _controller.dispose();
    _findCtrl.removeListener(_onFindChanged);
    _findCtrl.dispose();
    _replaceCtrl.dispose();
    _fieldFocus.dispose();
    _findFocus.dispose();
    _scrollCtrl.dispose();
    _morePopup.dispose();
    super.dispose();
  }

  bool get _hasChanges => _dirty || _formatDirty;

  void _onTextChanged() {
    if (!_loaded || _suppressTextListener) return;
    final dirty = _controller.text != _originalText;
    if (dirty != _dirty) setState(() => _dirty = dirty);
    if (_findOpen && _findCtrl.text.isNotEmpty) _scheduleMatches();
  }

  Future<void> _load() async {
    try {
      final data = await TextFileService.read(
        widget.entry.path,
        maxBytes: _maxBytes,
      );
      if (!mounted) return;
      _encoding = data.encoding;
      _lineEnding = data.lineEnding;
      _originalText = data.text;
      _controller.value = TextEditingValue(
        text: data.text,
        selection: const TextSelection.collapsed(offset: 0),
      );
      setState(() {
        _content = data.text;
        _truncated = data.truncated;
        _loaded = true;
        _error = '';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString());
    }
  }

  Future<void> _save() async {
    if (_saving || _truncated || !_hasChanges) return;
    final text = _controller.text;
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
        _formatDirty = false;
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
    if (!_hasChanges) {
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

  void _openMoreMenu(BuildContext anchorContext) {
    final panel = GlassMenuPanel(
      width: 220,
      children: [
        GlassMenuItem(
          icon: Icons.tune,
          label: '编码与换行符',
          onTap: () {
            _morePopup.close();
            _showEncodingDialog();
          },
        ),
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
    return PopScope(
      canPop: !_hasChanges || _allowPop,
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
                if (_content != null) ...[
                  CompactIconButton(
                    icon: Icons.find_replace,
                    tooltip: _findOpen ? '关闭查找替换' : '查找替换',
                    color: _findOpen ? scheme.primary : null,
                    onPressed: _toggleFindPanel,
                  ),
                  SizedBox(
                    width: 36,
                    height: 36,
                    child: _saving
                        ? const Padding(
                            padding: EdgeInsets.all(9),
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : CompactIconButton(
                            icon: Icons.save_outlined,
                            tooltip: _hasChanges ? '保存 (Ctrl+S)' : '已保存',
                            color: _hasChanges ? scheme.primary : null,
                            onPressed: _hasChanges && !_truncated
                                ? _save
                                : null,
                          ),
                  ),
                  CompactIconButton(
                    icon: Icons.format_list_numbered,
                    tooltip: AppState.instance.settings.showLineNumbers
                        ? '隐藏行号'
                        : '显示行号',
                    color: AppState.instance.settings.showLineNumbers
                        ? scheme.primary
                        : null,
                    onPressed: () => AppState.instance.setShowLineNumbers(
                      !AppState.instance.settings.showLineNumbers,
                    ),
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
                ? _errorView(context)
                : _content == null
                ? const CenteredLoadingBox(label: '正在读取文本…')
                : _editorView(context),
          ),
        ),
      ),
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
    _suppressTextListener = true;
    _controller.setHighlights(const [], -1);
    _suppressTextListener = false;
    _fieldFocus.requestFocus();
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
      _suppressTextListener = true;
      _controller.setHighlights(const [], -1);
      _suppressTextListener = false;
      if (mounted) setState(() {});
      return;
    }
    final text = _controller.text;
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
    _suppressTextListener = true;
    _controller.setHighlights([
      for (final m in matches) TextRange(start: m.start, end: m.end),
    ], current);
    _suppressTextListener = false;
    if (mounted) setState(() {});
  }

  void _jumpToMatch(int index) {
    if (index < 0 || index >= _matches.length) return;
    final match = _matches[index];
    setState(() => _currentMatch = index);
    _suppressTextListener = true;
    _controller.setHighlights([
      for (final m in _matches) TextRange(start: m.start, end: m.end),
    ], index);
    _suppressTextListener = false;
    _controller.selection = TextSelection(
      baseOffset: match.start,
      extentOffset: match.end,
    );
    _fieldFocus.requestFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _scrollToOffset(match.start);
    });
  }

  void _jumpRelative(int delta) {
    if (_matches.isEmpty) return;
    final base = _currentMatch < 0 ? 0 : _currentMatch + delta;
    final next = ((base % _matches.length) + _matches.length) % _matches.length;
    _jumpToMatch(next);
  }

  void _scrollToOffset(int offset) {
    final width = _editorTextWidth;
    if (width <= 0 ||
        !_scrollCtrl.hasClients ||
        !_scrollCtrl.position.hasContentDimensions) {
      return;
    }
    final text = _controller.text;
    final max = _scrollCtrl.position.maxScrollExtent;
    double caretDy;
    if (text.length > 200000) {
      final lineHeight =
          (_contentStyle.fontSize ?? 14) * (_contentStyle.height ?? 1.65);
      final limit = offset.clamp(0, text.length);
      var lines = 0;
      for (var i = 0; i < limit; i++) {
        if (text.codeUnitAt(i) == 10) lines++;
      }
      caretDy = 16 + lines * lineHeight;
    } else {
      final painter = TextPainter(
        text: TextSpan(text: text, style: _contentStyle),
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
    final target = (caretDy + 16 - _editorViewportHeight * .30).clamp(0.0, max);
    _scrollCtrl.animateTo(
      target,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
    );
  }

  Future<void> _replaceCurrent() async {
    if (_truncated || _matches.isEmpty) return;
    final index = _currentMatch.clamp(0, _matches.length - 1);
    final m = _matches[index];
    final text = _controller.text;
    if (m.end > text.length) return;
    final replacement = _replaceCtrl.text;
    final updated = text.replaceRange(m.start, m.end, replacement);
    _suppressTextListener = true;
    _controller.value = TextEditingValue(
      text: updated,
      selection: TextSelection.collapsed(offset: m.start + replacement.length),
    );
    _suppressTextListener = false;
    await _recomputeMatches();
    if (mounted && _matches.isNotEmpty) {
      _jumpToMatch(index.clamp(0, _matches.length - 1));
    }
  }

  Future<void> _replaceAllMatches() async {
    if (_truncated) return;
    final query = _findCtrl.text;
    if (query.isEmpty) return;
    final text = _controller.text;
    final count = query.allMatches(text).length;
    if (count == 0) {
      showToast(context, '未找到匹配内容');
      return;
    }
    _suppressTextListener = true;
    _controller.value = TextEditingValue(
      text: text.replaceAll(query, _replaceCtrl.text),
      selection: const TextSelection.collapsed(offset: 0),
    );
    _suppressTextListener = false;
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
        color: scheme.surfaceContainerHighest.withValues(alpha: .28),
        border: Border(bottom: BorderSide(color: scheme.outlineVariant)),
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

  Future<void> _showEncodingDialog() async {
    await showGlassDialog<void>(
      context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) {
          final scheme = Theme.of(context).colorScheme;
          Widget chip(String label, bool selected, VoidCallback onTap) =>
              GlassChip(
                label: label,
                selected: selected,
                onTap: () {
                  onTap();
                  setState(() {});
                  this.setState(() {});
                },
              );
          return GlassDialogFrame(
            title: '编码与换行符',
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('文件编码', style: TextStyle(fontSize: 13)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    chip('UTF-8', _encoding == 'utf8', () {
                      _encoding = 'utf8';
                      _formatDirty = true;
                    }),
                    chip('UTF-16 LE', _encoding == 'utf16le', () {
                      _encoding = 'utf16le';
                      _formatDirty = true;
                    }),
                    chip('UTF-16 BE', _encoding == 'utf16be', () {
                      _encoding = 'utf16be';
                      _formatDirty = true;
                    }),
                  ],
                ),
                const SizedBox(height: 14),
                const Text('换行符', style: TextStyle(fontSize: 13)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    chip('LF (\n)', _lineEnding == '\n', () {
                      _lineEnding = '\n';
                      _formatDirty = true;
                    }),
                    chip('CRLF (\r\n)', _lineEnding == '\r\n', () {
                      _lineEnding = '\r\n';
                      _formatDirty = true;
                    }),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  '修改编码或换行符后需保存文件生效',
                  style: TextStyle(
                    fontSize: 11,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            actions: GlassButton(
              label: '完成',
              expand: true,
              onPressed: () => Navigator.pop(context),
            ),
          );
        },
      ),
    );
  }

  Widget _errorView(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 42),
            const SizedBox(height: 10),
            Text(
              '无法读取文件：$_error',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  Widget _editorView(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: EdgeInsets.only(top: glassTopInset(context)),
      child: FramedScrollArea(
        controller: _scrollCtrl,
        child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_truncated)
            Container(
              color: scheme.primary.withValues(alpha: .1),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Text(
                '文件过大，仅显示前 1 MB 内容，暂不支持编辑',
                style: TextStyle(fontSize: 12, color: scheme.primary),
              ),
            ),
          if (_findOpen) _findPanel(context),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final showGutter = AppState.instance.settings.showLineNumbers &&
                    (_content?.length ?? 0) <= 150000;
                final gutterWidth = showGutter ? _gutterWidth + 1 : 0.0;
                final fieldWidth = (constraints.maxWidth - gutterWidth).clamp(
                  0.0,
                  double.infinity,
                );
                _editorTextWidth = (fieldWidth - 32).clamp(
                  0.0,
                  double.infinity,
                );
                _editorViewportHeight = constraints.maxHeight;
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (showGutter) ...[
                      SizedBox(
                        width: _gutterWidth,
                        child: _LineNumberGutter(
                          controller: _controller,
                          scrollController: _scrollCtrl,
                          style: _contentStyle,
                          textWidth: (fieldWidth - 32).clamp(
                            0.0,
                            double.infinity,
                          ),
                          topPadding: 16,
                        ),
                      ),
                      Container(width: 1, color: scheme.outlineVariant),
                    ],
                    Expanded(
                      child: TextField(
                        controller: _controller,
                        scrollController: _scrollCtrl,
                        focusNode: _fieldFocus,
                        readOnly: _truncated,
                        maxLines: null,
                        expands: true,
                        textAlignVertical: TextAlignVertical.top,
                        keyboardType: TextInputType.multiline,
                        style: _contentStyle,
                        cursorColor: scheme.primary,
                        decoration: const InputDecoration(
                          border: InputBorder.none,
                          contentPadding: EdgeInsets.all(16),
                          isDense: true,
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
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

/// 带查找高亮的文本控制器：全部匹配淡黄底，当前匹配橙色加粗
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

/// 文本编辑框左侧行号栏：按逻辑行显示行号，随滚动同步
class _LineNumberGutter extends StatefulWidget {
  const _LineNumberGutter({
    required this.controller,
    required this.scrollController,
    required this.style,
    required this.textWidth,
    required this.topPadding,
  });

  final TextEditingController controller;
  final ScrollController scrollController;
  final TextStyle style;
  final double textWidth;
  final double topPadding;

  @override
  State<_LineNumberGutter> createState() => _LineNumberGutterState();
}

class _LineNumberGutterState extends State<_LineNumberGutter> {
  static const _padding = 8.0;
  List<double> _tops = const [0];
  Timer? _debounce;
  double _lastWidth = -1;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChanged);
    _scheduleCompute();
  }

  @override
  void didUpdateWidget(covariant _LineNumberGutter oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onChanged);
      widget.controller.addListener(_onChanged);
      _scheduleCompute();
    }
    if ((oldWidget.textWidth - widget.textWidth).abs() > 0.5 ||
        oldWidget.style != widget.style) {
      _scheduleCompute();
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    widget.controller.removeListener(_onChanged);
    super.dispose();
  }

  void _onChanged() {
    if (mounted) setState(() {});
    _scheduleCompute();
  }

  void _scheduleCompute() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 40), _compute);
  }

  void _compute() {
    if (!mounted) return;
    final width = widget.textWidth;
    if (width <= 0) return;
    _lastWidth = width;
    final text = widget.controller.text;
    final painter = TextPainter(
      text: TextSpan(text: text, style: widget.style),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    );
    painter.layout(maxWidth: width);
    final lines = text.split('\n');
    final tops = <double>[];
    var offset = 0;
    for (final line in lines) {
      final safeOffset = offset.clamp(0, text.length);
      final caret = painter.getOffsetForCaret(
        TextPosition(offset: safeOffset),
        Rect.zero,
      );
      tops.add(caret.dy);
      offset += line.length + 1;
    }
    painter.dispose();
    if (mounted) setState(() => _tops = tops);
  }

  @override
  Widget build(BuildContext context) {
    if (_lastWidth != widget.textWidth) _scheduleCompute();
    final scheme = Theme.of(context).colorScheme;
    return AnimatedBuilder(
      animation: widget.scrollController,
      builder: (context, _) {
        final offset = widget.scrollController.hasClients
            ? widget.scrollController.offset
            : 0.0;
        return CustomPaint(
          painter: _LineNumberPainter(
            tops: _tops,
            scrollOffset: offset,
            topPadding: widget.topPadding,
            padding: _padding,
            style: widget.style.copyWith(
              fontSize: 12,
              color: scheme.onSurfaceVariant.withValues(alpha: .75),
            ),
            lineHeight: widget.style.fontSize! * widget.style.height!,
          ),
          child: const SizedBox.expand(),
        );
      },
    );
  }
}

class _LineNumberPainter extends CustomPainter {
  _LineNumberPainter({
    required this.tops,
    required this.scrollOffset,
    required this.topPadding,
    required this.padding,
    required this.style,
    required this.lineHeight,
  });

  final List<double> tops;
  final double scrollOffset;
  final double topPadding;
  final double padding;
  final TextStyle style;
  final double lineHeight;

  @override
  void paint(Canvas canvas, Size size) {
    final fontSize = style.fontSize ?? 12;
    final offsetY = (lineHeight - fontSize * 1.65) / 2;
    for (var i = 0; i < tops.length; i++) {
      final y = topPadding + tops[i] - scrollOffset + offsetY;
      if (y > size.height) break;
      if (y + lineHeight < 0) continue;
      final painter = TextPainter(
        text: TextSpan(text: '${i + 1}', style: style),
        textDirection: TextDirection.ltr,
      )..layout();
      painter.paint(canvas, Offset(size.width - padding - painter.width, y));
      painter.dispose();
    }
  }

  @override
  bool shouldRepaint(covariant _LineNumberPainter oldDelegate) =>
      oldDelegate.scrollOffset != scrollOffset ||
      oldDelegate.tops != tops ||
      oldDelegate.style != style ||
      oldDelegate.padding != padding ||
      oldDelegate.topPadding != topPadding;
}
