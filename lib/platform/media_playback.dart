import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'package:media_kit_video/media_kit_video.dart' as mkv;
import 'package:video_player/video_player.dart' as vp;

/// 统一媒体播放控制器：屏蔽系统原生（ExoPlayer / AVPlayer）与 media_kit (mpv) 差异
abstract class MediaPlaybackController {
  bool get isNative;
  bool get isReady;
  bool get playing;
  Duration get duration;
  Duration get position;
  ({int width, int height})? get videoSize;

  Stream<bool> get playingStream;
  Stream<Duration> get durationStream;
  Stream<Duration> get positionStream;
  Stream<({int width, int height})?> get videoSizeStream;

  Future<void> open(
    String path, {
    Duration? start,
    double rate = 1.0,
    bool loop = false,
    String? subtitlePath,
  });

  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration target);
  Future<void> setRate(double rate);
  Future<void> setLoop(bool loop);
  Future<void> setSubtitleFile(String? path);

  /// 渲染视频画面（不含控制条）
  Widget buildVideoView({BoxFit fit = BoxFit.contain});

  /// 保存进度前读取当前状态并释放资源
  ({int positionMs, int durationMs}) snapshotPosition();
  void dispose();

  /// 按平台和偏好创建播放器：
  /// - [useNative] 为 true 时：Android / iOS 优先系统原生（ExoPlayer / AVPlayer），
  ///   若打开失败自动回退到 media_kit；桌面端默认走 media_kit
  static MediaPlaybackController create({required bool useNative}) {
    if (useNative && (Platform.isAndroid || Platform.isIOS)) {
      return NativeVideoPlaybackController();
    }
    return MpvPlaybackController();
  }
}

/// 系统原生播放（Android ExoPlayer / iOS AVPlayer）
class NativeVideoPlaybackController implements MediaPlaybackController {
  vp.VideoPlayerController? _controller;
  bool _ready = false;
  ({int width, int height})? _size;

  final _playingCtrl = StreamController<bool>.broadcast();
  final _durationCtrl = StreamController<Duration>.broadcast();
  final _positionCtrl = StreamController<Duration>.broadcast();
  final _sizeCtrl = StreamController<({int width, int height})?>.broadcast();
  Timer? _pollTimer;
  bool _lastPlaying = false;
  Duration _lastDuration = Duration.zero;
  Duration _lastPosition = Duration.zero;

  @override
  bool get isNative => true;

  @override
  bool get isReady => _ready;

  @override
  bool get playing => _controller?.value.isPlaying ?? false;

  @override
  Duration get duration => _controller?.value.duration ?? Duration.zero;

  @override
  Duration get position => _controller?.value.position ?? Duration.zero;

  @override
  ({int width, int height})? get videoSize => _size;

  @override
  Stream<bool> get playingStream => _playingCtrl.stream;

  @override
  Stream<Duration> get durationStream => _durationCtrl.stream;

  @override
  Stream<Duration> get positionStream => _positionCtrl.stream;

  @override
  Stream<({int width, int height})?> get videoSizeStream => _sizeCtrl.stream;

  void _onUpdate() {
    final c = _controller;
    if (c == null) return;
    final v = c.value;
    if (v.isPlaying != _lastPlaying) {
      _lastPlaying = v.isPlaying;
      if (!_playingCtrl.isClosed) _playingCtrl.add(_lastPlaying);
    }
    if (v.duration != _lastDuration && v.duration > Duration.zero) {
      _lastDuration = v.duration;
      if (!_durationCtrl.isClosed) _durationCtrl.add(_lastDuration);
    }
    if (!_positionCtrl.isClosed) _positionCtrl.add(v.position);
    _lastPosition = v.position;
  }

