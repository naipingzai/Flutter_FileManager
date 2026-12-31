import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

/// 文本 / Markdown 文件内容：在后台 isolate 读取、解码并归一化换行符
typedef TextFileContent = ({
  String text,
  String encoding,
  String lineEnding,
  bool truncated,
});

/// 文本文件异步读写：文件读取、编码解码与换行转换都在 isolate 中完成，
/// 避免大文件（最多 1~2 MB）阻塞 UI 线程。
class TextFileService {
  TextFileService._();

  static Future<TextFileContent> read(String path, {required int maxBytes}) {
    return Isolate.run(() => _readTextFileSync(path, maxBytes));
  }

  /// 同步读取（仅在后台 isolate 内调用）；UI 线程禁止直接调用。
  static TextFileContent readSync(String path, {required int maxBytes}) =>
      _readTextFileSync(path, maxBytes);

  static Future<List<int>> encode(
    String text, {
    required String encoding,
    required String lineEnding,
  }) {
    return Isolate.run(
      () => _encodeTextSync(text, encoding: encoding, lineEnding: lineEnding),
    );
  }
}

TextFileContent _readTextFileSync(String path, int maxBytes) {
  final raf = File(path).openSync();
  List<int> bytes;
  int length;
  try {
    length = raf.lengthSync();
    raf.setPositionSync(0);
    bytes = raf.readSync(length > maxBytes ? maxBytes : length);
  } finally {
    raf.closeSync();
  }
  final truncated = length > maxBytes;
  final slice = bytes;
  var encoding = 'utf8';
  var text = '';
  if (slice.length >= 2 && slice[0] == 0xFF && slice[1] == 0xFE) {
    encoding = 'utf16le';
    text = _decodeUtf16(slice.sublist(2), littleEndian: true);
  } else if (slice.length >= 2 && slice[0] == 0xFE && slice[1] == 0xFF) {
    encoding = 'utf16be';
    text = _decodeUtf16(slice.sublist(2), littleEndian: false);
  } else {
    final start =
        slice.length >= 3 &&
            slice[0] == 0xEF &&
            slice[1] == 0xBB &&
            slice[2] == 0xBF
        ? 3
        : 0;
    text = utf8.decode(slice.sublist(start), allowMalformed: true);
  }
  final lineEnding = text.contains('\r\n') ? '\r\n' : '\n';
  text = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  return (
    text: text,
    encoding: encoding,
    lineEnding: lineEnding,
    truncated: truncated,
  );
}

String _decodeUtf16(List<int> bytes, {required bool littleEndian}) {
  final codes = <int>[];
  for (var i = 0; i + 1 < bytes.length; i += 2) {
    final a = bytes[i];
    final b = bytes[i + 1];
    codes.add(littleEndian ? (a | (b << 8)) : ((a << 8) | b));
  }
  return String.fromCharCodes(codes);
}

List<int> _encodeTextSync(
  String text, {
  required String encoding,
  required String lineEnding,
}) {
  final data = lineEnding == '\r\n' ? text.replaceAll('\n', '\r\n') : text;
  if (encoding == 'utf16le') {
    final out = <int>[0xFF, 0xFE];
    for (final unit in data.codeUnits) {
      out
        ..add(unit & 0xFF)
        ..add((unit >> 8) & 0xFF);
    }
    return out;
  }
  if (encoding == 'utf16be') {
    final out = <int>[0xFE, 0xFF];
    for (final unit in data.codeUnits) {
      out
        ..add((unit >> 8) & 0xFF)
        ..add(unit & 0xFF);
    }
    return out;
  }
  return utf8.encode(data);
}
