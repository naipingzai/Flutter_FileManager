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
    if (!(Platform.isAndroid || Platform.isLinux)) return false;
    try {
      _lib = DynamicLibrary.open('libfilemanager_core.so');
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
    final s = fn().toDartString();
    return s;
  }

  /// 计算文件哈希；失败返回 null（调用方回退 Dart 实现）
  static String? hashFile(String path, String algorithm) {
    if (!available) return null;
    final fn = _lib!.lookupFunction<
        Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>),
        Pointer<Utf8> Function(Pointer<Utf8>, Pointer<Utf8>)>('fm_hash_file');
    final pathPtr = path.toNativeUtf8();
    final algoPtr = algorithm.toNativeUtf8();
    Pointer<Utf8> result = nullptr;
    try {
      result = fn(pathPtr, algoPtr);
      if (result == nullptr) return null;
      return result.toDartString();
    } catch (_) {
      return null;
    } finally {
      calloc.free(pathPtr);
      calloc.free(algoPtr);
      final free = _lib!
          .lookupFunction<Void Function(Pointer<Utf8>), void Function(
              Pointer<Utf8>)>('fm_free_string');
      if (result != nullptr) free(result);
    }
  }
}
