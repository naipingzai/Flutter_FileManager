import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

import 'native/native_core.dart';

class DocumentException implements Exception {
  DocumentException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// 文档文本提取：docx / xlsx / pptx / odt / ods / odp / rtf / epub
class DocumentService {
  DocumentService._();

  static Future<String> extractText(String path, String ext) {
    final normalized = ext.toLowerCase();
    // 功能核心层（Rust）优先：docx/xlsx/pptx/odf/rtf/epub
    const nativeFormats = {
      'doc', 'docx', 'xls', 'xlsx', 'ppt', 'pptx',
      'odt', 'ods', 'odp', 'rtf', 'epub',
    };
    if (nativeFormats.contains(normalized)) {
      final native = NativeCore.docText(path, normalized);
      if (native != null) return Future.value(native);
    }
    return Isolate.run(() => _extractDocumentSync(path, normalized));
  }

  static Archive _readZip(List<int> bytes) {
    try {
      return ZipDecoder().decodeBytes(bytes);
    } catch (e) {
      throw DocumentException('无法解析文档：$e');
    }
  }

  static ArchiveFile? _findFile(Archive archive, String name) {
    final target = name.toLowerCase();
    for (final file in archive) {
      if (file.isFile && file.name.toLowerCase() == target) return file;
    }
    return null;
  }

  static String? _readArchiveText(Archive archive, String name) {
    final file = _findFile(archive, name);
    final data = file?.readBytes();
    if (data == null) return null;
    return utf8.decode(data, allowMalformed: true);
  }

  static Iterable<XmlElement> _elements(XmlNode node, String local) =>
      node.descendants
          .whereType<XmlElement>()
          .where((e) => e.name.local == local);

  static String _extractLegacyOffice(String path, String ext) {
    final bytes = File(path).readAsBytesSync();
    if (bytes.length >= 4) {
      final head4 = String.fromCharCodes(bytes.sublist(0, 4));
      if (head4.startsWith('{\\rt')) {
        return _normalize(_extractRtf(utf8.decode(bytes, allowMalformed: true)));
      }
      if (bytes[0] == 0x50 && bytes[1] == 0x4B) {
        // 实际为 OOXML 压缩包但扩展名为旧格式
        final archive = _readZip(bytes);
        if (ext == 'doc' && _findFile(archive, 'word/document.xml') != null) {
          return _extractZipDocx(archive);
        }
        if (ext == 'xls' &&
            _findFile(archive, 'xl/worksheets/sheet1.xml') != null) {
          return _extractZipXlsx(archive);
        }
      }
    }
    final head = utf8
        .decode(bytes.sublist(0, bytes.length > 512 ? 512 : bytes.length),
            allowMalformed: true)
        .trimLeft()
        .toLowerCase();
    if (head.startsWith('<')) {
      return _normalize(_htmlToText(utf8.decode(bytes, allowMalformed: true)));
    }
    final converted = _convertWithLibreOffice(path, ext);
    if (converted != null && converted.trim().isNotEmpty) {
      return _normalize(converted);
    }
    final fallback = _extractBinaryText(bytes);
    if (fallback.trim().isNotEmpty) return _normalize(fallback);
    throw DocumentException('无法解析该旧版 Office 文档');
  }

