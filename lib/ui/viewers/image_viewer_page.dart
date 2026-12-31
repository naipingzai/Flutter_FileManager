import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../app_image.dart';
import '../widgets.dart';

/// 应用内图片查看器：支持双指缩放与拖动查看，不调用系统工具
class ImageViewerPage extends StatelessWidget {
  const ImageViewerPage({super.key, required this.entry});

  final FileEntry entry;

  @override
  Widget build(BuildContext context) {
    return GlassDarkScope(
      dark: true,
      child: Scaffold(
        backgroundColor: Colors.black,
        extendBodyBehindAppBar: true,
        appBar: GlassAppBar(
          leading: [
            CompactIconButton(
              icon: Icons.arrow_back,
              tooltip: '返回',
              onPressed: () => Navigator.pop(context),
            ),
          ],
        ),
        body: Center(
          child: InteractiveViewer(
            maxScale: 5,
            child: AppImage(
              path: entry.path,
              ext: entry.extension,
              fit: BoxFit.contain,
              cacheWidth: 1600,
              placeholder: const CenteredLoadingBox(label: '正在加载图片…'),
              errorBuilder: (_, __, ___) => const Padding(
                padding: EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.broken_image_outlined,
                      size: 42,
                      color: Colors.white54,
                    ),
                    SizedBox(height: 10),
                    Text(
                      '无法加载图片',
                      style: TextStyle(fontSize: 13, color: Colors.white54),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
