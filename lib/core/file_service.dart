import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;

import 'file_types.dart';
import 'models.dart';
import 'native/native_core.dart';
import 'operation_history.dart';
import 'name_sort.dart';

enum ConflictAction { rename, overwrite, skip }

class FileListException implements Exception {
  FileListException(this.message);
  final String message;

  @override
  String toString() => message;
}

class FileService {
  FileService._();

  static const _maxCachedDirs = 64;
  static final Map<String, List<FileEntry>> _dirCache = {};

  /// 清除指定目录的内存缓存（目录内容发生变更或手动刷新后调用）
  static void invalidateDir(String dirPath) {
    _dirCache.remove(p.normalize(dirPath));
  }

  static void _invalidateParent(String path) =>
      invalidateDir(p.dirname(path));

  /// 应用内剪贴板：复制 / 剪切的来源路径（支持多条）
  static List<String> clipboardPaths = [];
  static bool clipboardCut = false;

  static bool get clipboardHasContent => clipboardPaths.isNotEmpty;

  static void copyToClipboard(List<String> paths) {
    clipboardPaths = List.of(paths);
    clipboardCut = false;
  }

  static void cutToClipboard(List<String> paths) {
    clipboardPaths = List.of(paths);
    clipboardCut = true;
  }

  static void clearClipboard() {
    clipboardPaths = [];
    clipboardCut = false;
  }

  /// 剪贴板条目被删除 / 移动时同步剔除
  static void removeFromClipboard(String path) {
    clipboardPaths.remove(path);
    if (clipboardPaths.isEmpty) clipboardCut = false;
  }

  /// 目标目录内不重名的路径：同名时追加 (1) (2) 序号
  static String uniqueChildPath(String dir, String name) {
    final r = NativeCore.ops(op: 'unique', a: dir, b: name);
    if (r != null && r.ok) return r.path;
    final ext = p.extension(name);
    final base = p.basenameWithoutExtension(name);
    var candidate = p.join(dir, name);
    var i = 1;
    while (FileSystemEntity.typeSync(candidate) != FileSystemEntityType.notFound) {
      candidate = p.join(dir, '$base ($i)$ext');
      i++;
    }
    return candidate;
  }

  /// 重命名 / 移动（目录与文件通用），返回新路径
  static Future<String> _rename(String path, String dest) async {
    final type = FileSystemEntity.typeSync(path);
    final entity = type == FileSystemEntityType.directory
        ? Directory(path)
        : File(path);
    final renamed = await entity.rename(dest);
    return renamed.path;
  }

  static Future<String> createFolder(String parent, String name) async {
    final r = NativeCore.ops(op: 'create_dir', a: parent, b: name);
    final dirPath = (r != null && r.ok)
        ? r.path
        : Directory(uniqueChildPath(parent, name)).path;
    if (r != null && !r.ok) throw FileListException(r.error ?? '创建失败');
    if (r == null) await Directory(dirPath).create(recursive: true);
    invalidateDir(parent);
    OperationHistory.instance.record(UndoAction(
      kind: 'create',
      title: '新建文件夹 ${p.basename(dirPath)}',
      to: dirPath,
      time: DateTime.now(),
    ));
    return dirPath;
  }

  static Future<String> createFile(String parent, String name) async {
    final r = NativeCore.ops(op: 'create_file', a: parent, b: name);
    final filePath = (r != null && r.ok)
        ? r.path
        : File(uniqueChildPath(parent, name)).path;
    if (r != null && !r.ok) throw FileListException(r.error ?? '创建失败');
    if (r == null) await File(filePath).create();
    invalidateDir(parent);
    OperationHistory.instance.record(UndoAction(
      kind: 'create',
      title: '新建文件 ${p.basename(filePath)}',
      to: filePath,
      time: DateTime.now(),
    ));
    return filePath;
  }

  static Future<String> rename(String path, String newName) async {
    if (newName.contains('/') || newName.contains('\\')) {
      throw FileListException('名称不能包含 / 或 \\');
    }
    final parent = p.dirname(path);
    final dest = p.join(parent, newName);
    if (dest == path) return path;
    final r = NativeCore.ops(op: 'rename', a: path, b: newName);
    if (r != null && !r.ok) throw FileListException(r.error ?? '重命名失败');
    final String renamed;
    if (r != null) {
      renamed = r.path;
    } else {
      if (FileSystemEntity.typeSync(dest) != FileSystemEntityType.notFound) {
        throw FileListException('同名条目已存在');
      }
      renamed = await _rename(path, dest);
    }
    _invalidateParent(path);
    _invalidateParent(renamed);
    OperationHistory.instance.record(UndoAction(
      kind: 'rename',
      title: '重命名 ${p.basename(path)} → ${p.basename(renamed)}',
      from: path,
      to: renamed,
      time: DateTime.now(),
    ));
    return renamed;
  }

