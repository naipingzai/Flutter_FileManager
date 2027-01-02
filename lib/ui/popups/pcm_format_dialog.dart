import 'package:flutter/material.dart';

import '../../core/file_service.dart';
import '../../state/models.dart';
import '../../core/pcm_service.dart';
import '../widgets.dart';

int _lastSampleRate = PcmService.defaultSampleRate;
int _lastBits = PcmService.defaultBits;
int _lastChannels = PcmService.defaultChannels;

const _rateOptions = <int>[8000, 16000, 22050, 32000, 44100, 48000, 96000];
const _bitOptions = <int>[8, 16, 24, 32];
const _channelOptions = <int>[1, 2, 4, 6, 8, 12, 16, 24, 32];

String _rateLabel(int rate) {
  return rate % 1000 == 0
      ? '${rate ~/ 1000} kHz'
      : '${(rate / 1000).toStringAsFixed(1)} kHz';
}

/// 原始 PCM 文件格式选择：读取前由用户指定采样率 / 位深 / 声道数
Future<PcmInfo?> showPcmFormatDialog(BuildContext context, FileEntry entry) {
  var rate = _lastSampleRate;
  var bits = _lastBits;
  var channels = _lastChannels;
  if (!_channelOptions.contains(channels)) channels = 2;
  if (!_rateOptions.contains(rate)) rate = 44100;
  if (!_bitOptions.contains(bits)) bits = 16;
  return showGlassDialog<PcmInfo>(
    context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        final info = PcmService.rawInfo(
          dataSize: entry.size,
          sampleRate: rate,
          bitsPerSample: bits,
          channels: channels,
        );
        return GlassDialogFrame(
          title: 'PCM 格式设置',
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${entry.name} · ${FileService.formatSize(entry.size)}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 10),
                _label(context, '采样率'),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final option in _rateOptions)
                      GlassChip(
                        label: _rateLabel(option),
                        selected: rate == option,
                        onTap: () => setState(() => rate = option),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                _label(context, '位深'),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final option in _bitOptions)
                      GlassChip(
                        label: '$option bit',
                        selected: bits == option,
                        onTap: () => setState(() => bits = option),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                _label(context, '声道数'),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final option in _channelOptions)
                      GlassChip(
                        label: option == 1
                            ? '单声道'
                            : (option == 2 ? '立体声 2' : '$option 声道'),
                        selected: channels == option,
                        onTap: () => setState(() => channels = option),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  '${info.formatLabel} · 预计时长 ${info.durationText}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '原始 PCM 不含文件头，请按实际录制参数选择；若预计时长明显不符，请调整采样率 / 位深 / 声道数。',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
          actions: Row(
            children: [
              Expanded(
                child: GlassButton(
                  label: '取消',
                  expand: true,
                  onPressed: () => Navigator.pop(context),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: GlassButton(
                  label: '打开',
                  expand: true,
                  accent: Theme.of(context).colorScheme.primary,
                  onPressed: () {
                    _lastSampleRate = rate;
                    _lastBits = bits;
                    _lastChannels = channels;
                    Navigator.pop(
                      context,
                      PcmService.rawInfo(
                        dataSize: entry.size,
                        sampleRate: rate,
                        bitsPerSample: bits,
                        channels: channels,
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

Widget _label(BuildContext context, String text) {
  return Text(
    text,
    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
  );
}
