import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../core/file_service.dart';
import '../../core/models.dart';
import '../widgets.dart';

/// 十六进制查看页：按行展示偏移、十六进制字节与 ASCII 字符
class HexViewerPage extends StatefulWidget {
  const HexViewerPage({super.key, required this.entry});

  final FileEntry entry;

  @override
  State<HexViewerPage> createState() => _HexViewerPageState();
}

class _HexViewerPageState extends State<HexViewerPage> {
  static const _chunkRows = 64;

  final _scrollCtrl = ScrollController();
  int _length = 0;
  bool _loading = true;
  bool _showAscii = false;
  String _error = '';
  int _cacheBytesPerRow = 0;
  final Map<int, String> _rowCache = {};
  final Set<int> _loadingChunks = {};

  @override
  void initState() {
    super.initState();
    _open();
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _open() async {
    try {
      final length = await File(widget.entry.path).length();
      if (!mounted) return;
      setState(() {
        _length = length;
        _loading = false;
        _error = '';
        _rowCache.clear();
        _loadingChunks.clear();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  String _headerText(int bytesPerRow) {
    final columns = List.generate(
      bytesPerRow,
      (i) => i.toRadixString(16).padLeft(2, '0').toUpperCase(),
    ).join(' ');
    return 'OFFSET    $columns${_showAscii ? '  ASCII' : ''}';
  }

  String _formatRow(int offset, List<int> bytes, int bytesPerRow) {
    final offsetText = offset.toRadixString(16).padLeft(8, '0');
    final hexText = bytes
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join(' ')
        .padRight(bytesPerRow * 3 - 1, ' ');
    if (!_showAscii) return '$offsetText  $hexText';
    final ascii = bytes
        .map((b) => b >= 32 && b <= 126 ? String.fromCharCode(b) : '.')
        .join();
    return '$offsetText  $hexText  $ascii';
  }

  void _ensureChunk(int row, int bytesPerRow) {
    if (_rowCache.containsKey(row)) return;
    if (_cacheBytesPerRow != bytesPerRow) {
      _cacheBytesPerRow = bytesPerRow;
      _rowCache.clear();
      _loadingChunks.clear();
    }
    final chunk = row ~/ _chunkRows;
    if (_loadingChunks.contains(chunk)) return;
    _loadingChunks.add(chunk);
    _loadChunk(chunk, bytesPerRow);
  }

  Future<void> _loadChunk(int chunk, int bytesPerRow) async {
    final startRow = chunk * _chunkRows;
    final startOffset = startRow * bytesPerRow;
    if (startOffset >= _length) {
      _loadingChunks.remove(chunk);
      return;
    }
    final endOffset = math.min(_length, (startRow + _chunkRows) * bytesPerRow);
    try {
      final builder = BytesBuilder(copy: false);
      await for (final data in File(
        widget.entry.path,
      ).openRead(startOffset, endOffset)) {
        builder.add(data);
      }
      if (!mounted || _cacheBytesPerRow != bytesPerRow) return;
      final bytes = builder.takeBytes();
      final texts = <int, String>{};
      final rows = (bytes.length + bytesPerRow - 1) ~/ bytesPerRow;
      for (var i = 0; i < rows; i++) {
        final from = i * bytesPerRow;
        final to = math.min(bytes.length, from + bytesPerRow);
        texts[startRow + i] = _formatRow(
          startOffset + from,
          bytes.sublist(from, to),
          bytesPerRow,
        );
      }
      setState(() {
        _rowCache.addAll(texts);
        _loadingChunks.remove(chunk);
      });
    } catch (_) {
      if (mounted) setState(() => _loadingChunks.remove(chunk));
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
          CompactIconButton(
            icon: Icons.abc,
            tooltip: _showAscii ? '隐藏字符显示' : '显示字符',
            color: _showAscii ? Theme.of(context).colorScheme.primary : null,
            onPressed: () => setState(() {
              _showAscii = !_showAscii;
              _cacheBytesPerRow = 0;
              _rowCache.clear();
              _loadingChunks.clear();
            }),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text(
              FileService.formatSize(_length),
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
      body: _loading
          ? const CenteredLoadingBox(label: '正在读取文件…')
          : _error.isNotEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  '无法读取文件：$_error',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            )
          : _length == 0
          ? const Center(
              child: EmptyPlaceholder(icon: Icons.memory, text: '空文件'),
            )
          : FramedScrollArea(
              controller: _scrollCtrl,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final scheme = Theme.of(context).colorScheme;
                  final width = constraints.maxWidth;
                  final rowStyle = const TextStyle(
                    fontSize: 11,
                    height: 1.6,
                    fontFamily: 'monospace',
                    color: Colors.black87,
                  );
                  final headerStyle = TextStyle(
                    fontSize: 11,
                    fontFamily: 'monospace',
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurfaceVariant,
                  );
                  final rowCharW = _measureCharWidth(context, rowStyle);
                  final headerCharW = _measureCharWidth(context, headerStyle);
                  final charsPerRow = ((width - 24) / rowCharW).floor();
                  final bytesPerRow = _showAscii
                      ? (charsPerRow >= 76 ? 16 : 8)
                      : (charsPerRow >= 58 ? 16 : 8);
                  final rows = (_length + bytesPerRow - 1) ~/ bytesPerRow;
                  final lineColor = scheme.outlineVariant.withValues(
                    alpha: .55,
                  );
                  final strongColor = scheme.outlineVariant.withValues(
                    alpha: .9,
                  );
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        height: 32,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerHighest.withValues(
                            alpha: .35,
                          ),
                          border: Border(
                            bottom: BorderSide(color: scheme.outlineVariant),
                          ),
                        ),
                        child: CustomPaint(
                          painter: _HexGridPainter(
                            bytesPerRow: bytesPerRow,
                            showAscii: _showAscii,
                            charWidth: headerCharW,
                            lineColor: lineColor,
                            strongColor: strongColor,
                            drawBottom: false,
                          ),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Text(
                              _headerText(bytesPerRow),
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.clip,
                              style: headerStyle,
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        child: ListView.builder(
                          controller: _scrollCtrl,
                          padding: const EdgeInsets.all(12),
                          itemCount: rows,
                          itemExtent: 20,
                          itemBuilder: (context, i) {
                            final text = _rowCache[i];
                            if (text == null) {
                              _ensureChunk(i, bytesPerRow);
                              return CustomPaint(
                                painter: _HexGridPainter(
                                  bytesPerRow: bytesPerRow,
                                  showAscii: _showAscii,
                                  charWidth: rowCharW,
                                  lineColor: lineColor,
                                  strongColor: strongColor,
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 6,
                                  ),
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: scheme.surfaceContainerHighest
                                          .withValues(alpha: .3),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: const SizedBox(height: 8),
                                  ),
                                ),
                              );
                            }
                            return CustomPaint(
                              painter: _HexGridPainter(
                                bytesPerRow: bytesPerRow,
                                showAscii: _showAscii,
                                charWidth: rowCharW,
                                lineColor: lineColor,
                                strongColor: strongColor,
                              ),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  text,
                                  maxLines: 1,
                                  softWrap: false,
                                  overflow: TextOverflow.clip,
                                  style: rowStyle,
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
    );
  }
}

double _measureCharWidth(BuildContext context, TextStyle style) {
  final painter = TextPainter(
    text: TextSpan(text: '0000000000', style: style),
    textDirection: TextDirection.ltr,
    textScaler: MediaQuery.textScalerOf(context),
  )..layout();
  final width = painter.width / 10;
  painter.dispose();
  return width;
}

class _HexGridPainter extends CustomPainter {
  const _HexGridPainter({
    required this.bytesPerRow,
    required this.showAscii,
    required this.charWidth,
    required this.lineColor,
    required this.strongColor,
    this.drawBottom = true,
  });

  final int bytesPerRow;
  final bool showAscii;
  final double charWidth;
  final Color lineColor;
  final Color strongColor;
  final bool drawBottom;

  @override
  void paint(Canvas canvas, Size size) {
    final vertical = Paint()
      ..color = lineColor
      ..strokeWidth = 0.7;
    final strong = Paint()
      ..color = strongColor
      ..strokeWidth = 0.8;

    final offsetX = 9 * charWidth;
    canvas.drawLine(Offset(offsetX, 0), Offset(offsetX, size.height), strong);
    for (var i = 0; i < bytesPerRow - 1; i++) {
      final x = (10 + 3 * i + 2.5) * charWidth;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), vertical);
    }
    if (showAscii) {
      final asciiX = (10 + 3 * bytesPerRow) * charWidth;
      canvas.drawLine(Offset(asciiX, 0), Offset(asciiX, size.height), strong);
    }
    if (drawBottom) {
      final y = size.height - 0.5;
      canvas.drawLine(
        Offset(0, y),
        Offset(size.width, y),
        Paint()
          ..color = lineColor
          ..strokeWidth = 0.8,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _HexGridPainter oldDelegate) {
    return oldDelegate.bytesPerRow != bytesPerRow ||
        oldDelegate.showAscii != showAscii ||
        oldDelegate.charWidth != charWidth ||
        oldDelegate.lineColor != lineColor ||
        oldDelegate.strongColor != strongColor ||
        oldDelegate.drawBottom != drawBottom;
  }
}