  static String? _convertWithLibreOffice(String path, String ext) {
    if (Platform.isAndroid || Platform.isIOS) return null;
    Directory? temp;
    try {
      temp = Directory.systemTemp.createTempSync('fm_lo_');
      final outDir = Directory(p.join(temp.path, 'out'))..createSync();
      final profileDir = Directory(p.join(temp.path, 'profile'))
        ..createSync(recursive: true);
      final target = ext == 'doc'
          ? 'txt:Text (encoded):UTF8'
          : ext == 'xls'
              ? 'xlsx'
              : 'pptx';
      final args = [
        '--headless',
        '--norestore',
        '-env:UserInstallation=${profileDir.uri}',
        '--convert-to',
        target,
        '--outdir',
        outDir.path,
        path,
      ];
      ProcessResult? result;
      for (final cmd in ['soffice', 'libreoffice']) {
        try {
          result = Process.runSync(cmd, args);
          if (result.exitCode == 0) break;
        } catch (_) {}
      }
      if (result == null || result.exitCode != 0) return null;
      final base = p.basenameWithoutExtension(path);
      if (ext == 'doc') {
        final txt = File(p.join(outDir.path, '$base.txt'));
        if (!txt.existsSync()) return null;
        return utf8.decode(txt.readAsBytesSync(), allowMalformed: true);
      }
      if (ext == 'xls') {
        final xlsx = File(p.join(outDir.path, '$base.xlsx'));
        if (!xlsx.existsSync()) return null;
        return _extractXlsx(xlsx.path);
      }
      final pptx = File(p.join(outDir.path, '$base.pptx'));
      if (!pptx.existsSync()) return null;
      return _extractPptx(pptx.path);
    } catch (_) {
      return null;
    } finally {
      try {
        temp?.deleteSync(recursive: true);
      } catch (_) {}
    }
  }

  static String _extractBinaryText(List<int> bytes) {
    final out = <String>[];
    // UTF-16LE 可打印文本段
    var buffer = StringBuffer();
    void flush() {
      final text = buffer.toString().trim();
      if (text.length >= 4) out.add(text);
      buffer = StringBuffer();
    }

    for (var i = 0; i + 1 < bytes.length; i += 2) {
      final code = bytes[i] | (bytes[i + 1] << 8);
      final printable = code == 9 ||
          code == 10 ||
          code == 13 ||
          (code >= 32 && code != 0xFFFE && code != 0xFFFF);
      if (printable) {
        buffer.writeCharCode(code);
      } else {
        flush();
      }
    }
    flush();
    // ASCII 可打印文本段
    buffer = StringBuffer();
    for (final b in bytes) {
      if (b == 9 || b == 10 || b == 13 || (b >= 32 && b < 127)) {
        buffer.writeCharCode(b);
      } else {
        final text = buffer.toString().trim();
        if (text.length >= 8) out.add(text);
        buffer = StringBuffer();
      }
    }
    final last = buffer.toString().trim();
    if (last.length >= 8) out.add(last);
    final seen = <String>{};
    final lines = <String>[];
    for (final item in out) {
      for (final line in item.split('\n')) {
        final clean = line.trim();
        if (clean.length >= 4 &&
            seen.add(clean) &&
            clean.length < 500) {
          lines.add(clean);
        }
      }
    }
    return lines.join('\n');
  }

  static String _extractZipDocx(Archive archive) {
    final xmlText = _readArchiveText(archive, 'word/document.xml');
    if (xmlText == null) throw DocumentException('无法解析 Word 文档内容');
    try {
      final doc = XmlDocument.parse(xmlText);
      final out = StringBuffer();
      for (final paragraph in _elements(doc, 'p')) {
        out.writeln(paragraph.innerText);
      }
      return _normalize(out.toString());
    } catch (_) {
      throw DocumentException('无法解析 Word 文档内容');
    }
  }

  static String _extractZipXlsx(Archive archive) {
    final sheet = _findFile(archive, 'xl/worksheets/sheet1.xml');
    final bytes = sheet?.readBytes();
    if (bytes == null) throw DocumentException('无法解析表格内容');
    return _normalize(utf8.decode(bytes, allowMalformed: true));
  }

  static String _extractDocx(String path) {
    final archive = _readZip(File(path).readAsBytesSync());
    final xmlText = _readArchiveText(archive, 'word/document.xml');
    if (xmlText == null) throw DocumentException('无法解析 Word 文档内容');
    try {
      final doc = XmlDocument.parse(xmlText);
      final out = StringBuffer();
      for (final paragraph in _elements(doc, 'p')) {
        final buffer = StringBuffer();
        for (final element in paragraph.descendants.whereType<XmlElement>()) {
          final local = element.name.local;
          if (local == 't') {
            buffer.write(element.innerText);
          } else if (local == 'tab') {
            buffer.write('\t');
          } else if (local == 'br' || local == 'cr') {
            buffer.write('\n');
          }
        }
        out.writeln(buffer.toString());
      }
      return _normalize(out.toString());
    } catch (_) {
      throw DocumentException('无法解析 Word 文档内容');
    }
  }

