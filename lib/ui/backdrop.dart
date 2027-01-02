import 'dart:io';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../state/app_state.dart';
import 'theme.dart';

/// 动态取色：提取背景显示内容（背景图 / 背景色）的平均色，
/// 供液态玻璃用实际覆盖内容的颜色渲染自身；结果按背景配置缓存
class AdaptiveGlassTint {
  AdaptiveGlassTint._();

  static Color? _color;
  static String _key = '';

  static Color? get color => _color;

  static Future<void> refresh() async {
    final state = AppState.instance;
    final path = state.backgroundImagePath;
    var stamp = '';
    try {
      final f = File(path);
      if (await f.exists()) {
        stamp = (await f.lastModified()).millisecondsSinceEpoch.toString();
      }
    } catch (_) {}
    final key = '${state.settings.background}|$stamp';
    if (key == _key && _color != null) return;
    _key = key;
    final preset = BackgroundPreset
        .colors[state.settings.background.clamp(
          0,
          BackgroundPreset.colors.length - 1,
        )];
    var color = preset;
    if (path.isNotEmpty && stamp.isNotEmpty) {
      try {
        final bytes = await File(path).readAsBytes();
        final codec = await ui.instantiateImageCodec(bytes, targetWidth: 24);
        final frame = await codec.getNextFrame();
        final data = await frame.image.toByteData(
          format: ui.ImageByteFormat.rawStraightRgba,
        );
        frame.image.dispose();
        final rgba = data?.buffer.asUint8List();
        if (rgba != null && rgba.isNotEmpty) {
          var r = 0, g = 0, b = 0, n = 0;
          for (var i = 0; i + 3 < rgba.length; i += 4) {
            final a = rgba[i + 3];
            if (a < 8) continue;
            r += rgba[i];
            g += rgba[i + 1];
            b += rgba[i + 2];
            n++;
          }
          if (n > 0) {
            color = Color.fromARGB(255, r ~/ n, g ~/ n, b ~/ n);
          }
        }
      } catch (_) {}
    }
    _color = color;
  }
}

/// 应用全局背景：背景图铺满覆盖（未设置时铺背景色预设）
class AppBackground extends StatefulWidget {  const AppBackground({super.key, required this.child});

  final Widget child;

  @override
  State<AppBackground> createState() => _AppBackgroundState();
}

class _AppBackgroundState extends State<AppBackground> {
  ui.Image? _image;
  String _stamp = '';

  @override
  void initState() {
    super.initState();
    AppState.instance.addListener(_onStateChanged);
    _loadImage();
  }

  @override
  void dispose() {
    AppState.instance.removeListener(_onStateChanged);
    _image?.dispose();
    super.dispose();
  }

  void _onStateChanged() {
    if (!mounted) return;
    setState(() {});
    _loadImage();
  }

  Future<void> _loadImage() async {
    final file = File(AppState.instance.backgroundImagePath);
    var stamp = '';
    try {
      if (await file.exists()) {
        stamp = '${(await file.lastModified()).millisecondsSinceEpoch}';
      }
    } catch (_) {}
    if (stamp == _stamp) return;
    _stamp = stamp;
    AdaptiveGlassTint.refresh();
    if (stamp.isEmpty) {
      if (mounted) {
        setState(() {
          _image?.dispose();
          _image = null;
        });
      }
      return;
    }
    try {
      final bytes = await file.readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: 1280);
      final frame = await codec.getNextFrame();
      if (!mounted || _stamp != stamp) {
        frame.image.dispose();
        return;
      }
      setState(() {
        _image?.dispose();
        _image = frame.image;
      });
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final s = AppState.instance.settings;
    final color = BackgroundPreset
        .colors[s.background.clamp(0, BackgroundPreset.colors.length - 1)];
    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(color: color),
        if (_image != null)
          Positioned.fill(
            child: RawImage(
              image: _image,
              fit: BoxFit.cover,
              alignment: Alignment.center,
            ),
          ),
        widget.child,
      ],
    );
  }
}

/// 媒体展示区的统一模糊背景：由应用背景图（或背景色）预渲染一次，全局复用；
/// 纯背景色时无需模糊，直接铺色
class MediaBackdrop {
  MediaBackdrop._();

  static ui.Image? _image;
  static String _key = '';

  static Future<String> _keyNow() async {
    final state = AppState.instance;
    final f = File(state.backgroundImagePath);
    var stamp = 0;
    try {
      if (await f.exists()) {
        stamp = (await f.lastModified()).millisecondsSinceEpoch;
      }
    } catch (_) {}
    return '${state.settings.background}|$stamp';
  }

  static Color get bgColor =>
      BackgroundPreset.colors[AppState.instance.settings.background.clamp(
        0,
        BackgroundPreset.colors.length - 1,
      )];

  static Future<ui.Image?> obtain() async {
    final key = await _keyNow();
    if (_image != null && key == _key) return _image;
    final old = _image;
    _key = key;
    _image = await _render(AppState.instance.backgroundImagePath);
    old?.dispose();
    return _image;
  }

  static Future<ui.Image?> _render(String path) async {
    if (path.isEmpty) return null;
    try {
      final file = File(path);
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: 720);
      final src = (await codec.getNextFrame()).image;
      const w = 540;
      const h = 960;
      final rec = ui.PictureRecorder();
      final c = ui.Canvas(rec);
      final scale = max(w / src.width, h / src.height);
      final dx = (w - src.width * scale) / 2;
      final dy = (h - src.height * scale) / 2;
      c.drawImageRect(
        src,
        Rect.fromLTWH(0, 0, src.width.toDouble(), src.height.toDouble()),
        Rect.fromLTWH(dx, dy, src.width * scale, src.height * scale),
        Paint()..imageFilter = ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24),
      );
      final pic = rec.endRecording();
      final out = await pic.toImage(w, h);
      pic.dispose();
      src.dispose();
      return out;
    } catch (_) {
      return null;
    }
  }
}

/// 背景组件：有背景图时显示预渲染的模糊图，否则铺背景色；
/// 预渲染结果按背景配置缓存，组件重建不会重新触发解码。
class MediaBackdropWidget extends StatefulWidget {
  const MediaBackdropWidget({super.key});

  @override
  State<MediaBackdropWidget> createState() => _MediaBackdropWidgetState();
}

class _MediaBackdropWidgetState extends State<MediaBackdropWidget> {
  ui.Image? _image;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    AppState.instance.addListener(_onStateChanged);
    _load();
  }

  @override
  void dispose() {
    AppState.instance.removeListener(_onStateChanged);
    super.dispose();
  }

  void _onStateChanged() {
    if (mounted) _load();
  }

  Future<void> _load() async {
    final seq = ++_request;
    final image = await MediaBackdrop.obtain();
    if (!mounted || seq != _request) return;
    setState(() => _image = image);
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    if (image != null) {
      return RawImage(image: image, fit: BoxFit.cover);
    }
    return ColoredBox(color: MediaBackdrop.bgColor);
  }
}
