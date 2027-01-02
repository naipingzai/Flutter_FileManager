import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../state/app_state.dart';
import '../../core/file_info_service.dart';
import '../../platform/media_playback.dart';
import '../../state/models.dart';
import '../../core/pcm_service.dart';
import '../backdrop.dart';
import '../popups/toast.dart';
import '../video_controls.dart';
import '../widgets.dart';

/// 应用内音视频播放器（media_kit / libmpv），不调用系统工具
class MediaViewerPage extends StatefulWidget {
  const MediaViewerPage({
    super.key,
    required this.entry,
    required this.kind,
    this.pcmConfig,
  });

  final FileEntry entry;
  final String kind; // video / audio
  final PcmInfo? pcmConfig; // 原始 PCM 由用户选择的格式

  @override
  State<MediaViewerPage> createState() => _MediaViewerPageState();
}

class _MediaViewerPageState extends State<MediaViewerPage>
    with WidgetsBindingObserver {
  MediaPlaybackController? _playback;
  late bool _useNative;
  String _error = '';
  bool _playingBeforePause = false;
  bool _controlsVisible = true;
  PcmInfo? _pcmInfo;
  int? _pcmChannel;
  final Map<int, double> _pcmGains = {};
  bool _preparingPcm = false;
  bool _loadingAudio = false;
  List<Float32List>? _waveform;

  bool get _isVideo => widget.kind == 'video';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final ext = widget.entry.extension;
    if (!_isVideo) {
      _loadingAudio = true;
      if (ext == 'pcm' || ext == 'raw') _pcmInfo = widget.pcmConfig;
      _playback = MediaPlaybackController.create(useNative: false);
    } else {
      _useNative = AppState.instance.settings.preferNativePlayer;
      _playback = MediaPlaybackController.create(useNative: _useNative);
    }
    _initOpen();
  }

  Future<void> _openVideo({Duration? start}) async {
    final ctrl = _playback;
    if (ctrl == null) return;
    try {
      await ctrl.open(widget.entry.path, start: start);
      _loadMediaInfo();
    } catch (e) {
      // 系统原生播放不支持该编码时，自动回退到 media_kit (mpv)
      if (_useNative && mounted) {
        setState(() => _useNative = false);
        ctrl.dispose();
        final mpv = MediaPlaybackController.create(useNative: false);
        _playback = mpv;
        try {
          await mpv.open(widget.entry.path, start: start);
          _loadMediaInfo();
          return;
        } catch (e2) {
          if (mounted) setState(() => _error = '$e2');
          return;
        }
      }
      if (mounted) setState(() => _error = '$e');
    }
  }

  Future<void> _switchEngine() async {
    if (!_isVideo) return;
    final pos = _playback?.position ?? Duration.zero;
    final wasPlaying = _playback?.playing ?? true;
    _useNative = !_useNative;
    AppState.instance.setPreferNativePlayer(_useNative);
    _playback?.dispose();
    final next = MediaPlaybackController.create(useNative: _useNative);
    setState(() => _playback = next);
    await next.open(widget.entry.path, start: pos > Duration.zero ? pos : null);
    if (!wasPlaying) await next.pause();
    if (mounted) setState(() {});
  }

  Future<void> _initOpen() async {
    if (_isVideo) {
      await _openVideo();
      return;
    }
    final ext = widget.entry.extension;
    PcmInfo? info;
    if (ext == 'wav') {
      info = await PcmService.analyze(widget.entry.path, ext);
    } else if (ext == 'pcm' || ext == 'raw') {
      info = widget.pcmConfig;
    }
    if (!mounted) return;
    if (info != null) {
      setState(() {
        _pcmInfo = info;
        _loadingAudio = true;
        _error = '';
      });
      try {
        final prepared =
            (info.isWav && _pcmChannel == null && _pcmGains.isEmpty)
            ? widget.entry.path
            : await PcmService.prepare(
                widget.entry.path,
                info,
                channel: _pcmChannel,
                gains: _pcmGains,
              );
        if (!mounted) return;
        await _playback?.open(prepared);
        _loadWaveform();
      } catch (e) {
        if (mounted) {
          setState(() {
            _loadingAudio = false;
            _error = 'PCM 读取失败：$e';
          });
        }
        return;
      }
      if (mounted) setState(() => _loadingAudio = false);
      return;
    }
    await _playback?.open(widget.entry.path);
    if (mounted) setState(() => _loadingAudio = false);
  }

  Future<void> _loadWaveform() async {
    final info = _pcmInfo;
    if (info == null) return;
    try {
      final wave = await PcmService.waveform(widget.entry.path, info);
      if (!mounted) return;
      setState(() => _waveform = wave);
    } catch (_) {}
  }

  Future<void> _loadMediaInfo() async {
    await FileInfoService.mediaInfo(widget.entry.path);
  }

  Future<void> _switchChannel(int? channel) async {
    final info = _pcmInfo;
    if (info == null || _pcmChannel == channel) return;
    final pos = _playback?.position ?? Duration.zero;
    setState(() {
      _pcmChannel = channel;
      _preparingPcm = true;
    });
    try {
      final prepared = await PcmService.prepare(
        widget.entry.path,
        info,
        channel: channel,
        gains: _pcmGains,
      );
      if (!mounted) return;
      await _playback?.open(
        prepared,
        start: pos > Duration.zero ? pos : null,
      );
      if (mounted) setState(() => _preparingPcm = false);
    } catch (e) {
      if (!mounted) return;
      setState(() => _preparingPcm = false);
      showToast(context, '切换声道失败：$e');
    }
  }

  void _pokeControls() {
    if (mounted && !_controlsVisible) {
      setState(() => _controlsVisible = true);
    }
  }

  void _toggleControls() {
    setState(() => _controlsVisible = !_controlsVisible);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final ctrl = _playback;
    if (ctrl == null) return;
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      if (ctrl.playing) {
        _playingBeforePause = true;
        ctrl.pause();
      }
    } else if (state == AppLifecycleState.resumed) {
      if (_playingBeforePause) {
        _playingBeforePause = false;
        ctrl.play();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _playback?.dispose();
    super.dispose();
  }

  void _retry() {
    setState(() {
      _error = '';
      _pcmInfo = widget.pcmConfig;
      _pcmChannel = null;
      _pcmGains.clear();
      _loadingAudio = false;
      _preparingPcm = false;
      _waveform = null;
    });
    _initOpen();
  }

  @override
  Widget build(BuildContext context) {
    return GlassDarkScope(
      dark: true,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            const MediaBackdropWidget(),
            Positioned.fill(
              child: ColoredBox(color: Colors.black.withValues(alpha: .45)),
            ),
            if (_error.isNotEmpty)
              _errorBody(context)
            else if (_isVideo)
              _videoBody(context)
            else if (_loadingAudio || _preparingPcm)
              _audioLoadingBody(context)
            else
              _audioBody(context),
            SafeArea(
              child: Align(
                alignment: Alignment.topLeft,
                child: _topBar(context),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _errorBody(BuildContext context) {
    return SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 56, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 44, color: Colors.white70),
              const SizedBox(height: 10),
              const Text(
                '播放失败',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _error,
                textAlign: TextAlign.center,
                maxLines: 5,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: Colors.white70),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 10,
                children: [
                  GlassButton(
                    icon: Icons.refresh,
                    label: '重试',
                    compact: true,
                    onPressed: _retry,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _topBar(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 7, 8, 0),
      child: Row(
        children: [
          GlassBackButton(
            icon: Icons.arrow_back,
            onPressed: () => Navigator.pop(context),
          ),
          const Spacer(),
          if (_isVideo)
            GlassChip(
              label: _useNative ? '原生播放' : 'MPV 播放',
              selected: _useNative,
              onTap: _switchEngine,
            ),
        ],
      ),
    );
  }

  Widget _videoBody(BuildContext context) {
    final ctrl = _playback;
    if (ctrl == null) {
      return const CenteredLoadingBox(label: '正在加载视频…');
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _toggleControls,
      child: StreamBuilder<({int width, int height})?>(
        stream: ctrl.videoSizeStream,
        initialData: ctrl.videoSize,
        builder: (context, snap) {
          // 进度条贴视频内容区域底部：fit contain 时计算黑边高度
          var contentBottom = 0.0;
          final vp = snap.data;
          if (vp != null && vp.width > 0 && vp.height > 0) {
            final size = MediaQuery.sizeOf(context);
            final vw = vp.width.toDouble();
            final vh = vp.height.toDouble();
            final scale = math.min(size.width / vw, size.height / vh);
            final contentH = vh * scale;
            final centerOffset = (size.height - contentH) / 2;
            contentBottom = size.height - (centerOffset + contentH);
          }
          return Stack(
            fit: StackFit.expand,
            children: [
              Positioned.fill(
                child: ctrl.buildVideoView(fit: BoxFit.contain),
              ),
              if (snap.data == null) const CenteredLoadingBox(label: '正在加载视频…'),
              Positioned(
                left: 16,
                right: 16,
                bottom: contentBottom + 12,
                child: IgnorePointer(
                  ignoring: !_controlsVisible || !ctrl.isReady,
                  child: AnimatedOpacity(
                    opacity: _controlsVisible && ctrl.isReady ? 1 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: VideoSeekControls(
                      controller: ctrl,
                      foreground: Colors.white,
                      onInteraction: _pokeControls,
                      useNativeEngine: _useNative,
                      onToggleEngine: _switchEngine,
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _audioLoadingBody(BuildContext context) {
    final info = _pcmInfo;
    return SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.only(top: 48),
          child: CenteredLoadingBox(
            label: '正在加载音频…',
            detail: info?.formatLabel,
          ),
        ),
      ),
    );
  }

  Widget _audioBody(BuildContext context) {
    final channels = _pcmInfo?.channels ?? 0;
    return SafeArea(
      child: Column(
        children: [
          Expanded(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 56, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 128,
                      height: 128,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: .10),
                        borderRadius: BorderRadius.circular(kRadiusCard),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: .16),
                        ),
                      ),
                      child: const Icon(
                        Icons.music_note_outlined,
                        size: 54,
                        color: Colors.white70,
                      ),
                    ),
                    if (_pcmInfo != null) ...[
                      const SizedBox(height: 10),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 420),
                        child: Text(
                          _pcmInfo!.formatLabel,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.white60,
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      SizedBox(width: 420, child: _waveformSection(context)),
                    ],
                    const SizedBox(height: 16),
                    SizedBox(
                      width: 420,
                      child: VideoSeekControls(
                        controller: _playback!,
                        foreground: Colors.white,
                      ),
                    ),
                    if (_pcmInfo != null && channels > 1) ...[
                      const SizedBox(height: 14),
                      SizedBox(
                        width: 420,
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _channelChip('全部', _pcmChannel == null, () {
                                _switchChannel(null);
                              }),
                              for (var i = 0; i < channels; i++) ...[
                                const SizedBox(width: 8),
                                _channelChip(
                                  channels == 2
                                      ? (i == 0 ? '左声道' : '右声道')
                                      : '声道 ${i + 1}',
                                  _pcmChannel == i,
                                  () => _switchChannel(i),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }

  /// 多通道波形：一个通道一行，点击行切换播放该通道
  Widget _waveformSection(BuildContext context) {
    final wave = _waveform;
    final info = _pcmInfo;
    if (wave == null || info == null) {
      return const SizedBox(height: 4);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var c = 0; c < wave.length; c++) _waveformRow(context, c, wave[c]),
      ],
    );
  }

  Widget _waveformRow(BuildContext context, int channel, Float32List peaks) {
    final channels = _pcmInfo?.channels ?? 1;
    final selected = _pcmChannel == channel;
    final label = channels == 2
        ? (channel == 0 ? '左声道' : '右声道')
        : '声道 ${channel + 1}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: GlassTap(
        onTap: () => _switchChannel(channel),
        child: Container(
          height: 44,
          padding: const EdgeInsets.fromLTRB(10, 4, 10, 4),
          decoration: BoxDecoration(
            color: selected
                ? Colors.white.withValues(alpha: .16)
                : Colors.white.withValues(alpha: .06),
            borderRadius: BorderRadius.circular(kRadiusButton),
            border: Border.all(
              color: selected
                  ? Colors.white.withValues(alpha: .4)
                  : Colors.white.withValues(alpha: .12),
            ),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 46,
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    color: selected ? Colors.white : Colors.white70,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: CustomPaint(
                  painter: _WaveformPainter(
                    peaks: peaks,
                    color: selected
                        ? Theme.of(context).colorScheme.primary
                        : Colors.white70,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _GainButton(
                label: _gainLabel(_pcmGains[channel]),
                selected: selected,
                onTap: () => _showGainDialog(channel),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _gainLabel(double? db) {
    if (db == null || db == 0) return '+0 dB';
    return '${db >= 0 ? '+' : ''}${db.toStringAsFixed(1)} dB';
  }

  Future<void> _showGainDialog(int channel) async {
    final controller = TextEditingController(
      text: (_pcmGains[channel] ?? 0).toStringAsFixed(1),
    );
    final ok = await showGlassDialog<bool>(
      context,
      builder: (context) => GlassDialogFrame(
        title: '声道 ${channel + 1} 增益',
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '输入增益分贝值（-24 ~ +24 dB）；0 dB 表示不增益。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 10),
            TextField(
              controller: controller,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(
                signed: true,
                decimal: true,
              ),
              decoration: const InputDecoration(
                hintText: '例如：6 或 -3.5',
                isDense: true,
              ),
            ),
          ],
        ),
        actions: Row(
          children: [
            Expanded(
              child: GlassButton(
                label: '取消',
                expand: true,
                onPressed: () => Navigator.pop(context, false),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: GlassButton(
                label: '应用增益',
                expand: true,
                accent: Theme.of(context).colorScheme.primary,
                onPressed: () => Navigator.pop(context, true),
              ),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    final value = double.tryParse(controller.text);
    if (ok != true || value == null || !mounted) return;
    final db = value.clamp(-24.0, 24.0);
    await _setGain(channel, db);
  }

  Future<void> _setGain(int channel, double db) async {
    final info = _pcmInfo;
    if (info == null || _playback == null) return;
    _pcmGains[channel] = db;
    final pos = _playback!.position;
    setState(() => _preparingPcm = true);
    try {
      final prepared = await PcmService.prepare(
        widget.entry.path,
        info,
        channel: _pcmChannel,
        gains: _pcmGains,
      );
      if (!mounted) return;
      await _playback!.open(
        prepared,
        start: pos > Duration.zero ? pos : null,
      );
      if (mounted) setState(() => _preparingPcm = false);
    } catch (e) {
      if (!mounted) return;
      setState(() => _preparingPcm = false);
      showToast(context, '设置增益失败：$e');
    }
  }

  Widget _channelChip(String label, bool selected, VoidCallback onTap) {
    return GlassChip(label: label, selected: selected, onTap: onTap);
  }
}

class _GainButton extends StatelessWidget {
  const _GainButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: '设置声道增益',
      child: GlassTap(
        scale: false,
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: BoxDecoration(
            color: selected
                ? Colors.white.withValues(alpha: .16)
                : Colors.white.withValues(alpha: .06),
            borderRadius: BorderRadius.circular(kRadiusButton),
            border: Border.all(
              color: selected
                  ? Colors.white.withValues(alpha: .40)
                  : Colors.white.withValues(alpha: .12),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.equalizer,
                size: 14,
                color: selected ? Colors.white : Colors.white70,
              ),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  color: selected ? Colors.white : Colors.white70,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 逐桶绘制 (min, max) 幅度条
class _WaveformPainter extends CustomPainter {
  const _WaveformPainter({required this.peaks, required this.color});

  final Float32List peaks;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final buckets = peaks.length ~/ 2;
    if (buckets == 0 || size.width <= 0) return;
    final paint = Paint()..color = color;
    final barW = size.width / buckets;
    final mid = size.height / 2;
    for (var i = 0; i < buckets; i++) {
      final lo = peaks[i * 2].clamp(-1.0, 1.0);
      final hi = peaks[i * 2 + 1].clamp(-1.0, 1.0);
      final y0 = mid - hi * mid;
      final y1 = mid - lo * mid;
      if (y1 - y0 < 1) {
        canvas.drawRect(
          Rect.fromLTWH(i * barW, mid - 0.5, barW.clamp(1.0, 2.0), 1),
          paint,
        );
      } else {
        canvas.drawRect(
          Rect.fromLTWH(i * barW, y0, barW.clamp(1.0, 2.0), y1 - y0),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _WaveformPainter old) =>
      old.peaks != peaks || old.color != color;
}