  static String _extractXlsx(String path) {
    final archive = _readZip(File(path).readAsBytesSync());
    final shared = <String>[];
    final sharedXml = _readArchiveText(archive, 'xl/sharedStrings.xml');
    if (sharedXml != null) {
      try {
        final doc = XmlDocument.parse(sharedXml);
        for (final si in _elements(doc, 'si')) {
          shared.add(si.innerText);
        }
      } catch (_) {}
    }

    final sheetEntries = archive.files
        .where((f) =>
            f.isFile &&
            f.name.toLowerCase().startsWith('xl/worksheets/sheet') &&
            f.name.toLowerCase().endsWith('.xml'))
        .toList();
    sheetEntries.sort((a, b) => _slideNumber(a.name).compareTo(_slideNumber(b.name)));
    if (sheetEntries.isEmpty) throw DocumentException('无法解析表格内容');

    final out = StringBuffer();
    for (final sheet in sheetEntries) {
      final bytes = sheet.readBytes();
      if (bytes == null) continue;
      final xmlText = utf8.decode(bytes, allowMalformed: true);
      try {
        final doc = XmlDocument.parse(xmlText);
        if (sheetEntries.length > 1) {
          out.writeln('=== ${p.posix.basename(sheet.name)} ===');
        }
        for (final row in _elements(doc, 'row')) {
          final cells = <String>[];
          for (final cell in row.childElements.where((e) => e.name.local == 'c')) {
            final type = cell.getAttribute('t') ?? '';
            String value;
            if (type == 'inlineStr') {
              value = cell.innerText;
            } else {
              final v = cell.childElements
                  .where((e) => e.name.local == 'v')
                  .map((e) => e.innerText)
                  .firstOrNull ?? '';
              if (type == 's') {
                final index = int.tryParse(v);
                value = (index != null && index >= 0 && index < shared.length)
                    ? shared[index]
                    : v;
              } else {
                value = v;
              }
            }
            final ref = cell.getAttribute('r') ?? '';
            final col = _columnIndex(ref);
            if (col >= 0) {
              while (cells.length < col) {
                cells.add('');
              }
            }
            cells.add(value.replaceAll('\n', ' '));
          }
          if (cells.isNotEmpty) out.writeln(cells.join('\t'));
        }
        out.writeln();
      } catch (_) {
        continue;
      }
    }
    return _normalize(out.toString());
  }

  static int _slideNumber(String name) {
    final match = RegExp(r'(\d+)\.xml$').firstMatch(name.toLowerCase());
    return int.tryParse(match?.group(1) ?? '') ?? 0;
  }

  static int _columnIndex(String ref) {
    if (ref.isEmpty) return -1;
    var col = 0;
    for (var i = 0; i < ref.length; i++) {
      final code = ref.codeUnitAt(i);
      if (code >= 65 && code <= 90) {
        col = col * 26 + (code - 64);
      } else if (code >= 97 && code <= 122) {
        col = col * 26 + (code - 96);
      } else {
        break;
      }
    }
    return col - 1;
  }

