import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui show instantiateImageCodec;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../core/file_types.dart';
import '../platform/image_service.dart';

/// 视频封面缩略图：Android / iOS 用系统抽帧（原生 channel），桌面端回退 ffmpeg；
/// 内存 + 磁盘（应用私有 thumbs 目录）双层缓存，重复浏览零开销
class ThumbService {
  ThumbService._();

  static const _channel = MethodChannel('flutter_filemanager/thumbs');
  static String _dir = '';
  static final _memory = <String, Uint8List?>{};
  static final _aspectCache = <String, double>{};

  /// 抽帧并发上限：避免列表出现大量视频时同时创建过多原生线程
  static int _active = 0;
  static final _queue = <void Function()>[];
  static const _maxConcurrent = 3;

  static Future<Uint8List?> _withLimit(
    Future<Uint8List?> Function() task,
  ) {
    final completer = Completer<Uint8List?>();
    void run() {
      _active++;
      task().then((v) {
        _active--;
        if (_queue.isNotEmpty) _queue.removeLast()();
        completer.complete(v);
      }).catchError((Object e) {
        _active--;
        if (_queue.isNotEmpty) _queue.removeLast()();
        completer.complete(null);
      });
    }

    if (_active < _maxConcurrent) {
      run();
    } else {
      _queue.add(run);
    }
    return completer.future;
  }

  /// 媒体宽高比（w/h）：图片小尺寸解码探测，视频按封面帧比例；
  /// 失败时图片按 1.0、视频按 16:9 占位
  static Future<double> aspectOf(String path) async {
    if (_aspectCache.containsKey(path)) return _aspectCache[path]!;
    final ext = FileTypes.extensionOf(path);
    if (FileTypes.isSvg(ext)) {
      _aspectCache[path] = 1.0;
      return 1.0;
    }
    var aspect = FileTypes.isVideo(ext) ? 16 / 9 : 1.0;
    try {
      Uint8List? bytes;
      if (FileTypes.isVideo(ext)) {
        bytes = await videoThumb(path);
      } else if (FileTypes.isDirectImage(ext) ||
          FileTypes.dartRasterExtensions.contains(ext)) {
        bytes = await File(path).readAsBytes();
      } else {
        bytes = await ImageService.decodeToPng(path, ext, targetWidth: 64);
      }
      if (bytes != null) {
        final codec = await ui.instantiateImageCodec(bytes, targetWidth: 32);
        final frame = await codec.getNextFrame();
        if (frame.image.height > 0) {
          aspect = frame.image.width / frame.image.height;
        }
        frame.image.dispose();
      }
    } catch (_) {}
    _aspectCache[path] = aspect;
    return aspect;
  }

  /// 内存中是否已有该视频封面结果（含生成失败）
  static bool hasCachedVideoThumb(String path) => _memory.containsKey(path);

  /// 同步读取已缓存的视频封面，未缓存返回 null
  static Uint8List? cachedVideoThumb(String path) => _memory[path];

  /// 应用启动时由 AppState.init 传入缓存目录
  static Future<void> init(String thumbsDir) async {
    _dir = thumbsDir;
    await Directory(_dir).create(recursive: true);
  }

  /// 视频封面 PNG；失败返回 null（调用方显示占位图标）
  static Future<Uint8List?> videoThumb(String path) async {
    if (_memory.containsKey(path)) return _memory[path];

    Uint8List? bytes;
    final cacheFile = _cacheFileOf(path);
    if (cacheFile != null && await cacheFile.exists()) {
      bytes = await cacheFile.readAsBytes();
    } else {
      bytes = await _withLimit(() => _generate(path));
      if (bytes != null && cacheFile != null) {
        try {
          await cacheFile.writeAsBytes(bytes, flush: true);
        } catch (_) {}
      }
    }
    _memory[path] = bytes;
    return bytes;
  }

  static File? _cacheFileOf(String path) {
    if (_dir.isEmpty) return null;
    // v2：512px 缩略尺寸，旧的全尺寸缓存不再命中
    final key = base64Url.encode(utf8.encode(path)).replaceAll('=', '');
    return File(p.join(_dir, '$key.v2.png'));
  }

  static Future<Uint8List?> _generate(String path) async {
    try {
      if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
        final data = await _channel
            .invokeMethod('videoThumb', {'path': path, 'maxWidth': 512});
        return data as Uint8List?;
      }
      // 桌面端：运行时探测 ffmpeg 抽第 0.5 秒帧
      if (!kIsWeb &&
          (Platform.isLinux || Platform.isMacOS || Platform.isWindows)) {
        final tmp = p.join(
          Directory.systemTemp.path,
          'fm_thumb_${DateTime.now().microsecondsSinceEpoch}.png',
        );
        final r = await Process.run('ffmpeg', [
          '-y',
          '-loglevel',
          'error',
          '-ss',
          '0.5',
          '-i',
          path,
          '-frames:v',
          '1',
          tmp,
        ]);
        final f = File(tmp);
        if (r.exitCode == 0 && await f.exists()) {
          final bytes = await f.readAsBytes();
          await f.delete();
          return bytes;
        }
      }
    } catch (_) {}
    return null;
  }
}