  /// 删除文件 / 目录（目录递归），成功返回 true；目标不存在返回 false
  static Future<bool> delete(String path) async {
    final type = FileSystemEntity.typeSync(path);
    if (type == FileSystemEntityType.notFound) return false;
    final r = NativeCore.ops(op: 'delete', a: path);
    if (r != null && !r.ok) throw FileListException(r.error ?? '删除失败');
    if (r == null) {
      if (type == FileSystemEntityType.directory) {
        await Directory(path).delete(recursive: true);
      } else {
        await File(path).delete();
      }
    }
    removeFromClipboard(path);
    clipboardPaths.removeWhere((cp) => cp.startsWith('$path/'));
    _invalidateParent(path);
    return true;
  }

  // ============================== 回收站 ==============================
  //
  // 回收站位于应用私有目录（trashRoot）：iOS 沙盒里没有系统回收站，
  // 删除用户文件前先移入此处保证可恢复；meta 文件记录原始路径。

  static String _metaFileOf(String trashPath) => '$trashPath.__meta';

  /// 移入回收站，返回回收站内路径
  static Future<String> moveToTrash(String path, String trashRoot) async {
    final r = NativeCore.ops(op: 'trash', a: path, b: trashRoot);
    final String dest;
    if (r != null && !r.ok) throw FileListException(r.error ?? '删除失败');
    if (r != null) {
      dest = r.path;
    } else {
      final type = FileSystemEntity.typeSync(path);
      if (type == FileSystemEntityType.notFound) {
        throw FileListException('目标不存在');
      }
      await Directory(trashRoot).create(recursive: true);
      final target = uniqueChildPath(trashRoot, p.basename(path));
      try {
        await _rename(path, target);
      } on FileSystemException {
        // 跨挂载点（如 Android 外部存储 → 应用私有目录）rename 会失败，
        // 回退为复制 + 删除原文件
        if (type == FileSystemEntityType.directory) {
          await _copyTree(Directory(path), Directory(target));
          await Directory(path).delete(recursive: true);
        } else {
          await File(path).copy(target);
          await File(path).delete();
        }
      }
      await File(_metaFileOf(target)).writeAsString(jsonEncode({
        'origin': path,
        'deleted_at': DateTime.now().toIso8601String(),
        'is_directory': type == FileSystemEntityType.directory,
      }));
      dest = target;
    }
    removeFromClipboard(path);
    clipboardPaths.removeWhere((cp) => cp.startsWith('$path/'));
    _invalidateParent(path);
    invalidateDir(trashRoot);
    OperationHistory.instance.record(UndoAction(
      kind: 'trash',
      title: '删除 ${p.basename(path)}',
      from: path,
      to: dest,
      time: DateTime.now(),
    ));
    return dest;
  }

  /// 回收站条目的元信息（异步，避免在 UI 线程同步读盘）；不存在时返回 null
  static Future<({String origin, DateTime deletedAt, bool isDirectory})?>
      trashMetaAsync(String trashPath) async {
    final f = File(_metaFileOf(trashPath));
    if (!await f.exists()) return null;
    try {
      final j = (jsonDecode(await f.readAsString()) as Map)
          .cast<String, dynamic>();
      var deletedAt = DateTime.tryParse(j['deleted_at'] as String? ?? '');
      if (deletedAt == null) {
        try {
          deletedAt = (await File(trashPath).stat()).modified;
        } catch (_) {
          deletedAt = DateTime.fromMillisecondsSinceEpoch(0);
        }
      }
      return (
        origin: j['origin'] as String? ?? '',
        deletedAt: deletedAt,
        isDirectory: j['is_directory'] as bool? ?? false,
      );
    } catch (_) {
      return null;
    }
  }

  /// 回收站条目的元信息；不存在时返回 null
  static ({String origin, DateTime deletedAt, bool isDirectory})?
      trashMeta(String trashPath) {
    final f = File(_metaFileOf(trashPath));
    if (!f.existsSync()) return null;
    try {
      final j = (jsonDecode(f.readAsStringSync()) as Map)
          .cast<String, dynamic>();
      return (
        origin: j['origin'] as String? ?? '',
        deletedAt:
            DateTime.tryParse(j['deleted_at'] as String? ?? '') ??
                File(trashPath).statSync().modified,
        isDirectory: j['is_directory'] as bool? ?? false,
      );
    } catch (_) {
      return null;
    }
  }

  /// 从回收站恢复到原位置（原目录不存在则重建，重名自动序号）
  static Future<String> restoreFromTrash(String trashPath) async {
    final r = NativeCore.ops(op: 'restore', a: trashPath);
    final String dest;
    if (r != null && !r.ok) throw FileListException(r.error ?? '恢复失败');
    if (r != null) {
      dest = r.path;
    } else {
      final meta = await trashMetaAsync(trashPath);
      final name = p.basename(trashPath);
      if (meta == null) throw FileListException('回收站元信息缺失');
      final originParent = p.dirname(meta.origin);
      await Directory(originParent).create(recursive: true);
      final target = uniqueChildPath(originParent, name);
      try {
        await _rename(trashPath, target);
      } on FileSystemException {
        final isDir = FileSystemEntity.typeSync(trashPath) ==
            FileSystemEntityType.directory;
        if (isDir) {
          await _copyTree(Directory(trashPath), Directory(target));
          await Directory(trashPath).delete(recursive: true);
        } else {
          await File(trashPath).copy(target);
          await File(trashPath).delete();
        }
      }
      final metaFile = File(_metaFileOf(trashPath));
      try {
        if (await metaFile.exists()) await metaFile.delete();
      } catch (_) {}
      dest = target;
    }
    _invalidateParent(trashPath);
    _invalidateParent(dest);
    return dest;
  }


