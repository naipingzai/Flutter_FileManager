import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../state/app_state.dart';
import '../../platform/media_playback.dart';
import '../../state/models.dart';
import '../app_image.dart';
import '../backdrop.dart';
import '../video_controls.dart';
import '../widgets.dart';
import 'file_open.dart';

/// 全屏媒体查看：与下载器详情页全屏显示一致——
/// 黑底全屏居中展示媒体，左右滑动切换上一个 / 下一个，
/// 拖拽缩放，点击退出；视频显示统一播放控制条（点击切换显隐）
class MediaFeedPage extends StatefulWidget {
  const MediaFeedPage({
    super.key,
    required this.entries,
    this.initialIndex = 0,
  });

  final List<FileEntry> entries;
  final int initialIndex;

  @override
  State<MediaFeedPage> createState() => _MediaFeedPageState();
}

class _MediaFeedPageState extends State<MediaFeedPage> {
  static const _stripExtent = 56.0;
  // 顶行媒体条：与返回按钮同高对齐
  static const _stripBarHeight = 36.0;
  static const _stripThumbSize = 26.0;
  late final PageController _pageCtrl;
  final _stripCtrl = ScrollController();
  int _index = 0;
  bool _chromeVisible = true;
  late bool _useNative;
  int _engineEpoch = 0;

  FileEntry? get _currentEntry =>
      widget.entries.isEmpty
          ? null
          : widget.entries[_index.clamp(0, widget.entries.length - 1)];

  @override
  void initState() {
    super.initState();
    _useNative = AppState.instance.settings.preferNativePlayer;
    _index = widget.initialIndex.clamp(0, widget.entries.length - 1);
    _pageCtrl = PageController(initialPage: _index);
    WidgetsBinding.instance.addPostFrameCallback((_) => _centerStrip(_index));
  }

  void _switchEngine() {
    final next = !_useNative;
    setState(() {
      _useNative = next;
      _engineEpoch++;
    });
    AppState.instance.setPreferNativePlayer(next);
  }

  void _toggleChrome() {
    setState(() => _chromeVisible = !_chromeVisible);
  }

  @override
  void dispose() {
    _pageCtrl.dispose();
    _stripCtrl.dispose();
    super.dispose();
  }

  void _onPageChanged(int i) {
    setState(() => _index = i);
    _centerStrip(i);
  }

