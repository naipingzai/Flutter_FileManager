import 'package:flutter/material.dart';

import '../state/app_state.dart';
import '../platform/media_playback.dart';
import 'glass.dart';

/// 液态玻璃风格视频控制条：时间进度条、媒体切换、播放控制、倍速/循环/字幕与引擎切换（原生/MPV）
class VideoSeekControls extends StatefulWidget {
  const VideoSeekControls({
    super.key,
    required this.controller,
    required this.foreground,
    this.step = 10,
    this.onInteraction,
    this.showMediaNavigation = false,
    this.onPrevious,
    this.onNext,
    this.rate = 1.0,
    this.onCycleSpeed,
    this.loop = false,
    this.onToggleLoop,
    this.subtitleOn = false,
    this.onToggleSubtitle,
    this.useNativeEngine,
    this.onToggleEngine,
  });

  final MediaPlaybackController controller;
  final Color foreground;
  final int step;
  final VoidCallback? onInteraction;
  final bool showMediaNavigation;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final double rate;
  final VoidCallback? onCycleSpeed;
  final bool loop;
  final VoidCallback? onToggleLoop;
  final bool subtitleOn;
  final VoidCallback? onToggleSubtitle;

  /// 当前是否为系统原生内核；非空时显示“原生 / MPV”切换按钮
  final bool? useNativeEngine;
  final VoidCallback? onToggleEngine;

  @override
  State<VideoSeekControls> createState() => _VideoSeekControlsState();
}

class _VideoSeekControlsState extends State<VideoSeekControls> {
  double? _dragMs;
  bool _showMs = AppState.instance.settings.showProgressMs;

  void _toggleMs() {
    setState(() => _showMs = !_showMs);
    AppState.instance.setShowProgressMs(_showMs);
  }

  void _seekTo(Duration target) {
    final dur = widget.controller.duration;
    final clamped = target < Duration.zero
        ? Duration.zero
        : (target > dur && dur > Duration.zero ? dur : target);
    widget.controller.seek(clamped);
  }

  void _seekRel(int seconds) =>
      _seekTo(widget.controller.position + Duration(seconds: seconds));

  void _poke() => widget.onInteraction?.call();

  Future<void> _togglePlay() async {
    if (widget.controller.playing) {
      await widget.controller.pause();
    } else {
      await widget.controller.play();
    }
  }

  String _formatMs(int ms) {
    if (ms < 0) ms = 0;
    final total = ms ~/ 1000;
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    String two(int v) => v.toString().padLeft(2, '0');
    final base = h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
    if (!_showMs) return base;
    final milli = (ms % 1000).toString().padLeft(3, '0');
    return '$base.$milli';
  }

