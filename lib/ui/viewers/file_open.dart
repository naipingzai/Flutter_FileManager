import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../state/app_state.dart';
import '../../core/file_service.dart';
import '../../core/file_types.dart';
import '../../core/markdown_service.dart';
import '../../state/models.dart';
import '../../core/pcm_service.dart';
import '../operation_progress.dart';
import '../popups/pcm_format_dialog.dart';
import '../popups/toast.dart';
import '../widgets.dart';
import 'document_viewer_page.dart';
import 'hex_viewer_page.dart';
import 'image_viewer_page.dart';
import 'media_feed_page.dart';
import 'markdown_viewer_page.dart';
import 'media_viewer_page.dart';
import 'pdf_viewer_page.dart';
import 'text_viewer_page.dart';

/// 文件内部打开：按扩展名分类后推入应用内查看器，不调用系统工具
class FileOpenService {
  FileOpenService._();

  /// 打开文件；不支持的二进制类型弹 toast 提示，不抛异常。
  /// 返回 true 表示查看期间发生了删除，调用方应刷新列表。
  static Future<bool> open(BuildContext context, FileEntry e) async {
    switch (kindOfEntry(e)) {
      case 'text':
        final markdown =
            FileTypes.isMarkdown(e.extension) ||
            (e.extension.isEmpty && e.name.toLowerCase() == 'readme');
        if (markdown) {
          MarkdownDocument? doc;
          try {
            doc = await runWithBusy('正在打开', () => MarkdownService.load(e.path));
          } catch (_) {}
          if (!context.mounted) return false;
          final changed = await Navigator.push<bool>(
            context,
            glassPageRoute<bool>(
              builder: (_) => MarkdownViewerPage(entry: e, initial: doc),
            ),
          );
          return changed == true;
        }
        final changed = await Navigator.push<bool>(
          context,
          glassPageRoute<bool>(builder: (_) => TextViewerPage(entry: e)),
        );
        return changed == true;
      case 'image':
      case 'video':
        // 同目录媒体序列全屏查看：左右滑动切换上一个 / 下一个
        final dir = p.dirname(e.path);
        try {
          final settings = AppState.instance.settings;
          final media = await runWithBusy('正在打开', () async {
            final siblings = await FileService.listDirectory(
              dir,
              showHidden: settings.showHidden,
              sortMode: settings.sortMode,
              sortReverse: settings.sortReverse,
            );
            return siblings
                .where(
                  (m) =>
                      !m.isDirectory &&
                      const ['image', 'video'].contains(kindOf(m.extension)),
                )
                .toList();
          });
          if (!context.mounted) return false;
          final idx = media.indexWhere((m) => m.path == e.path);
          final changed = await Navigator.push<bool>(
            context,
            glassPageRoute<bool>(
              builder: (_) => MediaFeedPage(
                entries: media.isEmpty ? [e] : media,
                initialIndex: idx < 0 ? 0 : idx,
              ),
            ),
          );
          return changed == true;
        } catch (_) {
          if (context.mounted) {
            await Navigator.push(
              context,
              glassPageRoute<void>(builder: (_) => ImageViewerPage(entry: e)),
            );
          }
          return false;
        }
      case 'audio':
        PcmInfo? pcmConfig;
        if (e.extension == 'pcm') {
          pcmConfig = await showPcmFormatDialog(context, e);
          if (pcmConfig == null || !context.mounted) return false;
        }
        await Navigator.push(
          context,
          glassPageRoute<void>(
            builder: (_) => MediaViewerPage(
              entry: e,
              kind: kindOf(e.extension)!,
              pcmConfig: pcmConfig,
            ),
          ),
        );
      case 'pdf':
        await Navigator.push(
          context,
          glassPageRoute<void>(builder: (_) => PdfViewerPage(entry: e)),
        );
      case 'hex':
        await Navigator.push(
          context,
          glassPageRoute<void>(builder: (_) => HexViewerPage(entry: e)),
        );
      case 'document':
        await Navigator.push(
          context,
          glassPageRoute<void>(builder: (_) => DocumentViewerPage(entry: e)),
        );
      case 'archive':
        final ok = await showConfirmDialog(
          context,
          title: '解压压缩包',
          content: '将「${e.name}」解压到当前目录？',
          confirmLabel: '解压',
        );
        if (ok != true || !context.mounted) return false;
        try {
          final count = await runWithProgress<int>('正在解压', (onProgress) async {
            onProgress(0, 0);
            return FileService.extractArchive(e.path, p.dirname(e.path));
          });
          if (context.mounted) showToast(context, '已解压 $count 个文件');
          return true;
        } catch (err) {
          if (context.mounted) showToast(context, '解压失败：$err');
          return false;
        }
      default:
        if (await _looksLikeText(e.path)) {
          if (context.mounted) {
            final changed = await Navigator.push<bool>(
              context,
              glassPageRoute<bool>(builder: (_) => TextViewerPage(entry: e)),
            );
            return changed == true;
          }
        } else if (context.mounted) {
          await Navigator.push(
            context,
            glassPageRoute<void>(builder: (_) => HexViewerPage(entry: e)),
          );
        }
    }
    return false;
  }

  static Future<bool> _looksLikeText(String path) async {
    try {
      final file = File(path);
      final length = await file.length();
      if (length == 0) return true;
      final raf = await file.open();
      final bytes = await raf.read(length > 4096 ? 4096 : length);
      await raf.close();
      if (bytes.contains(0)) return false;
      var control = 0;
      for (final b in bytes) {
        if (b < 9 || (b > 13 && b < 32)) control++;
      }
      return control / bytes.length < 0.05;
    } catch (_) {
      return false;
    }
  }

  /// 按扩展名归类；返回 null 表示不支持
  static String? kindOf(String ext) => FileTypes.kindOfExtension(ext);

  static String? kindOfEntry(FileEntry e) =>
      FileTypes.kindOfEntry(e.name, e.extension);
}