  @override
  Future<void> open(
    String path, {
    Duration? start,
    double rate = 1.0,
    bool loop = false,
    String? subtitlePath,
  }) async {
    final file = File(path);
    final c = vp.VideoPlayerController.file(file);
    _controller = c;
    c.addListener(_onUpdate);
    await c.initialize();
    _ready = true;
    final w = c.value.size.width.round();
    final h = c.value.size.height.round();
    if (w > 0 && h > 0) {
      _size = (width: w, height: h);
      if (!_sizeCtrl.isClosed) _sizeCtrl.add(_size);
    }
    if (!_durationCtrl.isClosed) _durationCtrl.add(c.value.duration);
    await c.setLooping(loop);
    if (rate != 1.0) {
      try {
        await c.setPlaybackSpeed(rate);
      } catch (_) {}
    }
    if (start != null && start > Duration.zero) {
      await c.seekTo(start);
    }
    if (subtitlePath != null && subtitlePath.isNotEmpty) {
      try {
        final subFile = File(subtitlePath);
        if (await subFile.exists()) {
          await c.setClosedCaptionFile(
            Future.value(_SimpleCaptionFile(await subFile.readAsString())),
          );
        }
      } catch (_) {}
    }
    // 200ms 轻量轮询进度，确保进度条平滑更新且无高频开销
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      final ctrl = _controller;
      if (ctrl != null && ctrl.value.isPlaying) {
        if (!_positionCtrl.isClosed) {
          _positionCtrl.add(ctrl.value.position);
        }
      }
    });
    await c.play();
    _lastPlaying = true;
    if (!_playingCtrl.isClosed) _playingCtrl.add(true);
  }

  @override
  Future<void> play() async => _controller?.play();

  @override
  Future<void> pause() async => _controller?.pause();

  @override
  Future<void> seek(Duration target) async =>
      _controller?.seekTo(target < Duration.zero ? Duration.zero : target);

  @override
  Future<void> setRate(double rate) async {
    try {
      await _controller?.setPlaybackSpeed(rate);
    } catch (_) {}
  }

  @override
  Future<void> setLoop(bool loop) async => _controller?.setLooping(loop);

  @override
  Future<void> setSubtitleFile(String? path) async {
    final c = _controller;
    if (c == null) return;
    if (path == null || path.isEmpty) {
      await c.setClosedCaptionFile(null);
      return;
    }
    try {
      final f = File(path);
      if (await f.exists()) {
        await c.setClosedCaptionFile(
          Future.value(_SimpleCaptionFile(await f.readAsString())),
        );
      }
    } catch (_) {}
  }

  @override
  Widget buildVideoView({BoxFit fit = BoxFit.contain}) {
    final c = _controller;
    if (c == null || !c.value.isInitialized) {
      return const SizedBox.shrink();
    }
    final size = c.value.size;
    return ClipRect(
      child: SizedBox.expand(
        child: FittedBox(
          fit: fit,
          child: SizedBox(
            width: size.width > 0 ? size.width : 16,
            height: size.height > 0 ? size.height : 9,
            child: vp.VideoPlayer(c),
          ),
        ),
      ),
    );
  }

  @override
  ({int positionMs, int durationMs}) snapshotPosition() => (
        positionMs: _lastPosition.inMilliseconds,
        durationMs: _lastDuration.inMilliseconds,
      );

  @override
  void dispose() {
    _pollTimer?.cancel();
    _controller?.removeListener(_onUpdate);
    _controller?.dispose();
    _controller = null;
    _playingCtrl.close();
    _durationCtrl.close();
    _positionCtrl.close();
    _sizeCtrl.close();
  }
}

/// 极简 SRT/VTT 字幕文件解析（供系统原生播放器加载外挂字幕）
class _SimpleCaptionFile extends vp.ClosedCaptionFile {
  _SimpleCaptionFile(String raw) : _captions = _parse(raw);

  final List<vp.Caption> _captions;

  @override
  List<vp.Caption> get captions => _captions;

  static List<vp.Caption> _parse(String raw) {
    final out = <vp.Caption>[];
    final blocks = raw.replaceAll('\r\n', '\n').split(RegExp(r'\n\s*\n'));
    var idx = 0;
    final timeRe = RegExp(
      r'(\d{1,2}):(\d{2}):(\d{2})[,.](\d{1,3})\s*-->\s*(\d{1,2}):(\d{2}):(\d{2})[,.](\d{1,3})',
    );
    for (final block in blocks) {
      final m = timeRe.firstMatch(block);
      if (m == null) continue;
      Duration toDur(int h, int min, int s, String ms) =>
          Duration(hours: h, minutes: min, seconds: s, milliseconds: int.parse(ms.padRight(3, '0')));
      final start = toDur(
        int.parse(m.group(1)!),
        int.parse(m.group(2)!),
        int.parse(m.group(3)!),
        m.group(4)!,
      );
      final end = toDur(
        int.parse(m.group(5)!),
        int.parse(m.group(6)!),
        int.parse(m.group(7)!),
        m.group(8)!,
      );
      final lines = block.split('\n');
      final timeLine = lines.indexWhere((l) => timeRe.hasMatch(l));
      if (timeLine < 0 || timeLine + 1 >= lines.length) continue;
      final text = lines.sublist(timeLine + 1).join('\n').trim();
      if (text.isEmpty) continue;
      out.add(vp.Caption(number: idx++, start: start, end: end, text: text));
    }
    return out;
  }
}

/// media_kit (libmpv) 兼容播放内核：支持冷门编码 / 桌面端 / 手动切换
class MpvPlaybackController implements MediaPlaybackController {
  mk.Player? _player;
  mkv.VideoController? _videoController;
  bool _ready = false;
  ({int width, int height})? _size;
  Duration _lastPos = Duration.zero;
  Duration _lastDur = Duration.zero;
  final List<StreamSubscription> _subs = [];

