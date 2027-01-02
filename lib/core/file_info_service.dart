import 'dart:convert';
import 'dart:io';

import '../core/native/native_core.dart';

/// 文件属性增强：递归统计、哈希、图片尺寸、音视频元数据（由 Rust 核心库实现）
class FileInfoService {
  FileInfoService._();

  static final Map<String, ({DateTime at, _Stats stats})> _statsCache = {};
  static const _statsTtl = Duration(minutes: 10);

  /// 递归统计（带 10 分钟缓存，避免页面反复读盘）
  static Future<_Stats?> recursiveStatsCached(String path) async {
    final cached = _statsCache[path];
    if (cached != null &&
        DateTime.now().difference(cached.at) < _statsTtl) {
      return cached.stats;
    }
    try {
      final s = await recursiveStats(path);
      _statsCache[path] = (at: DateTime.now(), stats: s);
      return s;
    } catch (_) {
      return null;
    }
  }

  static Future<({int size, int files, int dirs})> recursiveStats(
      String path) async {
    final nativeJson = NativeCore.recursiveStats(path);
    if (nativeJson == null) {
      return (size: 0, files: 0, dirs: 0);
    }
    final m = jsonDecode(nativeJson) as Map;
    return (
      size: (m['size'] as num?)?.toInt() ?? 0,
      files: (m['files'] as num?)?.toInt() ?? 0,
      dirs: (m['dirs'] as num?)?.toInt() ?? 0,
    );
  }

  static Future<String> hashFile(String path, String algorithm) async {
    final native = NativeCore.hashFile(path, algorithm);
    if (native != null) return native;
    return '核心库不可用';
  }

  static Future<({int width, int height})?> imageSize(
      String path, String ext) async {
    final native = NativeCore.imageSize(path, ext);
    if (native == null) return null;
    final m = jsonDecode(native) as Map;
    return (
      width: (m['width'] as num?)?.toInt() ?? 0,
      height: (m['height'] as num?)?.toInt() ?? 0,
    );
  }

  /// 桌面端使用 ffprobe 读取音视频时长、分辨率与编码
  static Future<Map<String, String>?> mediaInfo(String path) async {
    if (Platform.isAndroid || Platform.isIOS) return null;
    try {
      final result = await Process.run('ffprobe', [
        '-v',
        'error',
        '-show_entries',
        'format=duration,format_name,bit_rate:stream=codec_type,codec_name,width,height,sample_rate,channels,bit_rate',
        '-of',
        'json',
        path,
      ]);
      if (result.exitCode != 0) return null;
      final data = jsonDecode(result.stdout.toString()) as Map;
      final info = <String, String>{};
      final format = data['format'];
      if (format is Map) {
        if (format['duration'] != null) {
          final seconds = double.tryParse(format['duration'].toString());
          if (seconds != null) info['时长'] = _formatDuration(seconds);
        }
        if (format['format_name'] != null) {
          info['格式'] = format['format_name'].toString().split(',').first;
        }
        if (format['bit_rate'] != null) {
          final bps = int.tryParse(format['bit_rate'].toString());
          if (bps != null && bps > 0) {
            info['码率'] = '${(bps / 1000).toStringAsFixed(0)} kbps';
          }
        }
      }
      final streams = data['streams'];
      if (streams is List) {
        for (final stream in streams.whereType<Map>()) {
          final type = stream['codec_type']?.toString() ?? '';
          final codec = stream['codec_name']?.toString() ?? '';
          if (type == 'video' && !info.containsKey('视频编码')) {
            final w = stream['width'];
            final h = stream['height'];
            info['视频编码'] = codec;
            if (w != null && h != null) info['分辨率'] = '${w}×$h';
          } else if (type == 'audio' && !info.containsKey('音频编码')) {
            info['音频编码'] = codec;
            if (stream['sample_rate'] != null) {
              final hz = int.tryParse(stream['sample_rate'].toString());
              if (hz != null) {
                info['采样率'] = hz % 1000 == 0
                    ? '${hz ~/ 1000} kHz'
                    : '${(hz / 1000).toStringAsFixed(1)} kHz';
              }
            }
            if (stream['channels'] != null) {
              info['声道'] = '${stream['channels']} 声道';
            }
          }
        }
      }
      return info;
    } catch (_) {
      return null;
    }
  }

  static String _formatDuration(double seconds) {
    final total = seconds.round();
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    String two(int v) => v.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
  }
}

typedef _Stats = ({int size, int files, int dirs});
