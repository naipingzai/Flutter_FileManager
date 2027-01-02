import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

class PdfException implements Exception {
  PdfException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// PDF 页面渲染：Android PdfRenderer / iOS PDFKit / 桌面端 pdftoppm
class PdfService {
  PdfService._();

  static const _channel = MethodChannel('flutter_filemanager/pdf');
  static final Map<String, int> _pageCountCache = {};
  static final Map<String, Uint8List> _pageCache = {};
  static final List<_PdfRenderTask> _renderQueue = [];
  static int _activeRenders = 0;
  static const int _maxConcurrentRenders = 2;
  static const int _maxCachedPages = 48;

  static Future<int> pageCount(String path) async {
    final cached = _pageCountCache[path];
    if (cached != null) return cached;
    int? count;
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      try {
        count = await _channel.invokeMethod<int>('pageCount', {'path': path});
      } catch (_) {}
    } else {
      count = await _popplerPageCount(path);
    }
    if (count == null || count <= 0) {
      throw PdfException('无法打开 PDF 或读取页数');
    }
    _pageCountCache[path] = count;
    return count;
  }

  static Future<int?> _popplerPageCount(String path) async {
    try {
      final result = await Process.run('pdfinfo', [path]);
      if (result.exitCode == 0) {
        final match = RegExp(r'Pages:\s*(\d+)')
            .firstMatch(result.stdout.toString());
        final count = int.tryParse(match?.group(1) ?? '');
        if (count != null && count > 0) return count;
      }
    } catch (_) {}
    return null;
  }

  /// 渲染第 [pageIndex] 页（0 开始）为 PNG 字节；最多同时渲染 2 页，
  /// 排队任务可通过 [isCancelled] 跳过，快速滚动时保持界面流畅
  static Future<Uint8List?> renderPage(
    String path,
    int pageIndex, {
    int width = 1200,
    bool Function()? isCancelled,
  }) {
    final key = '$path|$pageIndex|$width';
    final cached = _pageCache[key];
    if (cached != null) return Future.value(cached);
    final task = _PdfRenderTask(
      () => _renderPageJob(path, pageIndex, width, key, isCancelled),
    );
    _renderQueue.add(task);
    _drainRenderQueue();
    return task.completer.future;
  }

  static void _drainRenderQueue() {
    while (_activeRenders < _maxConcurrentRenders && _renderQueue.isNotEmpty) {
      final task = _renderQueue.removeAt(0);
      _activeRenders++;
      task
          .run()
          .then(
            (bytes) {
              if (!task.completer.isCompleted) task.completer.complete(bytes);
            },
            onError: (Object e, StackTrace st) {
              if (!task.completer.isCompleted)
                task.completer.completeError(e, st);
            },
          )
          .whenComplete(() {
            _activeRenders--;
            _drainRenderQueue();
          });
    }
  }

  static Future<Uint8List?> _renderPageJob(
    String path,
    int pageIndex,
    int width,
    String key,
    bool Function()? isCancelled,
  ) async {
    if (isCancelled?.call() ?? false) return null;
    final cached = _pageCache[key];
    if (cached != null) return cached;
    Uint8List? bytes;
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      try {
        bytes = await _channel.invokeMethod<Uint8List>('renderPage', {
          'path': path,
          'page': pageIndex,
          'width': width,
        });
      } catch (_) {}
    } else {
      bytes = await _popplerRender(path, pageIndex, width);
    }
    if (bytes != null) {
      _pageCache[key] = bytes;
      if (_pageCache.length > _maxCachedPages) {
        _pageCache.remove(_pageCache.keys.first);
      }
    }
    return (isCancelled?.call() ?? false) ? null : bytes;
  }

  static Future<Uint8List?> _popplerRender(
    String path,
    int pageIndex,
    int width,
  ) async {
    final prefix = p.join(
      Directory.systemTemp.path,
      'fm_pdf_${DateTime.now().microsecondsSinceEpoch}_${pageIndex + 1}',
    );
    try {
      final result = await Process.run('pdftoppm', [
        '-png',
        '-singlefile',
        '-f',
        '${pageIndex + 1}',
        '-l',
        '${pageIndex + 1}',
        '-scale-to-x',
        '$width',
        '-scale-to-y',
        '-1',
        path,
        prefix,
      ]);
      final file = File('$prefix.png');
      if (result.exitCode == 0 && file.existsSync()) {
        final data = await file.readAsBytes();
        try {
          file.deleteSync();
        } catch (_) {}
        return data;
      }
      if (file.existsSync()) {
        try {
          file.deleteSync();
        } catch (_) {}
      }
    } catch (_) {}
    return null;
  }
}

class _PdfRenderTask {
  _PdfRenderTask(this.run);
  final Future<Uint8List?> Function() run;
  final Completer<Uint8List?> completer = Completer<Uint8List?>();
}