  void _jumpTo(int i) {
    if (i == _index) return;
    _pageCtrl.animateToPage(
      i,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  void _centerStrip(int index) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_stripCtrl.hasClients) return;
      final pos = _stripCtrl.position;
      final target =
          (index * _stripExtent + _stripExtent / 2 - pos.viewportDimension / 2)
              .clamp(0.0, pos.maxScrollExtent)
              .toDouble();
      _stripCtrl.animateTo(
        target,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOut,
      );
    });
  }

  Widget _buildStrip(BuildContext context) {
    return GlassSurface(
      shape: GlassShape.pill,
      height: _stripBarHeight,
      padding: const EdgeInsets.all(5),
      child: SizedBox(
        height: _stripThumbSize,
        child: ListView.builder(
          controller: _stripCtrl,
          scrollDirection: Axis.horizontal,
          itemExtent: _stripExtent,
          padding: EdgeInsets.zero,
          itemCount: widget.entries.length,
          itemBuilder: (context, i) {
            final entry = widget.entries[i];
            final active = i == _index;
            // 内容圆角与胶囊框保持一致：缩略图圆角 = 胶囊内圆角
            final thumb = ClipRRect(
              borderRadius: BorderRadius.circular(_stripThumbSize / 2),
              child: EntryThumbnail(
                entry: entry,
                width: _stripThumbSize,
                height: _stripThumbSize,
                cover: true,
                cornerRadius: 0,
              ),
            );
            final framed = active
                ? ClipRRect(
                    borderRadius: BorderRadius.circular(_stripThumbSize / 2),
                    child: Container(
                      decoration: BoxDecoration(
                        border: Border.all(color: Colors.white, width: 2),
                        borderRadius: BorderRadius.circular(
                          _stripThumbSize / 2,
                        ),
                      ),
                      padding: const EdgeInsets.all(2),
                      child: thumb,
                    ),
                  )
                : Padding(
                    padding: const EdgeInsets.all(2),
                    child: thumb,
                  );
            return Center(
              child: GlassTap(
                scale: false,
                onTap: () => _jumpTo(i),
                child: framed,
              ),
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final showStrip =
        AppState.instance.settings.showMediaStrip && widget.entries.length > 1;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () {
          Navigator.of(context).maybePop();
        },
      },
      child: Focus(
        autofocus: true,
        child: GlassDarkScope(
          dark: true,
          child: Scaffold(
            backgroundColor: Colors.black,
            body: Stack(
              children: [
                const Positioned.fill(child: MediaBackdropWidget()),
                Positioned.fill(
                  child: PageView.builder(
                    scrollDirection: Axis.horizontal,
                    controller: _pageCtrl,
                    itemCount: widget.entries.length,
                    onPageChanged: _onPageChanged,
                    itemBuilder: (context, i) {
                      final entry = widget.entries[i];
                      final page =
                          FileOpenService.kindOf(entry.extension) == 'video'
                          ? _VideoPageView(
                              key: ValueKey('${entry.path}|$_useNative|$_engineEpoch'),
                              entry: entry,
                              active: i == _index,
                              useNative: _useNative,
                              chromeVisible: _chromeVisible,
                              onToggleChrome: _toggleChrome,
                              onFallbackToMpv: _switchEngine,
                              showNavigation: widget.entries.length > 1,
                              onPrevious: i > 0 ? () => _jumpTo(i - 1) : null,
                              onNext: i < widget.entries.length - 1
                                  ? () => _jumpTo(i + 1)
                                  : null,
                            )
                          : _ImagePageView(
                              key: ValueKey(entry.path),
                              entry: entry,
                              chromeVisible: _chromeVisible,
                              onToggleChrome: _toggleChrome,
                            );
                      return AnimatedBuilder(
                        animation: _pageCtrl,
                        child: page,
                        builder: (context, child) {
                          double delta = 0;
                          if (_pageCtrl.hasClients &&
                              _pageCtrl.position.haveDimensions) {
                            final current = _pageCtrl.page ?? _index.toDouble();
                            delta = (current - i)
                                .abs()
                                .clamp(0.0, 1.0)
                                .toDouble();
                          }
                          final t = 1.0 - delta;
                          return Opacity(
                            opacity: 0.2 + 0.8 * t,
                            child: Transform.scale(
                              scale: 0.94 + 0.06 * t,
                              child: child,
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
                Positioned(
                  left: kGlassPageBarInset,
                  right: 12,
                  top: MediaQuery.paddingOf(context).top + 7,
                  child: AnimatedOpacity(
                    opacity: _chromeVisible ? 1 : 0,
                    duration: const Duration(milliseconds: 180),
                    child: IgnorePointer(
                      ignoring: !_chromeVisible,
                      child: Row(
                        children: [
                          // 关闭按钮独立玻璃框
                          GlassBackButton(
                            icon: Icons.close,
                            tooltip: '关闭',
                            onPressed: () => Navigator.of(context).maybePop(),
                          ),
                          const SizedBox(width: 10),
                          // 媒体列表独立玻璃框：占返回按钮右侧至屏幕右缘
                          Expanded(
                            child: showStrip
                                ? _buildStrip(context)
                                : const SizedBox.shrink(),
                          ),
                          // 播放引擎切换（仅当前是视频时显示）
                          if (_currentEntry != null &&
                              FileOpenService.kindOf(
                                    _currentEntry!.extension,
                                  ) ==
                                  'video')
                            Padding(
                              padding: const EdgeInsets.only(left: 10),
                              child: GlassChip(
                                label: _useNative ? '原生' : 'MPV',
                                selected: _useNative,
                                onTap: _switchEngine,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 图片：黑底居中，拖拽缩放，点击退出
class _ImagePageView extends StatelessWidget {
  const _ImagePageView({
    super.key,
    required this.entry,
    required this.chromeVisible,
    required this.onToggleChrome,
  });

  final FileEntry entry;
  final bool chromeVisible;
  final VoidCallback onToggleChrome;

  @override
  Widget build(BuildContext context) {
    return ZoomableMedia(
      onTap: onToggleChrome,
      child: Center(
        child: AppImage(
          path: entry.path,
          ext: entry.extension,
          fit: BoxFit.contain,
          cacheWidth: 1600,
          placeholder: const CenteredLoadingBox(label: '正在加载图片…'),
          errorBuilder: (_, __, ___) => const Icon(
            Icons.broken_image_outlined,
            size: 48,
            color: Colors.white38,
          ),
        ),
      ),
    );
  }
}

/// 视频：双引擎播放（系统原生优先，可切换 media_kit / mpv，失败自动回退）
class _VideoPageView extends StatefulWidget {
  const _VideoPageView({
    super.key,
    required this.entry,
    required this.active,
    required this.useNative,
    required this.chromeVisible,
    required this.onToggleChrome,
    this.onFallbackToMpv,
    this.showNavigation = false,
    this.onPrevious,
    this.onNext,
  });

  final FileEntry entry;
  final bool active;
  final bool useNative;
  final bool chromeVisible;
  final VoidCallback onToggleChrome;
  final VoidCallback? onFallbackToMpv;
  final bool showNavigation;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  @override
  State<_VideoPageView> createState() => _VideoPageViewState();
}

class _VideoPageViewState extends State<_VideoPageView>
    with WidgetsBindingObserver {
  late final MediaPlaybackController _ctrl;
  bool _opened = false;
  bool _playingBeforePause = false;
  bool _pausedByDeactivation = false;
  bool _controlsVisible = true;
  bool _loop = false;
  bool _subtitleOn = false;
  double _rate = 1.0;
  String? _subtitlePath;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ctrl = MediaPlaybackController.create(useNative: widget.useNative);
    if (widget.active) _open();
  }

  @override
  void didUpdateWidget(_VideoPageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active) {
      if (!_opened) {
        _open();
      } else if (_pausedByDeactivation) {
        _pausedByDeactivation = false;
        final saved =
            AppState.instance.videoPosition(widget.entry.path) ?? 0;
        final posMs = _ctrl.position.inMilliseconds;
        if (saved > 0 && (posMs - saved).abs() > 1500) {
          _ctrl.seek(Duration(milliseconds: saved));
        }
        _ctrl.play();
      }
      return;
    }
    if (_opened) {
      _savePosition();
      if (_ctrl.playing) {
        _pausedByDeactivation = true;
        _ctrl.pause();
      }
    }
  }

  void _savePosition() {
    final snap = _ctrl.snapshotPosition();
    final durMs = snap.durationMs;
    final posMs = snap.positionMs;
    final saveMs = (durMs > 0 && durMs - posMs < 3000) ? 0 : posMs;
    if (posMs > 0) {
      AppState.instance.saveVideoPosition(widget.entry.path, saveMs);
    }
  }

  Future<void> _open() async {
    if (_opened) return;
    _opened = true;
    final savedMs = AppState.instance.videoPosition(widget.entry.path) ?? 0;
    final sub = await _findSubtitlePath();
    if (!mounted || !widget.active) return;
    try {
      await _ctrl.open(
        widget.entry.path,
        start: savedMs > 0 ? Duration(milliseconds: savedMs) : null,
        rate: _rate,
        loop: _loop,
        subtitlePath: sub,
      );
      if (mounted) setState(() {});
    } catch (_) {
      // 系统原生播放器不支持该编码时，自动回退到 media_kit (mpv)
      if (widget.useNative && mounted) {
        widget.onFallbackToMpv?.call();
      }
    }
  }

  Future<String?> _findSubtitlePath() async {
    final dir = p.dirname(widget.entry.path);
    final base = p.basenameWithoutExtension(widget.entry.path);
    for (final ext in ['srt', 'vtt', 'ass', 'ssa']) {
      final file = File(p.join(dir, '$base.$ext'));
      if (!await file.exists()) continue;
      if (!mounted) return null;
      setState(() {
        _subtitlePath = file.path;
        _subtitleOn = true;
      });
      return file.path;
    }
    return null;
  }

  void _cycleSpeed() {
    const speeds = [0.5, 1.0, 1.5, 2.0];
    final index = speeds.indexOf(_rate);
    final next = speeds[(index + 1) % speeds.length];
    setState(() => _rate = next);
    _ctrl.setRate(next);
  }

  void _toggleLoop() {
    setState(() => _loop = !_loop);
    _ctrl.setLoop(_loop);
  }

  void _toggleSubtitle() {
    final path = _subtitlePath;
    if (path == null) return;
    setState(() => _subtitleOn = !_subtitleOn);
    _ctrl.setSubtitleFile(_subtitleOn ? path : null);
  }

  void _pokeControls() {
    if (mounted && !_controlsVisible) {
      setState(() => _controlsVisible = true);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_opened) return;
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      if (_ctrl.playing) {
        _playingBeforePause = true;
        _ctrl.pause();
      }
    } else if (state == AppLifecycleState.resumed) {
      if (_playingBeforePause) {
        _playingBeforePause = false;
        if (widget.active) _ctrl.play();
      }
    }
  }

  @override
  void dispose() {
    if (_opened) _savePosition();
    _ctrl.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_opened) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onToggleChrome,
        child: const CenteredLoadingBox(label: '正在加载视频…'),
      );
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onToggleChrome,
      child: StreamBuilder<({int width, int height})?>(
        stream: _ctrl.videoSizeStream,
        initialData: _ctrl.videoSize,
        builder: (context, snap) {
          final loaded = _ctrl.isReady || snap.data != null;
          // 进度条贴视频内容区域底部（fit contain 时的实际显示范围）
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
                child: _ctrl.buildVideoView(fit: BoxFit.contain),
              ),
              if (!loaded) const CenteredLoadingBox(label: '正在加载视频…'),
              Positioned(
                left: 16,
                right: 16,
                bottom: contentBottom + 12,
                child: IgnorePointer(
                  ignoring: !loaded ||
                      !widget.active ||
                      !widget.chromeVisible ||
                      !_controlsVisible,
                  child: AnimatedOpacity(
                    opacity: loaded &&
                            widget.active &&
                            widget.chromeVisible &&
                            _controlsVisible
                        ? 1
                        : 0,
                    duration: const Duration(milliseconds: 200),
                    child: VideoSeekControls(
                      controller: _ctrl,
                      foreground: Colors.white,
                      onInteraction: _pokeControls,
                      showMediaNavigation: widget.showNavigation,
                      onPrevious: widget.onPrevious,
                      onNext: widget.onNext,
                      rate: _rate,
                      onCycleSpeed: _cycleSpeed,
                      loop: _loop,
                      onToggleLoop: _toggleLoop,
                      subtitleOn: _subtitleOn,
                      onToggleSubtitle: _subtitlePath == null
                          ? null
                          : _toggleSubtitle,
                      useNativeEngine: widget.useNative,
                      onToggleEngine: widget.onFallbackToMpv,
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
}
