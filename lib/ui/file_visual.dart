import 'package:flutter/material.dart';

import '../core/file_types.dart';
import '../state/models.dart';
import 'glass.dart';
import 'no_glass.dart';
import 'theme.dart';

class FileVisual {
  const FileVisual(this.icon, this.color, this.label);

  final IconData icon;
  final Color color;
  final String label;
}

FileVisual visualFor(FileEntry e) {
  if (e.isDirectory) {
    return const FileVisual(Icons.folder_outlined, AppColors.folder, '文件夹');
  }
  final ext = e.extension;
  if (FileTypes.isImage(ext)) {
    return const FileVisual(Icons.image_outlined, Color(0xFF4A8FE7), '图片');
  }
  if (FileTypes.isVideo(ext)) {
    return const FileVisual(Icons.movie_outlined, Color(0xFFD95F84), '视频');
  }
  if (FileTypes.isAudio(ext)) {
    return const FileVisual(Icons.music_note_outlined, Color(0xFF8267E8), '音频');
  }
  if (ext == 'pdf') {
    return const FileVisual(
      Icons.picture_as_pdf_outlined,
      Color(0xFFDE5555),
      'PDF',
    );
  }
  if (const ['doc', 'docx', 'odt', 'rtf'].contains(ext)) {
    return const FileVisual(
      Icons.description_outlined,
      Color(0xFF3D82D6),
      '文档',
    );
  }
  if (const ['xls', 'xlsx', 'ods', 'csv', 'tsv'].contains(ext)) {
    return const FileVisual(
      Icons.table_chart_outlined,
      Color(0xFF3A9E74),
      '表格',
    );
  }
  if (const ['ppt', 'pptx', 'odp'].contains(ext)) {
    return const FileVisual(Icons.slideshow_outlined, Color(0xFFDE7C3A), '演示');
  }
  if (ext == 'epub') {
    return const FileVisual(Icons.menu_book_outlined, Color(0xFF9A6E4B), '电子书');
  }
  if (FileTypes.isArchive(ext)) {
    return const FileVisual(
      Icons.folder_zip_outlined,
      Color(0xFFB48245),
      '压缩包',
    );
  }
  if (FileTypes.codeExtensions.contains(ext)) {
    return const FileVisual(Icons.code_outlined, Color(0xFF3F9E92), '代码');
  }
  if (FileTypes.isHex(ext)) {
    return const FileVisual(Icons.memory, Color(0xFF6F7C8A), '二进制');
  }
  if (FileTypes.isTextExtension(ext) || FileTypes.isTextName(e.name)) {
    return const FileVisual(Icons.notes_outlined, Color(0xFF77808D), '文本');
  }
  return const FileVisual(
    Icons.insert_drive_file_outlined,
    Color(0xFF8D8794),
    '文件',
  );
}

/// 文件类型图标徽标：圆角方块 + 低透明度类型色底 + 类型图标，
/// 文件夹使用双色自绘图标，列表 / 网格 / 弹层统一复用。
class FileTypeBadge extends StatelessWidget {
  const FileTypeBadge({
    super.key,
    required this.entry,
    this.size = 44,
    this.iconSize = 22,
    this.dimmed = false,
    this.backgroundColor,
  });

  final FileEntry entry;
  final double size;
  final double iconSize;
  final bool dimmed;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    final visual = visualFor(entry);
    final accent = dimmed
        ? Theme.of(context).colorScheme.outline
        : NoGlass.tint(context, visual.color);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color:
            backgroundColor ??
            accent.withValues(alpha: glassIsDark(context) ? .22 : .13),
        borderRadius: BorderRadius.circular(size * 0.27),
        border: Border.all(color: accent.withValues(alpha: .22), width: 0.8),
      ),
      child: entry.isDirectory
          ? _FolderGlyph(size: iconSize, color: accent)
          : Icon(visual.icon, size: iconSize, color: accent),
    );
  }
}

class _FolderGlyph extends StatelessWidget {
  const _FolderGlyph({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(size: Size.square(size), painter: _FolderPainter(color));
  }
}

class _FolderPainter extends CustomPainter {
  const _FolderPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final back = Paint()..color = Color.lerp(color, Colors.black, .16) ?? color;
    final front = Paint()..color = color;
    final tab = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * .12, h * .18, w * .38, h * .18),
      Radius.circular(w * .07),
    );
    final body = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * .10, h * .27, w * .80, h * .56),
      Radius.circular(w * .12),
    );
    canvas.drawRRect(tab, back);
    canvas.drawRRect(body, back);
    final frontBody = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * .10, h * .39, w * .80, h * .44),
      Radius.circular(w * .12),
    );
    canvas.drawRRect(frontBody, front);
    final gloss = Paint()
      ..color = Colors.white.withValues(alpha: .20)
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * .035;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(w * .17, h * .43, w * .66, h * .34),
        Radius.circular(w * .09),
      ),
      gloss,
    );
  }

  @override
  bool shouldRepaint(covariant _FolderPainter oldDelegate) =>
      oldDelegate.color != color;
}