  static String _extractPptx(String path) {
    final archive = _readZip(File(path).readAsBytesSync());
    final slides = archive.files
        .where((f) =>
            f.isFile &&
            f.name.toLowerCase().startsWith('ppt/slides/slide') &&
            f.name.toLowerCase().endsWith('.xml'))
        .toList();
    slides.sort((a, b) => _slideNumber(a.name).compareTo(_slideNumber(b.name)));
    if (slides.isEmpty) throw DocumentException('无法解析演示文稿内容');
    final out = StringBuffer();
    for (final slide in slides) {
      final bytes = slide.readBytes();
      if (bytes == null) continue;
      try {
        final doc = XmlDocument.parse(utf8.decode(bytes, allowMalformed: true));
        final no = _slideNumber(slide.name);
        out.writeln('—— 幻灯片 $no ——');
        for (final paragraph in _elements(doc, 'p')) {
          final buffer = StringBuffer();
          for (final element
              in paragraph.descendants.whereType<XmlElement>()) {
            final local = element.name.local;
            if (local == 't') buffer.write(element.innerText);
            if (local == 'br') buffer.write('\n');
          }
          if (buffer.isNotEmpty) out.writeln(buffer);
        }
        out.writeln();
      } catch (_) {
        continue;
      }
    }
    return _normalize(out.toString());
  }

  static String _extractOdf(String path, String ext) {
    final archive = _readZip(File(path).readAsBytesSync());
    final xmlText = _readArchiveText(archive, 'content.xml');
    if (xmlText == null) throw DocumentException('无法解析文档内容');
    try {
      final doc = XmlDocument.parse(xmlText);
      final out = StringBuffer();
      if (ext == 'ods') {
        for (final row in _elements(doc, 'table-row')) {
          final cells = <String>[];
          for (final cell
              in row.childElements.where((e) => e.name.local == 'table-cell')) {
            cells.add(cell.innerText.replaceAll('\n', ' '));
          }
          if (cells.isNotEmpty) out.writeln(cells.join('\t'));
        }
      } else {
        for (final block in doc.descendants.whereType<XmlElement>()) {
          final local = block.name.local;
          if (local != 'p' && local != 'h') continue;
          final text = block.innerText.trim();
          if (text.isNotEmpty) out.writeln(text);
        }
      }
      return _normalize(out.toString());
    } catch (_) {
      throw DocumentException('无法解析文档内容');
    }
  }

  static String _extractRtfFile(String path) {
    final raw = utf8.decode(File(path).readAsBytesSync(), allowMalformed: true);
    return _normalize(_extractRtf(raw));
  }

  static String _extractRtf(String raw) {
    final out = StringBuffer();
    var i = 0;
    var depth = 0;
    var skipDepth = -1;
    final letter = RegExp(r'[a-zA-Z]');
    final digit = RegExp(r'\d');
    while (i < raw.length) {
      final c = raw[i];
      if (c == '{') {
        depth++;
        if (skipDepth == -1 &&
            i + 2 < raw.length &&
            raw[i + 1] == '\\' &&
            raw[i + 2] == '*') {
          skipDepth = depth;
        }
        i++;
        continue;
      }
      if (c == '}') {
        if (skipDepth == depth) skipDepth = -1;
        if (depth > 0) depth--;
        i++;
        continue;
      }
      if (skipDepth != -1 && depth >= skipDepth) {
        i++;
        continue;
      }
      if (c == '\\') {
        i++;
        if (i >= raw.length) break;
        final next = raw[i];
        if (next == '\\' || next == '{' || next == '}') {
          out.write(next);
          i++;
          continue;
        }
        if (next == "'") {
          if (i + 2 < raw.length) {
            final code = int.tryParse(raw.substring(i + 1, i + 3), radix: 16);
            if (code != null) out.write(String.fromCharCode(code));
            i += 3;
          } else {
            i++;
          }
          continue;
        }
        if (next == '*') {
          i++;
          continue;
        }
        if (!letter.hasMatch(next)) {
          out.write(next);
          i++;
          continue;
        }
        var j = i;
        while (j < raw.length && letter.hasMatch(raw[j])) {
          j++;
        }
        final word = raw.substring(i, j);
        while (j < raw.length && (raw[j] == '-' || digit.hasMatch(raw[j]))) {
          j++;
        }
        if (j < raw.length && raw[j] == ' ') j++;
        if (word == 'par' || word == 'line') {
          out.write('\n');
        } else if (word == 'tab') {
          out.write('\t');
        }
        i = j;
        continue;
      }
      if (c != '\r') out.write(c);
      i++;
    }
    return out.toString();
  }

