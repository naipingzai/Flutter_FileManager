import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:ffmpeg_kit_flutter_new/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new/return_code.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import 'file_service.dart';
import 'file_types.dart';
import 'image_service.dart';
import 'operation_history.dart';
import 'models.dart';

class ConversionException implements Exception {
  ConversionException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// 文件格式转换：图片跨平台转 JPG / PNG / WebP / BMP / TIFF / GIF / TGA / ICO；
/// 音视频在桌面端调用 ffmpeg 转换
class ConversionService {
  ConversionService._();

  static const imageTargets = [
    'jpg',
    'png',
    'webp',
    'bmp',
    'tiff',
    'gif',
    'tga',
    'ico',
  ];
  static const videoTargets = [
    'mp4',
    'mkv',
    'webm',
    'mov',
    'avi',
    'gif',
    'mp3',
    'wav',
    'aac',
    'flac',
    'm4a',
    'ogg',
    'opus',
  ];
  static const audioTargets = [
    'mp3',
    'wav',
    'aac',
    'flac',
    'm4a',
    'ogg',
    'opus',
  ];

  /// 桌面端使用系统 ffmpeg；移动端内置 ffmpeg（ffmpeg_kit_flutter_new）
  static bool get _hasFfmpeg => true;
  static bool get _isMobile => Platform.isAndroid || Platform.isIOS;

  static bool _sameFormat(String a, String b) {
    if (a == b) return true;
    const jpeg = {'jpg', 'jpeg'};
    return jpeg.contains(a) && jpeg.contains(b);
  }

  /// 该文件支持转换的目标格式列表；空表示不支持
  static List<String> targetsFor(FileEntry entry) {
    final ext = entry.extension;
    if (FileTypes.isImage(ext)) {
      if (FileTypes.isSvg(ext) && !_hasFfmpeg) return const [];
      return imageTargets.where((t) => !_sameFormat(ext, t)).toList();
    }
    if (FileTypes.isVideo(ext)) {
      return videoTargets.where((t) => t != ext).toList();
    }
    if (FileTypes.isAudio(ext)) {
      return audioTargets.where((t) => t != ext).toList();
    }
    return const [];
  }

  static Future<String> convert(
    String path,
    String target, {
    bool lossless = true,
    void Function(int done, int total)? onProgress,
  }) async {
    final ext = FileTypes.extensionOf(path);
    final normalizedTarget = target.toLowerCase();
    final dir = p.dirname(path);
    final base = p.basenameWithoutExtension(path);
    final dest = FileService.uniqueChildPath(dir, '$base.$normalizedTarget');
    onProgress?.call(0, 0);

    if (FileTypes.isImage(ext)) {
      if (FileTypes.isSvg(ext)) {
        if (!_hasFfmpeg) {
          throw ConversionException('当前平台不支持 SVG 格式转换');
        }
        await _runFfmpeg(
          path,
          dest,
          normalizedTarget,
          lossless: false,
          audioOnly: false,
        );
      } else {
        final pngBytes = await ImageService.decodeToPng(path, ext);
        if (pngBytes == null) throw ConversionException('无法解码源图片');
        final bytes = await Isolate.run(
          () => _encodeImage(pngBytes, normalizedTarget, lossless),
        );
        if (bytes == null) throw ConversionException('无法编码为目标格式');
        await File(dest).writeAsBytes(bytes, flush: true);
      }
      onProgress?.call(1, 1);
      FileService.invalidateDir(dir);
      OperationHistory.instance.record(
        UndoAction(
          kind: 'delete',
          title: '转换 ${p.basename(path)} → ${p.basename(dest)}',
          from: path,
          to: dest,
          time: DateTime.now(),
        ),
      );
      return dest;
    }

    if (FileTypes.isVideo(ext) || FileTypes.isAudio(ext)) {
      // 移动端优先走原生无损通道（mp4/m4a/wav 直封装，秒转）；
      // 其余目标走内置 ffmpeg 转码，能力与桌面端一致
      final nativeTarget = _isMobile &&
          (normalizedTarget == 'mp4' ||
              normalizedTarget == 'm4a' ||
              normalizedTarget == 'wav');
      if (nativeTarget) {
        await _convertMobile(path, dest, normalizedTarget);
      } else {
        await _runFfmpeg(
          path,
          dest,
          normalizedTarget,
          lossless: lossless,
          audioOnly:
              FileTypes.isAudio(ext) || audioTargets.contains(normalizedTarget),
        );
      }
      onProgress?.call(1, 1);
      FileService.invalidateDir(dir);
      OperationHistory.instance.record(
        UndoAction(
          kind: 'delete',
          title: '转换 ${p.basename(path)} → ${p.basename(dest)}',
          from: path,
          to: dest,
          time: DateTime.now(),
        ),
      );
      return dest;
    }

    throw ConversionException('该文件类型暂不支持格式转换');
  }

