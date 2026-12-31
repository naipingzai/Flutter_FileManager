import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

class PcmInfo {
  const PcmInfo({
    required this.sampleRate,
    required this.bitsPerSample,
    required this.channels,
    required this.dataOffset,
    required this.dataSize,
    required this.isWav,
  });

  final int sampleRate;
  final int bitsPerSample;
  final int channels;
  final int dataOffset;
  final int dataSize;
  final bool isWav;

  int get bytesPerSample => bitsPerSample ~/ 8;
  int get frameBytes => bytesPerSample * channels;

  double get durationSeconds {
    final denom = sampleRate * channels * bytesPerSample;
    return denom <= 0 ? 0 : dataSize / denom;
  }

  String get durationText {
    final total = durationSeconds.round();
    final m = total ~/ 60;
    final s = total % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  String get formatLabel {
    final khz = sampleRate % 1000 == 0
        ? '${sampleRate ~/ 1000}kHz'
        : '${(sampleRate / 1000).toStringAsFixed(1)}kHz';
    final channelText = channels == 1
        ? '单声道'
        : channels == 2
        ? '立体声(2声道)'
        : '$channels声道';
    return '${isWav ? 'WAV' : 'PCM'} · $bitsPerSample bit · $khz · $channelText';
  }
}

/// 原始 PCM / WAV 解析与通道分离：生成可播放 WAV 缓存
class PcmService {
  PcmService._();

  static const defaultSampleRate = 44100;
  static const defaultBits = 16;
  static const defaultChannels = 2;

  static Future<PcmInfo?> analyze(String path, String ext) {
    return Isolate.run(() => _analyzePcmSync(path, ext));
  }

  /// 原始 PCM（无文件头）按用户选择的格式构造信息
  static PcmInfo rawInfo({
    required int dataSize,
    required int sampleRate,
    required int bitsPerSample,
    required int channels,
  }) {
    return PcmInfo(
      sampleRate: sampleRate,
      bitsPerSample: bitsPerSample,
      channels: channels,
      dataOffset: 0,
      dataSize: dataSize,
      isWav: false,
    );
  }

  static PcmInfo? _parseWav(File file) {
    final raf = file.openSync();
    try {
      final length = raf.lengthSync();
      if (length < 44) return null;
      raf.setPositionSync(0);
      final head = raf.readSync(12);
      if (String.fromCharCodes(head.sublist(0, 4)) != 'RIFF' ||
          String.fromCharCodes(head.sublist(8, 12)) != 'WAVE') {
        return null;
      }
      var pos = 12;
      int sampleRate = 0;
      int channels = 0;
      int bits = 0;
      int dataOffset = -1;
      int dataSize = 0;
      while (pos + 8 <= length) {
        raf.setPositionSync(pos);
        final chunk = raf.readSync(8);
        final id = String.fromCharCodes(chunk.sublist(0, 4));
        final bd = ByteData.sublistView(chunk);
        final size = bd.getUint32(4, Endian.little);
        if (id == 'fmt ' && size >= 16) {
          final fmt = raf.readSync(16);
          final f = ByteData.sublistView(fmt);
          channels = f.getUint16(2, Endian.little);
          sampleRate = f.getUint32(4, Endian.little);
          bits = f.getUint16(14, Endian.little);
        } else if (id == 'data') {
          dataOffset = pos + 8;
          dataSize = (pos + 8 + size > length) ? length - dataOffset : size;
          break;
        }
        pos += 8 + size + (size.isOdd ? 1 : 0);
      }
      if (channels <= 0 || sampleRate <= 0 || bits <= 0 || dataOffset < 0) {
        return null;
      }
      return PcmInfo(
        sampleRate: sampleRate,
        bitsPerSample: bits,
        channels: channels,
        dataOffset: dataOffset,
        dataSize: dataSize,
        isWav: true,
      );
    } catch (_) {
      return null;
    } finally {
      raf.closeSync();
    }
  }

  /// 生成可播放 WAV 路径；[channel] 为 null 表示保留全部声道，
  /// 否则为 0 开始的单独声道。[gains] 按声道应用增益（dB）。
  static Future<String> prepare(
    String path,
    PcmInfo info, {
    int? channel,
    Map<int, double> gains = const {},
  }) async {
    final gainsCopy = Map<int, double>.of(gains)
      ..removeWhere((_, value) => value == 0);
    return Isolate.run(() => _prepareSync(path, info, channel, gainsCopy));
  }

