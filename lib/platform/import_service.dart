import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;

import '../core/file_service.dart';

/// iOS 数据导入：从系统相册与文件应用导入到应用沙盒内，
/// 支持保留目录结构；导入后的数据可通过「文件」App 直接映射访问
/// （Info.plist: UIFileSharingEnabled + LSSupportsOpeningDocumentsInPlace）
class ImportService {
  final ImagePicker _picker = ImagePicker();

  static const _filesChannel = MethodChannel('flutter_filemanager/files');

  /// 从相册导入图片与视频到 [destDir]（一次选择，混合挑选），返回导入数量。
  /// 命名规则：相册导出的临时文件名无意义，改用媒体文件的修改时间
  /// （即拍摄 / 创建时间）生成 IMG_/VID_ 前缀命名，重名自动序号。
  Future<int> importFromPhotos(
    BuildContext context,
    String destDir, {
    void Function(int done, int total)? onProgress,
  }) async {
    final medias = await _picker.pickMultipleMedia();
    final total = medias.length;
    if (total == 0) return 0;
    void report(int done) => onProgress?.call(done, total > 1 ? total : 0);
    report(0);
    var count = 0;
    for (final x in medias) {
      final target = _uniquePath(destDir, await _mediaName(x));
      await File(x.path).copy(target);
      count++;
      report(count);
    }
    FileService.invalidateDir(destDir);
    return count;
  }

  /// 从媒体文件的元信息生成名称：IMG_/VID_ + 修改时间（拍摄时间）+ 对应扩展名
  Future<String> _mediaName(XFile x) async {
    final mime = (x.mimeType ?? '').toLowerCase();
    final isVideo = mime.startsWith('video/');
    var ext = p.extension(x.name).replaceFirst('.', '').toLowerCase();
    if (mime.startsWith('image/')) {
      ext = switch (mime) {
        'image/jpeg' => 'jpg',
        'image/png' => 'png',
        'image/gif' => 'gif',
        'image/webp' => 'webp',
        'image/heic' => 'heic',
        _ => ext,
      };
    } else if (mime.startsWith('video/')) {
      ext = switch (mime) {
        'video/mp4' => 'mp4',
        'video/quicktime' => 'mov',
        'video/x-msvideo' => 'avi',
        'video/x-matroska' => 'mkv',
        _ => ext,
      };
    }
    final ts = await x.lastModified();
    String two(int v) => v.toString().padLeft(2, '0');
    final stamp =
        '${ts.year}${two(ts.month)}${two(ts.day)}_${two(ts.hour)}${two(ts.minute)}${two(ts.second)}';
    return '${isVideo ? 'VID' : 'IMG'}_$stamp.$ext';
  }

  /// 从文件应用导入多个文件到 [destDir]（保留原文件名），返回导入数量
  Future<int> importFromFiles(
    BuildContext context,
    String destDir, {
    void Function(int done, int total)? onProgress,
  }) async {
    final files = await openFiles();
    final total = files.length;
    if (total == 0) return 0;
    void report(int done) => onProgress?.call(done, total > 1 ? total : 0);
    report(0);
    var count = 0;
    for (final f in files) {
      final target = _uniquePath(destDir, p.basename(f.name));
      await File(f.path).copy(target);
      count++;
      report(count);
    }
    FileService.invalidateDir(destDir);
    return count;
  }

  /// 从文件应用导入整个文件夹到 [destDir]，保留目录结构，返回导入文件数。
  /// iOS 上 file_selector 未实现目录选择，改用原生
  /// UIDocumentPickerViewController（security-scoped 授权后拷贝）
  Future<int> importFolder(
    BuildContext context,
    String destDir, {
    void Function(int done, int total)? onProgress,
  }) async {
    String? src;
    if (Platform.isIOS) {
      src = await _filesChannel.invokeMethod<String>('pickFolder');
      if (src == null || src.isEmpty) return 0;
    } else {
      src = await getDirectoryPath();
      if (src == null || src.isEmpty) return 0;
    }
    final folderName = p.basename(src);
    final targetRoot = _uniqueDir(p.join(destDir, folderName));
    final total = await _countFiles(Directory(src));
    final reportTotal = total > 1 ? total : 0;
    onProgress?.call(0, reportTotal);
    var done = 0;
    final count = await _copyTree(
      Directory(src),
      targetRoot,
      onFile: () {
        done++;
        onProgress?.call(done, reportTotal);
      },
    );
    if (Platform.isIOS) {
      // 拷贝完成后释放安全作用域授权
      try {
        await _filesChannel.invokeMethod('releaseFolder');
      } catch (_) {}
    }
    FileService.invalidateDir(destDir);
    return count;
  }

  Future<int> _countFiles(Directory dir) async {
    var total = 0;
    await for (final entity in dir.list(followLinks: false)) {
      final name = p.basename(entity.path);
      if (name.startsWith('.')) continue;
      FileStat stat;
      try {
        stat = await entity.stat();
      } catch (_) {
        continue;
      }
      if (stat.type == FileSystemEntityType.directory) {
        total += await _countFiles(entity as Directory);
      } else if (stat.type == FileSystemEntityType.file) {
        total++;
      }
    }
    return total;
  }

  Future<int> _copyTree(
    Directory src,
    String destRoot, {
    required void Function() onFile,
  }) async {
    var count = 0;
    await for (final entity in src.list(followLinks: false)) {
      final name = p.basename(entity.path);
      if (name.startsWith('.')) continue;
      final stat = await entity.stat();
      if (stat.type == FileSystemEntityType.directory) {
        count += await _copyTree(
          entity as Directory,
          p.join(destRoot, name),
          onFile: onFile,
        );
      } else if (stat.type == FileSystemEntityType.file) {
        final dest = File(p.join(destRoot, name));
        await dest.parent.create(recursive: true);
        await (entity as File).copy(dest.path);
        count++;
        onFile();
      }
    }
    return count;
  }

  String _uniquePath(String dir, String name) {
    final ext = p.extension(name);
    final base = p.basenameWithoutExtension(name);
    var candidate = p.join(dir, name);
    var i = 1;
    while (File(candidate).existsSync() || Directory(candidate).existsSync()) {
      candidate = p.join(dir, '$base ($i)$ext');
      i++;
    }
    return candidate;
  }

  String _uniqueDir(String dir) {
    var candidate = dir;
    var i = 1;
    while (Directory(candidate).existsSync()) {
      candidate = '$dir ($i)';
      i++;
    }
    return candidate;
  }
}