  static const _mediaChannel = MethodChannel('flutter_filemanager/media');

  /// 移动端无损重封装：视频→MP4、提取音轨→M4A（原生 MediaExtractor/MediaMuxer）
  static Future<void> _convertMobile(
    String path,
    String dest,
    String target,
  ) async {
    try {
      await _mediaChannel.invokeMethod('convertMedia', {
        'path': path,
        'dest': dest,
        'target': target,
      });
    } on PlatformException catch (e) {
      throw ConversionException(e.message ?? '转换失败');
    }
  }

  static Future<void> _runFfmpeg(
    String src,
    String dest,
    String target, {
    required bool lossless,
    required bool audioOnly,
  }) async {
    final args = <String>['-y', '-loglevel', 'error', '-i', src];
    final wavTarget = target == 'wav';
    if (lossless) {
      if (target == 'gif') {
        throw ConversionException('GIF 不支持无损转换，请关闭无损模式重试');
      }
      if (audioOnly) {
        args.add('-vn');
        if (wavTarget) {
          args.addAll(['-c:a', 'pcm_s16le']);
        } else {
          args.addAll(['-c:a', 'copy']);
        }
      } else {
        args.addAll(['-map', '0:v?', '-map', '0:a?', '-c', 'copy']);
      }
    } else if (target == 'gif') {
      args.addAll(['-vf', 'fps=12,scale=480:-1:flags=lanczos']);
    } else if (audioOnly) {
      args.add('-vn');
      if (wavTarget) args.addAll(['-c:a', 'pcm_s16le']);
    }
    args.add(dest);
    if (_isMobile) {
      // Android / iOS：内置 ffmpeg（ffmpeg_kit_flutter_new），与桌面同一套参数
      final session = await FFmpegKit.executeWithArguments(args);
      final code = await session.getReturnCode();
      if (!ReturnCode.isSuccess(code)) {
        final logs = await session.getAllLogsAsString();
        final msg = (logs ?? '').trim();
        final partial = File(dest);
        if (partial.existsSync()) {
          try {
            partial.deleteSync();
          } catch (_) {}
        }
        throw ConversionException(
          msg.isEmpty ? '内置 ffmpeg 转换失败' : '转换失败：$msg',
        );
      }
      return;
    }
    try {
      final result = await Process.run('ffmpeg', args);
      if (result.exitCode != 0 || !File(dest).existsSync()) {
        final partial = File(dest);
        if (partial.existsSync()) {
          try {
            partial.deleteSync();
          } catch (_) {}
        }
        final msg = result.stderr.toString().trim();
        if (lossless) {
          throw ConversionException(
            '无损转换失败（目标格式可能不支持源编码，可关闭无损模式重试）'
            '${msg.isEmpty ? '' : '：$msg'}',
          );
        }
        throw ConversionException(
          msg.isEmpty ? 'ffmpeg 转换失败' : 'ffmpeg 转换失败：$msg',
        );
      }
    } on ProcessException {
      throw ConversionException('未找到 ffmpeg，无法转换该格式');
    }
  }
}

Uint8List? _encodeImage(Uint8List pngBytes, String target, bool lossless) {
  try {
    final decoded = img.decodePng(pngBytes) ?? img.decodeImage(pngBytes);
    if (decoded == null) return null;
    switch (target) {
      case 'jpg':
      case 'jpeg':
        return img.encodeJpg(decoded, quality: 92);
      case 'png':
        return img.encodePng(decoded);
      case 'webp':
        return img.encodeWebP(decoded, lossless: lossless, quality: 90);
      case 'bmp':
        return img.encodeBmp(decoded);
      case 'tiff':
        return img.encodeTiff(decoded);
      case 'gif':
        return img.encodeGif(decoded);
      case 'tga':
        return img.encodeTga(decoded);
      case 'ico':
        return img.encodeIco(decoded);
      default:
        return null;
    }
  } catch (_) {
    return null;
  }
}
