import 'dart:isolate';

import 'package:markdown/markdown.dart' as md;

import 'text_file_service.dart';

typedef MarkdownDocument = ({
  TextFileContent content,
  List<List<md.Node>> chunks,
});

/// Markdown 读取、解析与分块：全部在后台 isolate 中完成，
/// 主线程只接收已解析好的 AST 分块并懒构建控件。
class MarkdownService {
  MarkdownService._();

  static const defaultMaxBytes = 2 << 20;

  static Future<MarkdownDocument> load(
    String path, {
    int maxBytes = defaultMaxBytes,
  }) {
    return Isolate.run(() => _loadMarkdownSync(path, maxBytes));
  }

  static Future<List<List<md.Node>>> parseChunks(String text) {
    return Isolate.run(() => _parseAndChunkSync(text));
  }
}

MarkdownDocument _loadMarkdownSync(String path, int maxBytes) {
  final content = TextFileService.readSync(path, maxBytes: maxBytes);
  final chunks = _parseAndChunkSync(content.text);
  return (content: content, chunks: chunks);
}

List<List<md.Node>> _parseAndChunkSync(String data) {
  final document = md.Document(
    extensionSet: md.ExtensionSet.gitHubFlavored,
    encodeHtml: false,
  );
  final ast = document.parseLines(data.split('\n'));
  final normalized = <md.Node>[];
  for (final node in ast) {
    normalized.addAll(_splitHeavyNode(node));
  }
  return _chunkBySize(normalized);
}

/// 将超长代码块、列表、表格等拆成多个较小的顶层节点，
/// 避免单个控件过大导致首帧和滚动时布局卡顿。
List<md.Node> _splitHeavyNode(md.Node node) {
  if (node is! md.Element) return [node];
  final children = node.children;
  if (children == null || children.isEmpty) return [node];
  switch (node.tag) {
    case 'ul':
    case 'ol':
      return _splitList(node, children);
    case 'table':
      return _splitTable(node, children);
    case 'pre':
      return _splitCodeBlock(node, children);
    case 'p':
      return _splitParagraph(node, children);
  }
  return [node];
}

md.Element _cloneElement(
  md.Element source,
  List<md.Node> children, {
  Map<String, String>? extraAttributes,
}) {
  final element = md.Element(source.tag, children);
  element.attributes.addAll(source.attributes);
  if (extraAttributes != null) element.attributes.addAll(extraAttributes);
  return element;
}

List<md.Node> _splitList(md.Element node, List<md.Node> children) {
  const maxItems = 60;
  if (children.length <= maxItems) return [node];
  final isOrdered = node.tag == 'ol';
  final start = int.tryParse(node.attributes['start'] ?? '') ?? 1;
  final out = <md.Node>[];
  for (var i = 0; i < children.length; i += maxItems) {
    final end = i + maxItems > children.length ? children.length : i + maxItems;
    final part = _cloneElement(
      node,
      children.sublist(i, end),
      extraAttributes: isOrdered ? {'start': '${start + i}'} : null,
    );
    out.add(part);
  }
  return out;
}

List<md.Node> _splitTable(md.Element node, List<md.Node> children) {
  const maxRows = 80;
  md.Element? head;
  final bodyRows = <md.Node>[];
  for (final child in children) {
    if (child is! md.Element) continue;
    if (child.tag == 'thead') {
      head = child;
    } else if (child.tag == 'tbody') {
      bodyRows.addAll(child.children ?? const []);
    }
  }
  if (bodyRows.length <= maxRows) return [node];
  final out = <md.Node>[];
  for (var i = 0; i < bodyRows.length; i += maxRows) {
    final end = i + maxRows > bodyRows.length ? bodyRows.length : i + maxRows;
    final body = md.Element('tbody', bodyRows.sublist(i, end));
    final table = _cloneElement(node, [if (head != null) head, body]);
    out.add(table);
  }
  return out;
}

List<md.Node> _splitCodeBlock(md.Element node, List<md.Node> children) {
  const maxLines = 120;
  final code = children.firstWhere(
    (c) => c is md.Element && c.tag == 'code',
    orElse: () => children.first,
  );
  final text = code.textContent;
  final lines = text.split('\n');
  if (lines.length <= maxLines && text.length <= 12000) return [node];
  final out = <md.Node>[];
  for (var i = 0; i < lines.length; i += maxLines) {
    final end = i + maxLines > lines.length ? lines.length : i + maxLines;
    final piece = lines.sublist(i, end).join('\n');
    final codeEl = code is md.Element
        ? _cloneElement(code, [md.Text(piece)])
        : md.Element.text('code', piece);
    out.add(_cloneElement(node, [codeEl]));
  }
  return out;
}

List<md.Node> _splitParagraph(md.Element node, List<md.Node> children) {
  const maxChars = 4000;
  if (children.length != 1) return [node];
  final only = children.first;
  if (only is! md.Text || only.text.length <= maxChars) return [node];
  final text = only.text;
  final out = <md.Node>[];
  var start = 0;
  while (start < text.length) {
    var end = start + maxChars;
    if (end >= text.length) {
      end = text.length;
    } else {
      final breakAt = text.lastIndexOf('\n', end);
      final spaceAt = text.lastIndexOf(' ', end);
      final cut = breakAt > start + maxChars ~/ 2
          ? breakAt + 1
          : (spaceAt > start + maxChars ~/ 2 ? spaceAt + 1 : end);
      end = cut;
    }
    out.add(_cloneElement(node, [md.Text(text.substring(start, end))]));
    start = end;
  }
  return out;
}

List<List<md.Node>> _chunkBySize(List<md.Node> nodes) {
  const charBudget = 2600;
  const maxNodes = 8;
  final chunks = <List<md.Node>>[];
  var current = <md.Node>[];
  var chars = 0;
  for (final node in nodes) {
    final len = node.textContent.length;
    if (current.isNotEmpty &&
        (chars + len > charBudget || current.length >= maxNodes)) {
      chunks.add(current);
      current = <md.Node>[];
      chars = 0;
    }
    current.add(node);
    chars += len;
  }
  if (current.isNotEmpty) chunks.add(current);
  return chunks;
}