  /// 粘贴剪贴板内容到 [destDir]（目录 / 文件，重名自动序号），返回粘贴条数；
  /// [onProgress] 上报 (done, total)，单条操作 total 为 0 表示不定进度
  static List<String> conflictsFor(List<String> paths, String destDir) {
    final names = <String>[];
    for (final src in paths) {
      if (destDir == src || destDir.startsWith('$src/')) continue;
      final dest = p.join(destDir, p.basename(src));
      if (FileSystemEntity.typeSync(dest) != FileSystemEntityType.notFound) {
        names.add(p.basename(src));
      }
    }
    return names;
  }

  static Future<int> pasteInto(
    String destDir, {
    ConflictAction conflict = ConflictAction.rename,
    void Function(int done, int total)? onProgress,
  }) async {
    if (clipboardPaths.isEmpty) throw FileListException('剪贴板为空');
    final sources = List.of(clipboardPaths);
    final total = sources.length;
    if (onProgress != null) {
      onProgress(0, total > 1 ? total : 0);
    }
    var count = 0;
    final cut = clipboardCut;
    for (var i = 0; i < sources.length; i++) {
      final src = sources[i];
      try {
        final mode = conflict == ConflictAction.skip
            ? 'skip'
            : (conflict == ConflictAction.overwrite ? 'overwrite' : 'rename');
        final r = cut
            ? NativeCore.ops(op: 'transfer', a: src, b: destDir, c: mode)
            : NativeCore.ops(op: 'copy', a: src, b: destDir, c: mode);
        final String dest;
        if (r != null && !r.ok) continue;
        if (r != null) {
          dest = r.path;
          if (dest.isEmpty) continue; // 跳过自身目录内
          if (cut) _invalidateParent(src);
        } else {
          if (destDir == src || destDir.startsWith('$src/')) {
            continue; // 跳过自身目录内，不中断其余条目
          }
          final existing = p.join(destDir, p.basename(src));
          final hasConflict =
              FileSystemEntity.typeSync(existing) != FileSystemEntityType.notFound;
          if (hasConflict && conflict == ConflictAction.skip) continue;
          if (hasConflict && conflict == ConflictAction.overwrite) {
            dest = existing;
            await delete(dest);
          } else {
            dest = uniqueChildPath(destDir, p.basename(src));
          }
          final isDir =
              FileSystemEntity.typeSync(src) == FileSystemEntityType.directory;
          if (isDir) {
            await _copyTree(Directory(src), Directory(dest));
            if (cut) await Directory(src).delete(recursive: true);
          } else {
            await File(src).copy(dest);
            if (cut) await File(src).delete();
          }
          if (cut) _invalidateParent(src);
        }
        OperationHistory.instance.record(UndoAction(
          kind: cut ? 'move' : 'delete',
          title: '${cut ? '移动' : '复制'} ${p.basename(src)}',
          from: src,
          to: dest,
          time: DateTime.now(),
        ));
        count++;
      } finally {
        if (onProgress != null && total > 1) onProgress(i + 1, total);
      }
    }
    invalidateDir(destDir);
    if (cut) clearClipboard();
    if (onProgress != null && total <= 1) onProgress(1, 1);
    return count;
  }

  static Future<void> _copyTree(
    Directory src,
    Directory dest, {
    void Function()? onFile,
  }) async {
    await dest.create(recursive: true);
    await for (final entity in src.list(followLinks: false)) {
      final name = p.basename(entity.path);
      final type = FileSystemEntity.typeSync(entity.path);
      if (type == FileSystemEntityType.directory) {
        await _copyTree(entity as Directory,
            Directory(p.join(dest.path, name)),
            onFile: onFile);
      } else if (type == FileSystemEntityType.file) {
        await (entity as File).copy(p.join(dest.path, name));
        onFile?.call();
      }
    }
  }

  /// 是否为可解压格式（zip / rar / 7z / tar 及各压缩变体）
  static bool isExtractable(String extension) =>
      FileTypes.isArchive(extension);

  static String _archiveBaseName(String path) {
    var name = p.basename(path);
    name = name.replaceFirst(RegExp(r'\.\d{3}$'), '');
    final lower = name.toLowerCase();
    const suffixes = [
      '.tar.gz', '.tar.bz2', '.tar.xz', '.tar.zst', '.tar.zstd',
      '.tgz', '.tbz2', '.tbz', '.txz', '.tzst', '.tzstd',
      '.zip', '.rar', '.7z', '.tar', '.gz', '.bz2', '.xz', '.zst',
    ];
    for (final suffix in suffixes) {
      if (lower.endsWith(suffix)) {
        return name.substring(0, name.length - suffix.length);
      }
    }
    return p.basenameWithoutExtension(name);
  }