  final _playingCtrl = StreamController<bool>.broadcast();
  final _durationCtrl = StreamController<Duration>.broadcast();
  final _positionCtrl = StreamController<Duration>.broadcast();
  final _sizeCtrl = StreamController<({int width, int height})?>.broadcast();

  mk.Player get _p => _player ??= mk.Player();
  mkv.VideoController get _vc => _videoController ??= mkv.VideoController(
        _p,
        configuration: mkv.VideoControllerConfiguration(
          enableHardwareAcceleration: !Platform.isLinux,
        ),
      );

  @override
  bool get isNative => false;

  @override
  bool get isReady => _ready;

  @override
  bool get playing => _player?.state.playing ?? false;

  @override
  Duration get duration => _player?.state.duration ?? _lastDur;

  @override
  Duration get position => _player?.state.position ?? _lastPos;

  @override
  ({int width, int height})? get videoSize => _size;

  @override
  Stream<bool> get playingStream => _playingCtrl.stream;

  @override
  Stream<Duration> get durationStream => _durationCtrl.stream;

  @override
  Stream<Duration> get positionStream => _positionCtrl.stream;

  @override
  Stream<({int width, int height})?> get videoSizeStream => _sizeCtrl.stream;

  @override
  Future<void> open(
    String path, {
    Duration? start,
    double rate = 1.0,
    bool loop = false,
    String? subtitlePath,
  }) async {
    final p = _p;
    _vc; // 确保纹理控制器已初始化
    _subs.addAll([
      p.stream.playing.listen((v) {
        if (!_playingCtrl.isClosed) _playingCtrl.add(v);
      }),
      p.stream.duration.listen((d) {
        _lastDur = d;
        if (!_durationCtrl.isClosed) _durationCtrl.add(d);
      }),
      p.stream.position.listen((pos) {
        _lastPos = pos;
        if (!_positionCtrl.isClosed) _positionCtrl.add(pos);
      }),
      p.stream.videoParams.listen((vp) {
        final dw = vp.dw ?? 0;
        final dh = vp.dh ?? 0;
        if (dw > 0 && dh > 0) {
          _ready = true;
          _size = (width: dw, height: dh);
          if (!_sizeCtrl.isClosed) _sizeCtrl.add(_size);
        }
      }),
    ]);
    await p.open(
      mk.Media(
        path,
        start: start != null && start > Duration.zero ? start : null,
      ),
    );
    await p.setRate(rate);
    await p.setPlaylistMode(loop ? mk.PlaylistMode.loop : mk.PlaylistMode.none);
    if (subtitlePath != null && subtitlePath.isNotEmpty) {
      try {
        await p.setSubtitleTrack(
          mk.SubtitleTrack.uri(Uri.file(subtitlePath).toString()),
        );
      } catch (_) {}
    }
  }

  @override
  Future<void> play() async => _player?.play();

  @override
  Future<void> pause() async => _player?.pause();

  @override
  Future<void> seek(Duration target) async => _player?.seek(target);

  @override
  Future<void> setRate(double rate) async => _player?.setRate(rate);

  @override
  Future<void> setLoop(bool loop) async => _player?.setPlaylistMode(
        loop ? mk.PlaylistMode.loop : mk.PlaylistMode.none,
      );

  @override
  Future<void> setSubtitleFile(String? path) async {
    final p = _player;
    if (p == null) return;
    if (path == null || path.isEmpty) {
      await p.setSubtitleTrack(mk.SubtitleTrack.no());
    } else {
      await p.setSubtitleTrack(
        mk.SubtitleTrack.uri(Uri.file(path).toString()),
      );
    }
  }

  @override
  Widget buildVideoView({BoxFit fit = BoxFit.contain}) {
    if (_player == null || _videoController == null) {
      return const SizedBox.shrink();
    }
    return mkv.Video(
      controller: _videoController!,
      controls: mkv.NoVideoControls,
      fit: fit,
      fill: Colors.transparent,
    );
  }

  @override
  ({int positionMs, int durationMs}) snapshotPosition() {
    final dur = _player?.state.duration.inMilliseconds ?? _lastDur.inMilliseconds;
    final pos = _player?.state.position.inMilliseconds ?? _lastPos.inMilliseconds;
    return (positionMs: pos, durationMs: dur);
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
    _player?.dispose();
    _player = null;
    _videoController = null;
    _playingCtrl.close();
    _durationCtrl.close();
    _positionCtrl.close();
    _sizeCtrl.close();
  }
}
