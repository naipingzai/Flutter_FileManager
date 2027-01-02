import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import '../core/file_types.dart';

/// 图片解码服务：Flutter 原生不支持的格式（HEIC / TIFF / ICO / PSD 等）
/// 统一转为 PNG 字节用于显示；内存缓存避免重复解码
class ImageService {
  ImageService._();

  static const _channel = MethodChannel('flutter_filemanager/images');
  static const _maxCacheEntries = 120;
  static final Map<String, Uint8List?> _cache = {};
  static final Map<String, Future<Uint8List?>> _pending = {};

  static String _keyOf(String path, int? targetWidth) =>
      '$path|${targetWidth ?? 0}';

  static bool hasCached(String path, {int? targetWidth}) =>
      _cache.containsKey(_keyOf(path, targetWidth));

  static Uint8List? cachedBytes(String path, {int? targetWidth}) =>
      _cache[_keyOf(path, targetWidth)];

  /// 将图片解码为 PNG 字节；失败返回 null。
  /// [targetWidth] 指定缩放后的最大宽度（0 / null 表示原尺寸）
  static Future<Uint8List?> decodeToPng(
    String path,
    String ext, {
    int? targetWidth,
  }) {
    final key = _keyOf(path, targetWidth);
    if (_cache.containsKey(key)) return Future.value(_cache[key]);
    final running = _pending[key];
    if (running != null) return running;
    final future = _decode(path, ext, targetWidth).then((bytes) {
      _cache[key] = bytes;
      _pending.remove(key);
      if (_cache.length > _maxCacheEntries) {
        _cache.remove(_cache.keys.first);
      }
      return bytes;
    }).catchError((_) {
      _pending.remove(key);
      return null;
    });
    _pending[key] = future;
    return future;
  }

  static Future<Uint8List?> _decode(
      String path, String ext, int? targetWidth) async {
    final normalizedExt = ext.toLowerCase();
    if (FileTypes.dartRasterExtensions.contains(normalizedExt)) {
      final decoded = await _decodeWithDartImage(path, targetWidth);
      if (decoded != null) return decoded;
    }
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      try {
        final data = await _channel.invokeMethod<Uint8List>(
          'decodeImage',
          {'path': path, 'maxWidth': targetWidth ?? 0},
        );
        if (data != null) return data;
      } catch (_) {}
    }
    if (!kIsWeb && Platform.isLinux) {
      final heif = _HeifBindings.tryLoad();
      if (heif != null) {
        final bytes = await Isolate.run(
          () => _decodeWithLibHeif(path, targetWidth),
        );
        if (bytes != null) return bytes;
      }
    }
    final fromFfmpeg = await _decodeWithFfmpeg(path, targetWidth);
    if (fromFfmpeg != null) return fromFfmpeg;
    return _decodeWithDartImage(path, targetWidth);
  }

  static Future<Uint8List?> _decodeWithDartImage(
      String path, int? targetWidth) async {
    try {
      final bytes = await File(path).readAsBytes();
      return await Isolate.run(
        () => _decodeDartImageBytes(bytes, path, targetWidth),
      );
    } catch (_) {
      return null;
    }
  }

  static Future<Uint8List?> _decodeWithFfmpeg(
      String path, int? targetWidth) async {
    try {
      final tmp = p.join(Directory.systemTemp.path,
          'fm_image_${DateTime.now().microsecondsSinceEpoch}.png');
      final args = <String>['-y', '-loglevel', 'error', '-i', path];
      if (targetWidth != null && targetWidth > 0) {
        args.addAll(['-vf', "scale='min($targetWidth,iw)':-1"]);
      }
      args.addAll(['-frames:v', '1', tmp]);
      final result = await Process.run('ffmpeg', args);
      final file = File(tmp);
      if (result.exitCode == 0 && file.existsSync()) {
        final bytes = await file.readAsBytes();
        try {
          file.deleteSync();
        } catch (_) {}
        return bytes;
      }
      if (file.existsSync()) file.deleteSync();
    } catch (_) {}
    return null;
  }
}

Uint8List? _decodeDartImageBytes(
    Uint8List bytes, String path, int? targetWidth) {
  try {
    var decoded = img.decodeNamedImage(path, bytes);
    decoded ??= img.decodeImage(bytes);
    if (decoded == null) return null;
    if (targetWidth != null &&
        targetWidth > 0 &&
        decoded.width > targetWidth) {
      decoded = img.copyResize(decoded, width: targetWidth);
    }
    return img.encodePng(decoded);
  } catch (_) {
    return null;
  }
}

final class _HeifError extends Struct {
  @Int32() external int code;
  @Int32() external int subcode;
  external Pointer<Utf8> message;
}

typedef _HeifAllocC = Pointer<Void> Function();
typedef _HeifAllocD = Pointer<Void> Function();
typedef _HeifReadC = _HeifError Function(
    Pointer<Void>, Pointer<Utf8>, Pointer<Void>);
typedef _HeifReadD = _HeifError Function(
    Pointer<Void>, Pointer<Utf8>, Pointer<Void>);
typedef _HeifPrimaryC = _HeifError Function(
    Pointer<Void>, Pointer<Pointer<Void>>);
typedef _HeifPrimaryD = _HeifError Function(
    Pointer<Void>, Pointer<Pointer<Void>>);
typedef _HeifDecodeC = _HeifError Function(
    Pointer<Void>, Pointer<Pointer<Void>>, Int32, Int32, Pointer<Void>);