  /// 解压到当前目录下的同名文件夹，返回解出条目数；
  /// 支持 .001 / .002 等多卷压缩包，点击任意分卷自动识别整组并解压
  static Future<int> extractArchive(String zipPath, String destDir) async {
    final group = await _resolveArchiveGroup(zipPath);
    final name = group.formatName;
    final rawName = p
        .basename(group.firstPath)
        .replaceFirst(RegExp(r'\.\d{3}$'), '');
    final base = _archiveBaseName(group.firstPath);
    final outDir = uniqueChildPath(destDir, base.isEmpty ? 'archive' : base);
    await Directory(outDir).create(recursive: true);

    if (name.endsWith('.rar') || name.endsWith('.7z')) {
      final ok = await _extractWithExternalTool(group.firstPath, outDir);
      if (!ok) {
        throw FileListException(
            '当前平台缺少 7z / unrar 工具，无法解压该压缩包');
      }
      invalidateDir(destDir);
      return await _countExtractedFiles(outDir);
    }

    // 功能核心层（Rust）：单文件 zip / tar / tar.gz 无需读入内存
    if (group.parts.length == 1) {
      final lowerName = name.toLowerCase();
      if (lowerName.endsWith('.zip') ||
          lowerName.endsWith('.tar') ||
          lowerName.endsWith('.tar.gz') ||
          lowerName.endsWith('.tgz')) {
        final r = NativeCore.archiveExtract(group.firstPath, outDir);
        if (r != null && !r.ok) {
          throw FileListException(r.error ?? '解压失败');
        }
        if (r != null) {
          invalidateDir(destDir);
          return r.count;
        }
      }
    }

    try {
      final parts = List<String>.of(group.parts);
      final count = await Isolate.run(() {
        final Uint8List bytes;
        if (parts.length > 1) {
          final builder = BytesBuilder(copy: false);
          for (final part in parts) {
            builder.add(File(part).readAsBytesSync());
          }
          bytes = builder.toBytes();
        } else {
          bytes = File(parts.first).readAsBytesSync();
        }
        return _extractBytesArchive(bytes, outDir, name, rawName, base);
      });
      invalidateDir(destDir);
      return count;
    } catch (e) {
      if (group.parts.length > 1) {
        final ok = await _extractWithExternalTool(group.firstPath, outDir);
        if (ok) {
          invalidateDir(destDir);
          return await _countExtractedFiles(outDir);
        }
      }
      final message = e.toString();
      throw FileListException('解压失败：$message');
    }
  }