  static String _extractEpub(String path) {
    final archive = _readZip(File(path).readAsBytesSync());
    final containerXml = _readArchiveText(archive, 'META-INF/container.xml');
    if (containerXml == null) throw DocumentException('无法解析 EPUB 文件');
    String? opfPath;
    try {
      final container = XmlDocument.parse(containerXml);
      final rootfile = _elements(container, 'rootfile').firstOrNull;
      opfPath = rootfile?.getAttribute('full-path');
    } catch (_) {}
    if (opfPath == null || opfPath.isEmpty) {
      throw DocumentException('无法解析 EPUB 文件');
    }
    final opfXml = _readArchiveText(archive, opfPath);
    if (opfXml == null) throw DocumentException('无法解析 EPUB 文件');
    final manifest = <String, String>{};
    final spine = <String>[];
    try {
      final opf = XmlDocument.parse(opfXml);
      for (final item in _elements(opf, 'item')) {
        final id = item.getAttribute('id');
        final href = item.getAttribute('href');
        if (id != null && href != null) manifest[id] = href;
      }
      for (final itemref in _elements(opf, 'itemref')) {
        final idref = itemref.getAttribute('idref');
        if (idref != null) spine.add(idref);
      }
    } catch (_) {
      throw DocumentException('无法解析 EPUB 文件');
    }
    final baseDir = p.posix.dirname(opfPath);
    final out = StringBuffer();
    for (final id in spine) {
      final href = manifest[id];
      if (href == null) continue;
      final cleanHref = href.split('#').first;
      final filePath = p.posix.normalize(
          baseDir == '.' ? cleanHref : p.posix.join(baseDir, cleanHref));
      final html = _readArchiveText(archive, filePath) ??
          _readArchiveText(archive, Uri.decodeFull(filePath));
      if (html == null) continue;
      final text = _htmlToText(html);
      if (text.isNotEmpty) out.writeln(text);
    }
    final result = _normalize(out.toString());
    if (result.isEmpty) throw DocumentException('EPUB 中没有可提取的文本内容');
    return result;
  }

  static String _htmlToText(String html) {
    var text = html
        .replaceAll(RegExp(r'<(script|style)[^>]*>[\s\S]*?</\1>',
            caseSensitive: false), '')
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(
            RegExp(r'</(p|div|h[1-6]|li|tr|section|article)>',
                caseSensitive: false),
            '\n')
        .replaceAll(RegExp(r'<[^>]+>'), '');
    text = text
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'");
    text = text.replaceAllMapped(RegExp(r'&#(x[0-9a-fA-F]+|\d+);'), (m) {
      final raw = m.group(1)!;
      final code = raw.startsWith('x') || raw.startsWith('X')
          ? int.tryParse(raw.substring(1), radix: 16)
          : int.tryParse(raw);
      return code == null ? '' : String.fromCharCode(code);
    });
    final lines = text
        .split('\n')
        .map((line) => line.replaceAll(RegExp(r'\s+'), ' ').trim())
        .where((line) => line.isNotEmpty)
        .toList();
    return lines.join('\n');
  }

  static String _normalize(String text) {
    return text
        .replaceAll('\r\n', '\n')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
  }
}


String _extractDocumentSync(String path, String ext) {
  switch (ext) {
    case 'doc':
    case 'xls':
    case 'ppt':
      return DocumentService._extractLegacyOffice(path, ext);
    case 'docx':
      return DocumentService._extractDocx(path);
    case 'xlsx':
      return DocumentService._extractXlsx(path);
    case 'pptx':
      return DocumentService._extractPptx(path);
    case 'odt':
    case 'ods':
    case 'odp':
      return DocumentService._extractOdf(path, ext);
    case 'rtf':
      return DocumentService._extractRtfFile(path);
    case 'epub':
      return DocumentService._extractEpub(path);
    default:
      throw DocumentException('暂不支持预览该文档格式');
  }
}
