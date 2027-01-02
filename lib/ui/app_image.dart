import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../core/file_types.dart';
import '../platform/image_service.dart';

/// 通用图片显示：直接栅格走 Image.file，SVG 走 flutter_svg，
/// HEIC / TIFF / ICO 等由 ImageService 解码为 PNG 后再显示
class AppImage extends StatefulWidget {
  const AppImage({
    super.key,
    required this.path,
    required this.ext,
    this.width,
    this.height,
    this.fit = BoxFit.contain,
    this.cacheWidth,
    this.placeholder,
    this.errorBuilder,
  });

  final String path;
  final String ext;
  final double? width;
  final double? height;
  final BoxFit fit;
  final int? cacheWidth;
  final Widget? placeholder;
  final Widget Function(BuildContext, Object, StackTrace?)? errorBuilder;

  @override
  State<AppImage> createState() => _AppImageState();
}

class _AppImageState extends State<AppImage> {
  Uint8List? _bytes;
  bool _loading = false;
  String _key = '';

  bool get _isSvg => FileTypes.isSvg(widget.ext.toLowerCase());
  bool get _isDirect => FileTypes.isDirectImage(widget.ext.toLowerCase());

  @override
  void initState() {
    super.initState();
    _startDecode();
  }

  @override
  void didUpdateWidget(covariant AppImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.path != widget.path ||
        oldWidget.ext != widget.ext ||
        oldWidget.cacheWidth != widget.cacheWidth) {
      _startDecode();
    }
  }

  void _startDecode() {
    if (_isSvg || _isDirect) {
      _key = '';
      return;
    }
    final key = '${widget.path}|${widget.cacheWidth ?? 0}';
    if (_key == key) return;
    _key = key;
    if (ImageService.hasCached(widget.path, targetWidth: widget.cacheWidth)) {
      _bytes = ImageService.cachedBytes(
        widget.path,
        targetWidth: widget.cacheWidth,
      );
      _loading = false;
      return;
    }
    _bytes = null;
    _loading = true;
    final path = widget.path;
    final ext = widget.ext;
    ImageService.decodeToPng(path, ext, targetWidth: widget.cacheWidth).then((
      bytes,
    ) {
      if (!mounted || _key != key) return;
      setState(() {
        _bytes = bytes;
        _loading = false;
      });
    });
  }

  Widget _error(BuildContext context, Object error, StackTrace? stack) {
    final builder = widget.errorBuilder;
    if (builder != null) return builder(context, error, stack);
    return const Icon(Icons.broken_image_outlined);
  }

  @override
  Widget build(BuildContext context) {
    if (_isSvg) {
      return SvgPicture.file(
        File(widget.path),
        width: widget.width,
        height: widget.height,
        fit: widget.fit,
        placeholderBuilder: (_) =>
            widget.placeholder ?? const SizedBox.shrink(),
        errorBuilder: _error,
      );
    }
    if (_isDirect) {
      return Image.file(
        File(widget.path),
        width: widget.width,
        height: widget.height,
        fit: widget.fit,
        cacheWidth: widget.cacheWidth,
        gaplessPlayback: true,
        errorBuilder: _error,
      );
    }
    if (_loading) {
      return widget.placeholder ??
          const Center(
            child: SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          );
    }
    final bytes = _bytes;
    if (bytes == null) {
      return _error(context, '无法解码图片', null);
    }
    return Image.memory(
      bytes,
      width: widget.width,
      height: widget.height,
      fit: widget.fit,
      gaplessPlayback: true,
      errorBuilder: _error,
    );
  }
}