  static Future<({String firstPath, String formatName, List<String> parts})>
      _resolveArchiveGroup(String path) async {
    final fileName = p.basename(path);
    if (!RegExp(r'\.\d{3}$').hasMatch(fileName)) {
      return (
        firstPath: path,
        formatName: fileName.toLowerCase(),
        parts: [path],
      );
    }
    final basePath = path.substring(0, path.length - 4);
    final dir = p.dirname(path);
    final baseName = p.basename(basePath);
    final prefix = '$baseName.';
    final map = <int, String>{};
    try {
      await for (final entity in Directory(dir).list(followLinks: false)) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        if (!name.startsWith(prefix)) continue;
        final suffix = name.substring(prefix.length);
        if (!RegExp(r'^\d{3}$').hasMatch(suffix)) continue;
        final index = int.tryParse(suffix);
        if (index != null && index >= 1) map[index] = entity.path;
      }
    } catch (_) {}
    if (!map.containsKey(1)) {
      throw FileListException(
          '找不到分卷起始文件 ${p.basename(basePath)}.001');
    }
    final parts = <String>[];
    var index = 1;
    while (map.containsKey(index)) {
      parts.add(map[index]!);
      index++;
    }
    if (map.keys.any((k) => k >= index)) {
      throw FileListException('分卷文件不完整，缺少部分分卷');
    }
    return (
      firstPath: parts.first,
      formatName: p.basename(basePath).toLowerCase(),
      parts: parts,
    );
  }

  static Future<bool> _extractWithExternalTool(
      String archivePath, String outDir) async {
    Future<int?> run(String cmd, List<String> args) async {
      try {
        final result = await Process.run(cmd, args);
        return result.exitCode;
      } catch (_) {
        return null;
      }
    }

    if (await run('7z', ['x', '-y', '-o$outDir', archivePath]) == 0) {
      return true;
    }
    if (await run('unrar',
            ['x', '-o+', archivePath, '$outDir${p.separator}']) ==
        0) {
      return true;
    }
    return false;
  }

  static Future<int> _countExtractedFiles(String dir) async {
    var count = 0;
    try {
      await for (final entity
          in Directory(dir).list(recursive: true, followLinks: false)) {
        if (entity is File) count++;
      }
    } catch (_) {}
    return count;
  }

  /// 从路径读取条目信息（目录 / 文件）；不存在或无法访问时返回 null
  static FileEntry? entryOf(String path) {
    final type = FileSystemEntity.typeSync(path);
    if (type == FileSystemEntityType.notFound) return null;
    try {
      final name = p.basename(path);
      final isDir = type == FileSystemEntityType.directory;
      final stat = isDir
          ? Directory(path).statSync()
          : File(path).statSync();
      return FileEntry(
        name: name,
        path: path,
        isDirectory: isDir,
        size: isDir ? 0 : stat.size,
        modified: stat.modified,
        isHidden: name.startsWith('.'),
        extension: isDir
            ? ''
            : p.extension(name).replaceFirst('.', '').toLowerCase(),
      );
    } catch (_) {
      return null;
    }
  }

  /// 枚举目录内容：结果缓存在内存中，导航 / 返回复用缓存避免反复读盘；
  /// [forceRefresh] 为 true 时重新扫描磁盘
  static Future<List<FileEntry>> listDirectory(
    String dirPath, {
    required bool showHidden,
    required String sortMode,
    bool forceRefresh = false,
    bool sortReverse = false,
    bool foldersFirst = true,
  }) async {
    final key = p.normalize(dirPath);
    var cached = forceRefresh ? null : _dirCache[key];
    if (cached == null) {
      List<FileEntry> scanned;
      final nativeJson = NativeCore.listDir(key, showHidden: true);
      if (nativeJson != null) {
        try {
          final raw = jsonDecode(nativeJson) as List;
          scanned = raw
              .map((e) => FileEntry(
                    name: e['name'] as String,
                    path: e['path'] as String,
                    isDirectory: e['is_dir'] as bool,
                    size: (e['size'] as num).toInt(),
                    modified: DateTime.fromMillisecondsSinceEpoch(
                      (e['mtime_ms'] as num).toInt(),
                    ),
                    isHidden: e['is_hidden'] as bool,
                    extension: e['ext'] as String,
                  ))
              .toList();
        } catch (_) {
          scanned = await Isolate.run(() => scanDirSync(key));
        }
      } else {
        try {
          scanned = await Isolate.run(() => scanDirSync(key));
        } on FileSystemException catch (e) {
          throw FileListException(e.message);
        }
      }
      _dirCache[key] = scanned;
      if (_dirCache.length > _maxCachedDirs) {
        _dirCache.remove(_dirCache.keys.first);
      }
      cached = scanned;
    }
    final entries =
        cached.where((e) => showHidden || !e.isHidden).toList();
    entries.sort((a, b) {
      if (foldersFirst && a.isDirectory != b.isDirectory) {
        return a.isDirectory ? -1 : 1;
      }
      return compareEntries(a, b, sortMode, reverse: sortReverse);
    });
    return entries;
  }

  static int compareEntries(FileEntry a, FileEntry b, String sortMode,
      {bool reverse = false}) {
    var result = 0;
    switch (sortMode) {
      case 'time':
        result = b.modified.compareTo(a.modified);
      case 'size':
        result = b.size.compareTo(a.size);
      default:
        result = compareFileName(a.name, b.name);
    }
    if (result == 0) result = compareFileName(a.name, b.name);
    return reverse ? -result : result;
  }

  /// 路径所属的可访问根目录：在已知可访问位置中选包含 [path] 的最高层目录；
  /// 找不到时返回 null（调用方回退到完整路径）。
  static FileLocation? accessibleRootOf(
    String path,
    List<FileLocation> locations,
  ) {
    final norm = p.normalize(path);
    FileLocation? best;
    String? bestPath;
    for (final location in locations) {
      final root = p.normalize(location.path);
      if (!p.equals(norm, root) && !p.isWithin(root, norm)) continue;
      if (best == null || root.length < bestPath!.length) {
        best = location;
        bestPath = root;
      }
    }
    return best;
  }

  /// 路径面包屑：返回 (显示名, 绝对路径) 列表。
  /// 传入 [locations] 时只展示可访问根目录以内的路径（Android / iOS 沙盒边界），
  /// 根节点显示位置名称；不传时从文件系统根目录完整展示。
  static List<(String, String)> crumbs(
    String path, {
    List<FileLocation>? locations,
  }) {
    final normalized = p.normalize(path);
    if (locations == null || locations.isEmpty) return _fullCrumbs(normalized);
    final root = accessibleRootOf(normalized, locations);
    if (root == null) return _fullCrumbs(normalized);
    final rootPath = p.normalize(root.path);
    final rootName = root.kind == 'root' ? '根目录' : root.name;
    final result = <(String, String)>[
      (rootName.isEmpty ? p.basename(rootPath) : rootName, rootPath),
    ];
    final rel = p.relative(normalized, from: rootPath);
    if (rel == '.' || rel.isEmpty) return result;
    var acc = rootPath;
    for (final part in p.split(rel)) {
      if (part.isEmpty || part == '.') continue;
      acc = p.join(acc, part);
      result.add((part, acc));
    }
    return result;
  }

  /// 目录显示名：位置根目录使用位置名称，其余路径取末级目录名。
  static String labelFor(String path, List<FileLocation> locations) {
    final norm = p.normalize(path);
    for (final location in locations) {
      if (p.equals(p.normalize(location.path), norm)) {
        return location.kind == 'root' ? '根目录' : location.name;
      }
    }
    final name = p.basename(norm);
    return name.isEmpty ? norm : name;
  }

  /// 路径的可读展示：只显示可访问根目录以内的部分，用 ` / ` 连接。
  static String displayPath(String path, {List<FileLocation>? locations}) {
    final list = crumbs(path, locations: locations);
    if (list.isEmpty) return path;
    return list.map((e) => e.$1).join(' / ');
  }

  static List<(String, String)> _fullCrumbs(String path) {
    final result = <(String, String)>[];
    var acc = '';
    for (final part in p.split(path)) {
      if (part.isEmpty) {
        // POSIX 绝对路径 split 后的首个空段 = 根目录
        if (result.isEmpty) {
          acc = p.separator;
          result.add(('根目录', acc));
        }
        continue;
      }
      if (part == p.separator) {
        if (result.isEmpty) {
          acc = p.separator;
          result.add(('根目录', acc));
        }
        continue;
      }
      if (part.endsWith(':')) {
        acc = '$part${p.separator}';
        result.add((part, acc));
        continue;
      }
      acc = acc.isEmpty || acc.endsWith(p.separator)
          ? '$acc$part'
          : p.join(acc, part);
      result.add((part, acc));
    }
    return result;
  }

  static String parentOf(String path) {
    final parent = p.dirname(path);
    return parent == path ? path : parent;
  }

  static String formatSize(int bytes) {
    if (bytes <= 0) return '0 B';
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    var v = bytes.toDouble();
    var i = 0;
    while (v >= 1024 && i < units.length - 1) {
      v /= 1024;
      i++;
    }
    return '${i == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(v >= 100 ? 0 : 1)} ${units[i]}';
  }

  static String formatDate(DateTime dt) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${dt.year}-${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
  }

  /// 创建压缩包（zip / tar / 7z），返回生成路径
  static Future<String> createArchive(
    List<String> paths,
    String destDir,
    String baseName,
    String format,
  ) async {
    final ext = format.toLowerCase();
    final safeBase = baseName.trim().isEmpty ? 'archive' : baseName.trim();
    final dest = uniqueChildPath(destDir, '$safeBase.$ext');
    if (ext == '7z') {
      if (Platform.isAndroid || Platform.isIOS) {
        throw FileListException('当前平台缺少 7z 工具，无法创建 7z 压缩包');
      }
      try {
        final result = await Process.run('7z', ['a', '-y', dest, ...paths]);
        if (result.exitCode != 0 || !File(dest).existsSync()) {
          throw FileListException('创建 7z 失败：${result.stderr}');
        }
      } on ProcessException {
        throw FileListException('未找到 7z 工具，无法创建 7z 压缩包');
      }
    } else if (ext == 'zip' || ext == 'tar' || ext == 'tgz' || ext == 'tar.gz') {
      final fmt = ext == 'zip'
          ? 'zip'
          : (ext == 'tar.gz' || ext == 'tgz' ? 'tgz' : 'tar');
      final pathsCsv = paths.join(';');
      final r = NativeCore.archiveCreate(pathsCsv, dest, fmt);
      if (r != null && !r.ok) {
        throw FileListException(r.error ?? '创建压缩包失败');
      }
      if (r == null) {
        final pathsCopy = List<String>.of(paths);
        await Isolate.run(() => _writeArchiveFile(pathsCopy, dest, ext));
      }
    } else {
      throw FileListException('不支持的压缩包格式：$format');
    }
    invalidateDir(destDir);
    OperationHistory.instance.record(UndoAction(
      kind: 'delete',
      title: '创建压缩包 ${p.basename(dest)}',
      to: dest,
      time: DateTime.now(),
    ));
    return dest;
  }

  /// 读取压缩包内条目列表
  static Future<List<({String name, int size, bool isDirectory})>>
      listArchive(String path) async {
    final group = await _resolveArchiveGroup(path);
    final name = group.formatName;
    final lowerName = name.toLowerCase();
    // 功能核心层（Rust）：zip / tar 家族原生列表
    final nativeJson = (lowerName.endsWith('.zip') ||
            lowerName.endsWith('.tar') ||
            lowerName.endsWith('.tar.gz') ||
            lowerName.endsWith('.tgz'))
        ? NativeCore.archiveList(group.firstPath, name)
        : null;
    if (nativeJson != null) {
      final raw = jsonDecode(nativeJson) as List;
      return raw
          .map((e) => (
                name: e['name'] as String,
                size: (e['size'] as num?)?.toInt() ?? 0,
                isDirectory: e['is_dir'] as bool? ?? false,
              ))
          .toList();
    }
    if (name.endsWith('.rar') || name.endsWith('.7z')) {
      if (Platform.isAndroid || Platform.isIOS) {
        throw FileListException('当前平台不支持预览该压缩包，可直接解压');
      }
      try {
        final result =
            await Process.run('7z', ['l', '-slt', group.firstPath]);
        if (result.exitCode != 0) {
          throw FileListException('无法读取压缩包列表');
        }
        final entries = <({String name, int size, bool isDirectory})>[];
        String? currentPath;
        int currentSize = 0;
        var isDir = false;
        void flush() {
          final path = currentPath;
          if (path == null ||
              path == group.firstPath ||
              path.toLowerCase() == p.basename(group.firstPath).toLowerCase()) {
            return;
          }
          entries.add((name: path, size: currentSize, isDirectory: isDir));
        }

        for (final line in result.stdout.toString().split('\n')) {
          if (line.startsWith('Path = ')) {
            flush();
            currentPath = line.substring(7).trim();
            currentSize = 0;
            isDir = false;
          } else if (line.startsWith('Size = ')) {
            currentSize = int.tryParse(line.substring(7).trim()) ?? 0;
          } else if (line.startsWith('Folder = ')) {
            isDir = line.substring(9).trim() == '+';
          } else if (line.startsWith('Attributes = ')) {
            if (line.contains('D')) isDir = true;
          }
        }
        flush();
        return entries;
      } on ProcessException {
        throw FileListException('未找到 7z 工具，无法预览该压缩包');
      }
    }
    final parts = List<String>.of(group.parts);
    return Isolate.run(() {
      final Uint8List bytes;
      if (parts.length > 1) {
        final builder = BytesBuilder(copy: false);
        for (final part in parts) {
          builder.add(File(part).readAsBytesSync());
        }
        bytes = builder.toBytes();
      } else {
        bytes = File(parts.first).readAsBytesSync();
      }
      return _listArchiveBytes(bytes, name);
    });
  }

  /// 撤销历史操作，返回提示文案
  static Future<String> undoAction(UndoAction action) async {
    switch (action.kind) {
      case 'rename':
      case 'move':
        if (action.from.isEmpty || action.to.isEmpty) {
          throw FileListException('记录不完整');
        }
        if (FileSystemEntity.typeSync(action.to) ==
            FileSystemEntityType.notFound) {
          throw FileListException('目标已不存在');
        }
        if (FileSystemEntity.typeSync(action.from) !=
            FileSystemEntityType.notFound) {
          throw FileListException('原位置已存在同名文件');
        }
        await Directory(p.dirname(action.from)).create(recursive: true);
        await _rename(action.to, action.from);
        invalidateDir(p.dirname(action.to));
        invalidateDir(p.dirname(action.from));
        return '已撤销：${action.title}';
      case 'trash':
        if (action.to.isEmpty ||
            FileSystemEntity.typeSync(action.to) ==
                FileSystemEntityType.notFound) {
          throw FileListException('回收站条目已不存在');
        }
        await restoreFromTrash(action.to);
        return '已恢复：${p.basename(action.from)}';
      case 'create':
      case 'delete':
        if (action.to.isEmpty) throw FileListException('记录不完整');
        if (FileSystemEntity.typeSync(action.to) ==
            FileSystemEntityType.notFound) {
          throw FileListException('目标已不存在');
        }
        await delete(action.to);
        return '已撤销：${action.title}';
      default:
        throw FileListException('不支持撤销该操作');
    }
  }
}