  /// 波形峰值：每个声道一行，每声道 [buckets] 组 (min, max)，取值归一化到 -1..1
  static Future<List<Float32List>> waveform(
    String path,
    PcmInfo info, {
    int buckets = 720,
  }) {
    return Isolate.run(() => _waveformSync(path, info, buckets));
  }
}

List<Float32List> _waveformSync(String path, PcmInfo info, int buckets) {
  final channels = info.channels.clamp(1, 64);
  final sampleBytes = info.bytesPerSample;
  final frameBytes = info.frameBytes;
  final result = List.generate(
    channels,
    (_) => Float32List(buckets * 2),
    growable: false,
  );
  if (frameBytes <= 0 || sampleBytes <= 0 || buckets <= 0) return result;
  final source = File(path);
  if (!source.existsSync()) return result;
  final totalFrames = info.dataSize ~/ frameBytes;
  if (totalFrames <= 0) return result;
  final framesPerBucket = totalFrames < buckets ? 1 : totalFrames ~/ buckets;
  // 按位深归一化（32 bit 支持整型与 IEEE float 两种）
  final fullScale = switch (sampleBytes) {
    1 => 128.0,
    2 => 32768.0,
    3 => 8388608.0,
    _ => 2147483648.0,
  };

  final mins = Float32List(channels);
  final maxs = Float32List(channels);

  void accumulateFrame(ByteData bd, int frame, int bucket) {
    for (var c = 0; c < channels; c++) {
      final off = frame * frameBytes + c * sampleBytes;
      double v;
      if (sampleBytes == 4) {
        final raw = bd.getInt32(off, Endian.little);
        final asFloat = bd.getFloat32(off, Endian.little);
        v = (asFloat.abs() <= 4.0 ? asFloat : raw / fullScale);
      } else if (sampleBytes == 3) {
        var raw =
            bd.getInt8(off) << 16 |
            bd.getUint8(off + 1) << 8 |
            bd.getUint8(off + 2);
        v = raw / fullScale;
      } else if (sampleBytes == 2) {
        v = bd.getInt16(off, Endian.little) / fullScale;
      } else {
        v = (bd.getUint8(off) - 128) / fullScale;
      }
      if (v < mins[c]) mins[c] = v;
      if (v > maxs[c]) maxs[c] = v;
    }
  }

  void flushBucket(int bucket) {
    for (var c = 0; c < channels; c++) {
      result[c][bucket * 2] = mins[c];
      result[c][bucket * 2 + 1] = maxs[c];
      mins[c] = 0;
      maxs[c] = 0;
    }
  }

  final raf = source.openSync();
  try {
    raf.setPositionSync(info.dataOffset);
    const chunkFrames = 8192;
    var bucket = 0;
    var inBucket = 0;
    var remaining = totalFrames;
    while (remaining > 0 && bucket < buckets) {
      final frames = remaining < chunkFrames ? remaining : chunkFrames;
      final bytes = raf.readSync(frames * frameBytes);
      final actual = bytes.length ~/ frameBytes;
      if (actual == 0) break;
      final bd = ByteData.sublistView(bytes);
      for (var i = 0; i < actual; i++) {
        accumulateFrame(bd, i, bucket);
        inBucket++;
        if (inBucket >= framesPerBucket && bucket < buckets - 1) {
          flushBucket(bucket);
          bucket++;
          inBucket = 0;
        }
      }
      remaining -= actual;
    }
    flushBucket(bucket.clamp(0, buckets - 1));
  } catch (_) {
    // 部分数据读取失败时保留已计算的峰值
  } finally {
    raf.closeSync();
  }
  return result;
}

PcmInfo? _analyzePcmSync(String path, String ext) {
  try {
    final file = File(path);
    if (!file.existsSync()) return null;
    // 原始 PCM / RAW 没有文件头，必须由用户指定采样率 / 位深 / 声道数
    if (ext == 'wav') return PcmService._parseWav(file);
  } catch (_) {}
  return null;
}

String _prepareSync(
  String path,
  PcmInfo info,
  int? channel,
  Map<int, double> gains,
) {
  final source = File(path);
  if (info.isWav && channel == null && gains.isEmpty) return path;
  final cacheDir = Directory(p.join(Directory.systemTemp.path, 'fm_pcm_cache'));
  if (!cacheDir.existsSync()) cacheDir.createSync(recursive: true);
  final gainKey = gains.keys
      .map((key) => '$key:${gains[key]!.toStringAsFixed(2)}')
      .join(',');
  final keySource =
      '$path|${source.lastModifiedSync().millisecondsSinceEpoch}|${info.sampleRate}|${info.bitsPerSample}|${info.channels}|${channel ?? -1}|$gainKey';
  final key = md5.convert(keySource.codeUnits).toString();
  final outPath = p.join(cacheDir.path, '$key.wav');
  final outFile = File(outPath);
  if (outFile.existsSync()) return outPath;

  final sampleBytes = info.bytesPerSample;
  final frameBytes = info.frameBytes;
  final outChannels = channel == null ? info.channels : 1;
  final totalFrames = frameBytes <= 0 ? 0 : info.dataSize ~/ frameBytes;
  final outputDataSize = totalFrames * sampleBytes * outChannels;
  final factors = List<double>.generate(info.channels, (index) {
    final db = gains[index] ?? 0;
    return db == 0 ? 1.0 : pow(10.0, db / 20.0).toDouble();
  });

  final raf = source.openSync();
  final out = outFile.openSync(mode: FileMode.write);
  try {
    final header = _wavHeader(
      channels: outChannels,
      sampleRate: info.sampleRate,
      bitsPerSample: info.bitsPerSample,
      dataSize: outputDataSize,
    );
    out.writeFromSync(header);
    raf.setPositionSync(info.dataOffset);
    const chunkFrames = 8192;
    var remainingFrames = totalFrames;
    while (remainingFrames > 0) {
      final frames = remainingFrames < chunkFrames
          ? remainingFrames
          : chunkFrames;
      final bytes = raf.readSync(frames * frameBytes);
      if (bytes.length < frameBytes) break;
      final actualFrames = bytes.length ~/ frameBytes;
      final src = ByteData.sublistView(bytes);
      final output = Uint8List(actualFrames * sampleBytes * outChannels);
      final outData = ByteData.sublistView(output);
      for (var frame = 0; frame < actualFrames; frame++) {
        if (channel == null) {
          for (var c = 0; c < info.channels; c++) {
            _copySample(
              outData,
              frame * frameBytes + c * sampleBytes,
              src,
              frame * frameBytes + c * sampleBytes,
              sampleBytes,
              factors[c],
            );
          }
        } else {
          _copySample(
            outData,
            frame * sampleBytes,
            src,
            frame * frameBytes + channel * sampleBytes,
            sampleBytes,
            factors[channel],
          );
        }
      }
      out.writeFromSync(output);
      remainingFrames -= actualFrames;
      if (actualFrames == 0) break;
    }
    out.flushSync();
  } finally {
    out.closeSync();
    raf.closeSync();
  }
  return outPath;
}

void _copySample(
  ByteData out,
  int outOffset,
  ByteData source,
  int sourceOffset,
  int sampleBytes,
  double factor,
) {
  if (factor == 1) {
    for (var i = 0; i < sampleBytes; i++) {
      out.setUint8(outOffset + i, source.getUint8(sourceOffset + i));
    }
    return;
  }
  if (sampleBytes == 4) {
    final asFloat = source.getFloat32(sourceOffset, Endian.little);
    final raw = source.getInt32(sourceOffset, Endian.little);
    if (asFloat.abs() <= 4.0) {
      out.setFloat32(
        outOffset,
        (asFloat * factor).clamp(-4.0, 4.0),
        Endian.little,
      );
    } else {
      out.setInt32(
        outOffset,
        (raw * factor).round().clamp(-2147483648, 2147483647),
        Endian.little,
      );
    }
    return;
  }
  if (sampleBytes == 3) {
    final raw =
        source.getInt8(sourceOffset) << 16 |
        source.getUint8(sourceOffset + 1) << 8 |
        source.getUint8(sourceOffset + 2);
    final value = (raw * factor).round().clamp(-8388608, 8388607);
    out.setInt8(outOffset, (value >> 16) & 0xFF);
    out.setUint8(outOffset + 1, (value >> 8) & 0xFF);
    out.setUint8(outOffset + 2, value & 0xFF);
    return;
  }
  if (sampleBytes == 2) {
    final value = (source.getInt16(sourceOffset, Endian.little) * factor)
        .round()
        .clamp(-32768, 32767);
    out.setInt16(outOffset, value, Endian.little);
    return;
  }
  final value = ((source.getUint8(sourceOffset) - 128) * factor + 128)
      .round()
      .clamp(0, 255);
  out.setUint8(outOffset, value);
}

Uint8List _wavHeader({
  required int channels,
  required int sampleRate,
  required int bitsPerSample,
  required int dataSize,
}) {
  final header = ByteData(44);
  void writeAscii(int offset, String value) {
    for (var i = 0; i < value.length; i++) {
      header.setUint8(offset + i, value.codeUnitAt(i));
    }
  }

  final byteRate = sampleRate * channels * (bitsPerSample ~/ 8);
  final blockAlign = channels * (bitsPerSample ~/ 8);
  writeAscii(0, 'RIFF');
  header.setUint32(4, 36 + dataSize, Endian.little);
  writeAscii(8, 'WAVE');
  writeAscii(12, 'fmt ');
  header.setUint32(16, 16, Endian.little);
  header.setUint16(20, 1, Endian.little);
  header.setUint16(22, channels, Endian.little);
  header.setUint32(24, sampleRate, Endian.little);
  header.setUint32(28, byteRate, Endian.little);
  header.setUint16(32, blockAlign, Endian.little);
  header.setUint16(34, bitsPerSample, Endian.little);
  writeAscii(36, 'data');
  header.setUint32(40, dataSize, Endian.little);
  return header.buffer.asUint8List();
}
