import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// Rust 功能核心库（libfilemanager_core）的 FFI 桥接。
/// 库未编译的平台自动回退：[available] 为 false 时调用方走 Dart 实现。
class NativeCore {
  NativeCore._();

  static DynamicLibrary? _lib;
  static bool _probed = false;

  /// 库是否可用
  static bool get available => _probe();

  static bool _probe() {
    if (_probed) return _lib != null;
    _probed = true;
    try {
      if (Platform.isIOS) {
        // 静态库已链接进可执行文件
        _lib = DynamicLibrary.process();
      } else if (Platform.isAndroid || Platform.isLinux) {
        _lib = DynamicLibrary.open('libfilemanager_core.so');
      } else {
        return false;
      }
    } catch (_) {
      _lib = null;
    }
    return _lib != null;
  }

  static String? version() {
    if (!available) return null;
    final fn = _lib!
        .lookupFunction<Pointer<Utf8> Function(), Pointer<Utf8> Function()>(
            'fm_version');
    return fn().toDartString();
  }

  static String? _callString(String symbol, List<String> args) {
    if (!available) return null;
    final lib = _lib!;
    final natives = <Pointer<Utf8>>[];
    Pointer<Utf8> result = nullptr;
    try {
      for (final a in args) {
        natives.add(a.toNativeUtf8());
      }
      switch (args.length) {
        case 1:
          final fn = lib.lookupFunction<
              Pointer<Utf8> Function(Pointer<Utf8>),
              Pointer<Utf8> Function(Pointer<Utf8>)>(symbol);
          result = fn(natives[0]);
        case 2:
          final fn = lib.lookupFunction<
              Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>),
              Pointer<Utf8> Function(
                  Pointer<Utf8>, Pointer<Utf8>)>(symbol);
          result = fn(natives[0], natives[1]);
        case 3:
          final fn = lib.lookupFunction<
              Pointer<Utf8> Function(
                  Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>),
              Pointer<Utf8> Function(
                  Pointer<Utf8>, Pointer<Utf8>, Pointer<Utf8>)>(symbol);
          result = fn(natives[0], natives[1], natives[2]);
        case 4:
          final fn = lib.lookupFunction<
              Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>,
                  Pointer<Utf8>, Pointer<Utf8>),
              Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>,
                  Pointer<Utf8>, Pointer<Utf8>)>(symbol);
          result = fn(natives[0], natives[1], natives[2], natives[3]);
        default:
          return null;
      }
      if (result == nullptr) return null;
      return result.toDartString();
    } catch (_) {
      return null;
    } finally {
      for (final p in natives) {
        calloc.free(p);
      }
      _freeString(result);
    }
  }

  static void _freeString(Pointer<Utf8> ptr) {
    if (ptr == nullptr) return;
    try {
      final free = _lib!.lookupFunction<
          Void Function(Pointer<Utf8>),
          void Function(Pointer<Utf8>)>('fm_free_string');
      free(ptr);
    } catch (_) {}
  }

  /// 哈希文件；失败返回 null（调用方回退 Dart 实现）
  static String? hashFile(String path, String algorithm) =>
      _callString('fm_hash_file', [path, algorithm]);

  /// 文档文本提取；失败返回 null
  static String? docText(String path, String ext) =>
      _callString('fm_doc_text', [path, ext]);

  /// 图片尺寸探测 JSON {width,height}；失败返回 null
  static String? imageSize(String path, String ext) =>
      _callString('fm_image_size', [path, ext]);

  /// 枚举目录内容；失败返回 null
  static String? listDir(String path, {bool showHidden = false}) =>
      _callString('fm_list_dir', [path, showHidden ? '1' : '0']);

  /// 递归统计；失败返回 null
  static String? recursiveStats(String path) =>
      _callString('fm_recursive_stats', [path]);

  /// 目录树遍历；失败返回 null
  static String? search(String root, {bool showHidden = false, int max = 2000}) =>
      _callString('fm_search', [root, showHidden ? '1' : '0', '$max']);

  /// 首页最近文件扫描；失败返回 null
  static String? scanRecents(String roots, {bool showHidden = false, int max = 100}) =>
      _callString('fm_scan_recents', [roots, showHidden ? '1' : '0', '$max']);

  /// 回收站扫描；失败返回 null
  static String? scanTrash(String trashRoot) =>
      _callString('fm_scan_trash', [trashRoot]);

  /// 清理工具扫描；失败返回 null
  static String? cleanupScan(String root, String appDataRoot, String trashRoot) =>
      _callString('fm_cleanup_scan', [root, appDataRoot, trashRoot]);

  /// 收藏条目解析；失败返回 null
  static String? resolveFavorites(List<String> paths) =>
      _callString('fm_resolve_favorites', [paths.join(';')]);

  /// 文件操作（create_dir/create_file/rename/trash/restore/transfer/copy/unique）；
  /// 返回 {ok,path,error}，库不可用返回 null（调用方回退 Dart 实现）
  static ({bool ok, String path, String? error})? ops({
    required String op,
    String a = '',
    String b = '',
    String c = '',
  }) {
    final json = _callString('fm_ops', [op, a, b, c]);
    if (json == null) return null;
    try {
      final m = jsonDecode(json) as Map;
      return (
        ok: m['ok'] as bool? ?? false,
        path: m['path'] as String? ?? '',
        error: m['error'] as String?,
      );
    } catch (_) {
      return null;
    }
  }

  /// 创建压缩包；失败返回 null
  static ({bool ok, int count, String? error})? archiveCreate(
    String pathsCsv,
    String dest,
    String format,
  ) {
    final json = _callString('fm_archive_create', [pathsCsv, dest, format]);
    return _parseOkCount(json);
  }

  /// 解压；失败返回 null
  static ({bool ok, int count, String? error})? archiveExtract(
    String path,
    String dest,
  ) {
    final json = _callString('fm_archive_extract', [path, dest]);
    return _parseOkCount(json);
  }

  static ({bool ok, int count, String? error})? _parseOkCount(String? json) {
    if (json == null) return null;
    try {
      final m = jsonDecode(json) as Map;
      return (
        ok: m['ok'] as bool? ?? false,
        count: (m['count'] as num?)?.toInt() ?? 0,
        error: m['error'] as String?,
      );
    } catch (_) {
      return null;
    }
  }

  /// 列出压缩包内容 JSON；失败返回 null
  static String? archiveList(String path, String formatName) =>
      _callString('fm_archive_list', [path, formatName]);

  /// 运行系统 ffmpeg（桌面端）；返回 JSON {exit_code,stderr}，失败返回 null
  static String? ffmpeg(List<String> args) =>
      _callString('fm_ffmpeg', [args.join('\u{1F}')]);
}