int _extractBytesArchive(
  Uint8List bytes,
  String outDir,
  String formatName,
  String rawName,
  String base,
) {
  Archive? archive;
  Uint8List? singleFile;
  String? singleName;
  final lower = formatName.toLowerCase();

  if (lower.endsWith('.zip')) {
    archive = ZipDecoder().decodeBytes(bytes);
  } else if (lower.endsWith('.tar')) {
    archive = TarDecoder().decodeBytes(bytes);
  } else if (lower.endsWith('.tar.gz') || lower.endsWith('.tgz')) {
    archive = TarDecoder().decodeBytes(GZipDecoder().decodeBytes(bytes));
  } else if (lower.endsWith('.tar.bz2') ||
      lower.endsWith('.tbz2') ||
      lower.endsWith('.tbz')) {
    archive = TarDecoder().decodeBytes(BZip2Decoder().decodeBytes(bytes));
  } else if (lower.endsWith('.tar.xz') || lower.endsWith('.txz')) {
    archive = TarDecoder().decodeBytes(XZDecoder().decodeBytes(bytes));
  } else if (lower.endsWith('.tar.zst') ||
      lower.endsWith('.tzst') ||
      lower.endsWith('.tzstd')) {
    archive = TarDecoder().decodeBytes(ZstdDecoder().decodeBytes(bytes));
  } else if (lower.endsWith('.gz')) {
    singleFile = GZipDecoder().decodeBytes(bytes);
    singleName = rawName.substring(0, rawName.length - 3);
  } else if (lower.endsWith('.bz2')) {
    singleFile = BZip2Decoder().decodeBytes(bytes);
    singleName = rawName.substring(0, rawName.length - 4);
  } else if (lower.endsWith('.xz')) {
    singleFile = XZDecoder().decodeBytes(bytes);
    singleName = rawName.substring(0, rawName.length - 3);
  } else if (lower.endsWith('.zst') || lower.endsWith('.zstd')) {
    singleFile = ZstdDecoder().decodeBytes(bytes);
    singleName =
        rawName.substring(0, rawName.length - (lower.endsWith('.zstd') ? 5 : 4));
  } else {
    try {
      archive = ZipDecoder().decodeBytes(bytes);
    } catch (_) {
      archive = TarDecoder().decodeBytes(bytes);
    }
  }

  if (singleFile != null) {
    final outName =
        (singleName == null || singleName.isEmpty) ? base : singleName;
    final target = p.join(outDir, p.basename(outName));
    File(target).writeAsBytesSync(singleFile, flush: true);
    return 1;
  }

  var count = 0;
  final outNorm = p.normalize(outDir);
  for (final file in archive!) {
    if (file.name.startsWith('__MACOSX')) continue;
    final rel = file.name.replaceAll('\\', '/');
    final target = p.normalize(p.join(outDir, rel));
    if (target != outNorm && !target.startsWith('$outNorm${p.separator}')) {
      continue; // 防路径穿越
    }
    if (file.isFile) {
      final data = file.readBytes();
      final f = File(target);
      f.parent.createSync(recursive: true);
      f.writeAsBytesSync(data ?? const <int>[], flush: true);
      count++;
    } else {
      Directory(target).createSync(recursive: true);
    }
  }
  return count;
}


