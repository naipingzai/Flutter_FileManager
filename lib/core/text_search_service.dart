import 'dart:isolate';

/// 在文本中查找匹配（支持大文本在 isolate 中执行），返回匹配位置与摘要
class TextSearchService {
  TextSearchService._();

  static Future<({List<Map<String, dynamic>> matches, bool truncated})>
  findMatches(String text, String query, {int maxMatches = 500}) {
    if (query.isEmpty) {
      return Future.value((
        matches: const <Map<String, dynamic>>[],
        truncated: false,
      ));
    }
    if (text.length < 50000) {
      return Future.value(_findMatchesSync(text, query, maxMatches));
    }
    return Isolate.run(() => _findMatchesSync(text, query, maxMatches));
  }
}

({List<Map<String, dynamic>> matches, bool truncated}) _findMatchesSync(
  String text,
  String query,
  int maxMatches,
) {
  final matches = <Map<String, dynamic>>[];
  var truncated = false;
  var lineNo = 1;
  var scannedLineStart = 0;
  var index = text.indexOf(query);
  while (index >= 0) {
    if (matches.length >= maxMatches) {
      truncated = true;
      break;
    }
    while (true) {
      final nl = text.indexOf('\n', scannedLineStart);
      if (nl < 0 || nl >= index) break;
      lineNo++;
      scannedLineStart = nl + 1;
    }
    final lineStart = scannedLineStart;
    var lineEnd = text.indexOf('\n', index + query.length);
    if (lineEnd < 0) lineEnd = text.length;
    final line = text.substring(lineStart, lineEnd);
    var snippet = line;
    var matchStartInSnippet = index - lineStart;
    var matchEndInSnippet = matchStartInSnippet + query.length;
    if (line.length > 120) {
      final winStart = (matchStartInSnippet - 40).clamp(0, line.length);
      final winEnd = (matchEndInSnippet + 60).clamp(0, line.length);
      snippet = line.substring(winStart, winEnd);
      matchStartInSnippet = (matchStartInSnippet - winStart).clamp(
        0,
        snippet.length,
      );
      matchEndInSnippet = (matchEndInSnippet - winStart).clamp(
        0,
        snippet.length,
      );
      if (winStart > 0) {
        snippet = '…$snippet';
        matchStartInSnippet++;
        matchEndInSnippet++;
      }
      if (winEnd < line.length) snippet = '$snippet…';
    }
    matchStartInSnippet = matchStartInSnippet.clamp(0, snippet.length);
    matchEndInSnippet = matchEndInSnippet.clamp(
      matchStartInSnippet,
      snippet.length,
    );
    matches.add({
      'start': index,
      'end': index + query.length,
      'line': lineNo,
      'column': index - lineStart + 1,
      'snippet': snippet.replaceAll('\n', '↵'),
      'snippetStart': matchStartInSnippet,
      'snippetEnd': matchEndInSnippet,
    });
    index = text.indexOf(query, index + query.length);
  }
  return (matches: matches, truncated: truncated);
}