typedef _HeifDecodeD = _HeifError Function(
    Pointer<Void>, Pointer<Pointer<Void>>, int, int, Pointer<Void>);
typedef _HeifPlaneC = Pointer<Uint8> Function(
    Pointer<Void>, Int32, Pointer<Int32>);
typedef _HeifPlaneD = Pointer<Uint8> Function(
    Pointer<Void>, int, Pointer<Int32>);
typedef _HeifDimC = Int32 Function(Pointer<Void>, Int32);
typedef _HeifDimD = int Function(Pointer<Void>, int);
typedef _HeifReleaseC = Void Function(Pointer<Void>);
typedef _HeifReleaseD = void Function(Pointer<Void>);

class _HeifBindings {
  _HeifBindings._(DynamicLibrary lib)
      : contextAlloc =
            lib.lookupFunction<_HeifAllocC, _HeifAllocD>('heif_context_alloc'),
        contextFree = lib
            .lookupFunction<_HeifReleaseC, _HeifReleaseD>('heif_context_free'),
        readFromFile = lib.lookupFunction<_HeifReadC, _HeifReadD>(
            'heif_context_read_from_file'),
        getPrimaryHandle = lib.lookupFunction<_HeifPrimaryC, _HeifPrimaryD>(
            'heif_context_get_primary_image_handle'),
        decodeImage =
            lib.lookupFunction<_HeifDecodeC, _HeifDecodeD>('heif_decode_image'),
        getPlane = lib.lookupFunction<_HeifPlaneC, _HeifPlaneD>(
            'heif_image_get_plane_readonly'),
        getWidth =
            lib.lookupFunction<_HeifDimC, _HeifDimD>('heif_image_get_width'),
        getHeight =
            lib.lookupFunction<_HeifDimC, _HeifDimD>('heif_image_get_height'),
        imageRelease =
            lib.lookupFunction<_HeifReleaseC, _HeifReleaseD>('heif_image_release'),
        handleRelease = lib.lookupFunction<_HeifReleaseC, _HeifReleaseD>(
            'heif_image_handle_release');

  final _HeifAllocD contextAlloc;
  final _HeifReleaseD contextFree;
  final _HeifReadD readFromFile;
  final _HeifPrimaryD getPrimaryHandle;
  final _HeifDecodeD decodeImage;
  final _HeifPlaneD getPlane;
  final _HeifDimD getWidth;
  final _HeifDimD getHeight;
  final _HeifReleaseD imageRelease;
  final _HeifReleaseD handleRelease;

  static _HeifBindings? _instance;
  static bool _tried = false;

  static _HeifBindings? tryLoad() {
    if (_tried) return _instance;
    _tried = true;
    try {
      _instance = _HeifBindings._(DynamicLibrary.open('libheif.so.1'));
    } catch (_) {
      _instance = null;
    }
    return _instance;
  }
}

Uint8List? _decodeWithLibHeif(String path, int? targetWidth) {
  final heif = _HeifBindings.tryLoad();
  if (heif == null) return null;
  Pointer<Void> context = nullptr;
  Pointer<Void> handle = nullptr;
  Pointer<Void> image = nullptr;
  Pointer<Utf8> nativePath = nullptr;
  final handlePtr = calloc<Pointer<Void>>();
  final imagePtr = calloc<Pointer<Void>>();
  final stridePtr = calloc<Int32>();
  try {
    context = heif.contextAlloc();
    if (context == nullptr) return null;
    nativePath = path.toNativeUtf8();
    if (heif.readFromFile(context, nativePath, nullptr).code != 0) {
      return null;
    }
    if (heif.getPrimaryHandle(context, handlePtr).code != 0) return null;
    handle = handlePtr.value;
    if (handle == nullptr) return null;
    // colorspace_RGB = 1, chroma_interleaved_RGBA = 11
    if (heif.decodeImage(handle, imagePtr, 1, 11, nullptr).code != 0) {
      return null;
    }
    image = imagePtr.value;
    if (image == nullptr) return null;
    const interleavedChannel = 10;
    final width = heif.getWidth(image, interleavedChannel);
    final height = heif.getHeight(image, interleavedChannel);
    if (width <= 0 || height <= 0) return null;
    final plane = heif.getPlane(image, interleavedChannel, stridePtr);
    final stride = stridePtr.value;
    if (plane == nullptr || stride <= 0) return null;
    final rgba = Uint8List(width * height * 4);
    final rowBytes = width * 4;
    for (var y = 0; y < height; y++) {
      final row = (plane + y * stride).asTypedList(rowBytes);
      rgba.setRange(y * rowBytes, (y + 1) * rowBytes, row);
    }
    var decoded = img.Image.fromBytes(
      width: width,
      height: height,
      bytes: rgba.buffer,
      numChannels: 4,
    );
    if (targetWidth != null && targetWidth > 0 && width > targetWidth) {
      decoded = img.copyResize(decoded, width: targetWidth);
    }
    return img.encodePng(decoded);
  } catch (_) {
    return null;
  } finally {
    if (image != nullptr) heif.imageRelease(image);
    if (handle != nullptr) heif.handleRelease(handle);
    if (context != nullptr) heif.contextFree(context);
    if (nativePath != nullptr) calloc.free(nativePath);
    calloc.free(handlePtr);
    calloc.free(imagePtr);
    calloc.free(stridePtr);
  }
}