void _writeArchiveFile(List<String> paths, String dest, String format) {
  final bytes = _createArchiveBytes(paths, format);
  File(dest).writeAsBytesSync(bytes, flush: true);
}

int _addPathToArchive(Archive archive, String path, String archiveName) {
  var count = 0;
  final type = FileSystemEntity.typeSync(path);
  if (type == FileSystemEntityType.directory) {
    for (final entity in Directory(path).listSync(followLinks: false)) {
      final name = p.basename(entity.path);
      count += _addPathToArchive(archive, entity.path, '$archiveName/$name');
    }
  } else if (type == FileSystemEntityType.file) {
    final data = File(path).readAsBytesSync();
    archive.add(ArchiveFile.bytes(archiveName, data));
    count++;
  }
  return count;
}

Uint8List _createArchiveBytes(List<String> paths, String format) {
  final archive = Archive();
  for (final path in paths) {
    _addPathToArchive(archive, path, p.basename(path));
  }
  if (format == 'tar') {
    return Uint8List.fromList(TarEncoder().encode(archive));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

List<({String name, int size, bool isDirectory})> _listArchiveBytes(
    Uint8List bytes, String formatName) {
  final lower = formatName.toLowerCase();
  Archive? archive;
  if (lower.endsWith('.zip')) {
    archive = ZipDecoder().decodeBytes(bytes);
  } else if (lower.endsWith('.tar')) {
    archive = TarDecoder().decodeBytes(bytes);
  } else if (lower.endsWith('.tar.gz') || lower.endsWith('.tgz')) {
    archive = TarDecoder().decodeBytes(GZipDecoder().decodeBytes(bytes));
  } else if (lower.endsWith('.tar.bz2') ||
      lower.endsWith('.tbz2') ||
      lower.endsWith('.tbz')) {
    archive = TarDecoder().decodeBytes(BZip2Decoder().decodeBytes(bytes));
  } else if (lower.endsWith('.tar.xz') || lower.endsWith('.txz')) {
    archive = TarDecoder().decodeBytes(XZDecoder().decodeBytes(bytes));
  } else if (lower.endsWith('.tar.zst') ||
      lower.endsWith('.tzst') ||
      lower.endsWith('.tzstd')) {
    archive = TarDecoder().decodeBytes(ZstdDecoder().decodeBytes(bytes));
  } else if (lower.endsWith('.gz') ||
      lower.endsWith('.bz2') ||
      lower.endsWith('.xz') ||
      lower.endsWith('.zst')) {
    return [(name: formatName, size: 0, isDirectory: false)];
  } else {
    try {
      archive = ZipDecoder().decodeBytes(bytes);
    } catch (_) {
      archive = TarDecoder().decodeBytes(bytes);
    }
  }
  return archive
      .map((f) => (
            name: f.name,
            size: f.size,
            isDirectory: !f.isFile,
          ))
      .toList();
}

/// 在 isolate 内同步扫描目录内容（供 listDirectory 调用，避免 UI 线程反复调度 stat）
List<FileEntry> scanDirSync(String dirPath) {
  final dir = Directory(dirPath);
  if (!dir.existsSync()) {
    throw FileSystemException('目录不存在', dirPath);
  }
  final scanned = <FileEntry>[];
  for (final entity in dir.listSync(followLinks: false)) {
    final name = p.basename(entity.path);
    final hidden = name.startsWith('.');
    FileStat stat;
    try {
      stat = entity.statSync();
    } catch (_) {
      continue;
    }
    final isDir =
        stat.type == FileSystemEntityType.directory || entity is Directory;
    scanned.add(FileEntry(
      name: name,
      path: entity.path,
      isDirectory: isDir,
      size: isDir ? 0 : stat.size,
      modified: stat.modified,
      isHidden: hidden,
      extension:
          isDir ? '' : p.extension(name).replaceFirst('.', '').toLowerCase(),
    ));
  }
  return scanned;
}
