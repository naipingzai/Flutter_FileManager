import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path/path.dart' as p;

import '../../core/app_state.dart';
import '../../core/models.dart';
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

  void _toggleChrome() {
    setState(() => _chromeVisible = !_chromeVisible);
  }

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex.clamp(0, widget.entries.length - 1);
    _pageCtrl = PageController(initialPage: _index);
    WidgetsBinding.instance.addPostFrameCallback((_) => _centerStrip(_index));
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
                              key: ValueKey(entry.path),
                              entry: entry,
                              active: i == _index,
                              chromeVisible: _chromeVisible,
                              onToggleChrome: _toggleChrome,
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

/// 视频：media_kit 播放，统一显示框与控制条，后台挂起自动暂停
class _VideoPageView extends StatefulWidget {
  const _VideoPageView({
    super.key,
    required this.entry,
    required this.active,
    required this.chromeVisible,
    required this.onToggleChrome,
    this.showNavigation = false,
    this.onPrevious,
    this.onNext,
  });

  final FileEntry entry;
  final bool active;
  final bool chromeVisible;
  final VoidCallback onToggleChrome;
  final bool showNavigation;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  @override
  State<_VideoPageView> createState() => _VideoPageViewState();
}

class _VideoPageViewState extends State<_VideoPageView>
    with WidgetsBindingObserver {
  bool _opened = false;
  bool _playingBeforePause = false;
  bool _controlsVisible = true;
  bool _loop = false;
  bool _subtitleOn = false;
  double _rate = 1.0;
  String? _subtitlePath;
  StreamSubscription<Duration>? _positionSub;
  Duration _lastPosition = Duration.zero;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Player 延迟到当前页激活时再创建：PageView 预构建相邻页，
    // 提前初始化 mpv 会导致滑动时明显卡顿
    if (widget.active) _open();
  }

  Player get _player => _playerInstance ??= Player();
  VideoController get _controller => _controllerInstance ??= VideoController(
        _player,
        configuration: VideoControllerConfiguration(
          enableHardwareAcceleration: !Platform.isLinux,
        ),
      );
  Player? _playerInstance;
  VideoController? _controllerInstance;

  @override
  void didUpdateWidget(_VideoPageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active) {
      final p = _playerInstance;
      if (!_opened) {
        if (!_openScheduled) _openDeferred();
      } else if (p != null) {
        // 切回本页：校准进度（播放器可能在后台丢失位置）后恢复播放
        final saved =
            AppState.instance.videoPosition(widget.entry.path) ?? 0;
        final posMs = p.state.position.inMilliseconds;
        if (saved > 0 && (posMs - saved).abs() > 1500) {
          p.seek(Duration(milliseconds: saved));
        }
        if (_pausedByDeactivation) {
          _pausedByDeactivation = false;
          p.play();
        }
      }
      return;
    }
    final p = _playerInstance;
    if (p != null) {
      // 切走即保存进度，供恢复与下次打开续播
      final posMs = p.state.position.inMilliseconds;
      final durMs = p.state.duration.inMilliseconds;
      final saveMs = (durMs > 0 && durMs - posMs < 3000) ? 0 : posMs;
      if (posMs > 0) {
        AppState.instance.saveVideoPosition(widget.entry.path, saveMs);
      }
      if (p.state.playing) {
        _pausedByDeactivation = true;
        p.pause();
      }
    }
  }

  int _openToken = 0;
  bool _openScheduled = false;
  bool _pausedByDeactivation = false;

  /// 滑动到位后再开播：避免页面滑动动画与 mpv 初始化同时发生造成掉帧；
  /// 调度期间不重复调度，滑动动画继续切走则取消
  void _openDeferred() {
    if (_openScheduled) return;
    _openScheduled = true;
    final token = ++_openToken;
    Future.delayed(const Duration(milliseconds: 140), () {
      _openScheduled = false;
      if (token != _openToken || !widget.active || !mounted) return;
      _open();
      if (mounted) setState(() {});
    });
  }

  void _open() {
    if (_opened) return;
    _opened = true;
    _positionSub = _player.stream.position.listen((pos) {
      _lastPosition = pos;
    });
    final savedMs = AppState.instance.videoPosition(widget.entry.path) ?? 0;
    _player.open(
      Media(
        widget.entry.path,
        start: savedMs > 0 ? Duration(milliseconds: savedMs) : null,
      ),
    );
    _player.setRate(_rate);
    _player.setPlaylistMode(_loop ? PlaylistMode.loop : PlaylistMode.none);
    _player.play();
    _findSubtitle();
  }

  Future<void> _findSubtitle() async {
    final dir = p.dirname(widget.entry.path);
    final base = p.basenameWithoutExtension(widget.entry.path);
    for (final ext in ['srt', 'vtt', 'ass', 'ssa']) {
      final file = File(p.join(dir, '$base.$ext'));
      if (!await file.exists()) continue;
      if (!mounted) return;
      setState(() {
        _subtitlePath = file.path;
        _subtitleOn = true;
      });
      try {
        await _player.setSubtitleTrack(
          SubtitleTrack.uri(Uri.file(file.path).toString()),
        );
      } catch (_) {}
      return;
    }
  }

  void _cycleSpeed() {
    const speeds = [0.5, 1.0, 1.5, 2.0];
    final index = speeds.indexOf(_rate);
    final next = speeds[(index + 1) % speeds.length];
    setState(() => _rate = next);
    _player.setRate(next);
  }

  void _toggleLoop() {
    setState(() => _loop = !_loop);
    _player.setPlaylistMode(_loop ? PlaylistMode.loop : PlaylistMode.none);
  }

  void _toggleSubtitle() {
    final path = _subtitlePath;
    if (path == null) return;
    setState(() => _subtitleOn = !_subtitleOn);
    _player.setSubtitleTrack(
      _subtitleOn
          ? SubtitleTrack.uri(Uri.file(path).toString())
          : SubtitleTrack.no(),
    );
  }

  void _pokeControls() {
    if (mounted && !_controlsVisible) {
      setState(() => _controlsVisible = true);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final player = _playerInstance;
    if (player == null) return;
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      if (player.state.playing) {
        _playingBeforePause = true;
        player.pause();
      }
    } else if (state == AppLifecycleState.resumed) {
      if (_playingBeforePause) {
        _playingBeforePause = false;
        if (widget.active) player.play();
      }
    }
  }

  @override
  void dispose() {
    final player = _playerInstance;
    if (player != null) {
      final durMs = player.state.duration.inMilliseconds;
      final posMs = _lastPosition.inMilliseconds;
      final saveMs = (durMs > 0 && durMs - posMs < 3000) ? 0 : posMs;
      AppState.instance.saveVideoPosition(widget.entry.path, saveMs);
      player.dispose();
    }
    _positionSub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final player = _playerInstance;
    if (player == null) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onToggleChrome,
        child: const CenteredLoadingBox(label: '正在加载视频…'),
      );
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onToggleChrome,
      child: StreamBuilder<VideoParams>(
        stream: player.stream.videoParams,
        builder: (context, snap) {
          final loaded = snap.data != null;
          // 进度条贴视频内容区域底部（fit contain 时的实际显示范围）
          var contentBottom = 0.0;
          final vp = snap.data;
          if (vp != null && (vp.dw ?? 0) > 0 && (vp.dh ?? 0) > 0) {
            final size = MediaQuery.sizeOf(context);
            final vw = vp.dw!.toDouble();
            final vh = vp.dh!.toDouble();
            final scale = math.min(size.width / vw, size.height / vh);
            final contentH = vh * scale;
            final centerOffset = (size.height - contentH) / 2;
            contentBottom = size.height - (centerOffset + contentH);
          }
          return Stack(
            fit: StackFit.expand,
            children: [
              Positioned.fill(
                child: Video(
                  controller: _controller,
                  controls: NoVideoControls,
                  fit: BoxFit.contain,
                  fill: Colors.transparent,
                ),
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
                      player: player,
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