  Widget _controlButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback? onTap,
    double iconSize = 26,
  }) {
    final fg = widget.foreground;
    final enabled = onTap != null;
    return Tooltip(
      message: tooltip,
      child: GlassTap(
        onTap: !enabled
            ? null
            : () {
                _poke();
                onTap();
              },
        child: SizedBox(
          width: kGlassMediaControlSize,
          height: kGlassMediaControlSize,
          child: Center(
            child: Icon(
              icon,
              size: iconSize,
              color: enabled ? fg : fg.withValues(alpha: .28),
            ),
          ),
        ),
      ),
    );
  }

  Widget _optionButton({
    required bool active,
    required VoidCallback onTap,
    IconData? icon,
    String? label,
    String tooltip = '',
  }) {
    final fg = widget.foreground;
    final child = label != null
        ? Center(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: fg.withValues(alpha: active ? 1 : .72),
              ),
            ),
          )
        : Icon(icon, size: 21, color: fg.withValues(alpha: active ? 1 : .72));
    final button = GlassTap(
      onTap: () {
        _poke();
        onTap();
      },
      child: SizedBox(
        width: kGlassMediaControlSize,
        height: kGlassMediaControlSize,
        child: child,
      ),
    );
    return tooltip.isEmpty ? button : Tooltip(message: tooltip, child: button);
  }

  Widget _playPauseButton(bool playing) {
    final fg = widget.foreground;
    return Semantics(
      button: true,
      label: playing ? '暂停' : '播放',
      child: GlassTap(
        onTap: () {
          _poke();
          _togglePlay();
        },
        child: Container(
          width: kGlassMediaPrimarySize,
          height: kGlassMediaPrimarySize,
          decoration: BoxDecoration(color: fg, shape: BoxShape.circle),
          child: Icon(
            playing ? Icons.pause : Icons.play_arrow,
            color: Colors.black.withValues(alpha: .85),
            size: 34,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final fg = widget.foreground;
    return GlassSurface(
      shape: GlassShape.panel,
      tintColor: Colors.black,
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
      child: StreamBuilder<bool>(
        stream: widget.controller.playingStream,
        initialData: widget.controller.playing,
        builder: (context, playingSnap) {
          final playing = playingSnap.data ?? false;
          return StreamBuilder<Duration>(
            stream: widget.controller.durationStream,
            initialData: widget.controller.duration,
            builder: (context, durSnap) {
              final durMs =
                  (durSnap.data ?? widget.controller.duration).inMilliseconds;
              // 媒体时长就绪后才允许显示与拖动进度；未就绪时保持空进度状态
              final ready = durMs > 0;
              return StreamBuilder<Duration>(
                stream: widget.controller.positionStream,
                initialData: widget.controller.position,
                builder: (context, posSnap) {
                  final posMs = ready
                      ? (_dragMs ??
                              (posSnap.data ?? widget.controller.position)
                                  .inMilliseconds)
                          .clamp(0, durMs)
                          .toInt()
                      : 0;
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Tooltip(
                            message: '点击切换毫秒显示',
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: _toggleMs,
                              child: SizedBox(
                                width: _showMs ? 68 : 42,
                                child: Text(
                                  ready ? _formatMs(posMs) : '--:--',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: fg.withValues(alpha: .85),
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Expanded(
                            child: SliderTheme(
                              data: SliderTheme.of(context).copyWith(
                                trackHeight: 3,
                                trackShape: const RoundedRectSliderTrackShape(),
                                thumbShape: const RoundSliderThumbShape(
                                  enabledThumbRadius: 7,
                                ),
                                overlayShape: const RoundSliderOverlayShape(
                                  overlayRadius: 14,
                                ),
                                activeTrackColor: fg,
                                inactiveTrackColor: fg.withValues(alpha: .22),
                                thumbColor: fg,
                                overlayColor: fg.withValues(alpha: .14),
                              ),
                              child: Slider(
                                value: posMs.toDouble(),
                                min: 0,
                                max: ready ? durMs.toDouble() : 1,
                                onChanged: ready
                                    ? (v) {
                                        _poke();
                                        setState(() => _dragMs = v);
                                      }
                                    : null,
                                onChangeEnd: (v) {
                                  _seekTo(Duration(milliseconds: v.round()));
                                  setState(() => _dragMs = null);
                                  _poke();
                                },
                              ),
                            ),
                          ),
                          Tooltip(
                            message: '点击切换毫秒显示',
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: _toggleMs,
                              child: SizedBox(
                                width: _showMs ? 68 : 42,
                                child: Text(
                                  durMs > 0 ? _formatMs(durMs) : '--:--',
                                  textAlign: TextAlign.right,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: fg.withValues(alpha: .85),
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          if (widget.showMediaNavigation)
                            _controlButton(
                              icon: Icons.skip_previous,
                              tooltip: '上一个',
                              onTap: widget.onPrevious,
                            ),
                          _controlButton(
                            icon: Icons.replay_10,
                            tooltip: '快退 ${widget.step} 秒',
                            onTap: () => _seekRel(-widget.step),
                          ),
                          if (widget.onCycleSpeed != null)
                            _optionButton(
                              active: widget.rate != 1.0,
                              label: '${widget.rate.toStringAsFixed(1)}x',
                              tooltip: '倍速播放',
                              onTap: widget.onCycleSpeed!,
                            ),
                          _playPauseButton(playing),
                          _controlButton(
                            icon: Icons.forward_10,
                            tooltip: '快进 ${widget.step} 秒',
                            onTap: () => _seekRel(widget.step),
                          ),
                          if (widget.onToggleLoop != null)
                            _optionButton(
                              active: widget.loop,
                              icon: Icons.repeat_one,
                              tooltip: widget.loop ? '关闭单曲循环' : '单曲循环',
                              onTap: widget.onToggleLoop!,
                            ),
                          if (widget.onToggleSubtitle != null)
                            _optionButton(
                              active: widget.subtitleOn,
                              icon: Icons.closed_caption,
                              tooltip: widget.subtitleOn ? '关闭字幕' : '加载字幕',
                              onTap: widget.onToggleSubtitle!,
                            ),
                          if (widget.onToggleEngine != null)
                            _optionButton(
                              active: widget.useNativeEngine ?? true,
                              label: (widget.useNativeEngine ?? true)
                                  ? '原生'
                                  : 'MPV',
                              tooltip: (widget.useNativeEngine ?? true)
                                  ? '当前：系统原生播放，点击切换 MPV'
                                  : '当前：MPV 播放，点击切换系统原生',
                              onTap: widget.onToggleEngine!,
                            ),
                          if (widget.showMediaNavigation)
                            _controlButton(
                              icon: Icons.skip_next,
                              tooltip: '下一个',
                              onTap: widget.onNext,
                            ),
                        ],
                      ),
                    ],
                  );
                },
              );
            },
          );
        },
      ),
    );
  }
}
