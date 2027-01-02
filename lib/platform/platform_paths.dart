import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../state/models.dart';

class PlatformPaths {
  PlatformPaths._();

  static const _storageChannel =
      MethodChannel('flutter_filemanager/storage');

  /// Android 是否已授予"所有文件访问"权限
  static Future<bool> hasAllFilesAccess() async {
    if (!Platform.isAndroid) return true;
    try {
      return await _storageChannel.invokeMethod<bool>('hasAllFilesAccess') ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// 跳转系统"所有文件访问"授权页
  static Future<void> requestAllFilesAccess() async {
    try {
      await _storageChannel.invokeMethod('requestAllFilesAccess');
    } catch (_) {}
  }

  /// Android 首次启动时引导授权真实文件系统访问
  static Future<void> ensureStorageAccess() async {
    if (!await hasAllFilesAccess()) await requestAllFilesAccess();
  }

  /// Android 共享存储根目录（真实文件系统）
  static String get androidStorageRoot => '/storage/emulated/0';

  /// 各平台规范的应用私有数据目录：
  /// - Android / iOS：getApplicationSupportDirectory（filesDir / Library/Application Support）
  /// - Linux：$XDG_DATA_HOME/filemanager（默认 ~/.local/share/filemanager）
  /// - 其他桌面：%LOCALAPPDATA% / Application Support
  static Future<String> appDataRoot() async {
    if (Platform.isAndroid || Platform.isIOS || Platform.isMacOS) {
      final support = await getApplicationSupportDirectory();
      return p.join(support.path, 'FileManager');
    }
    if (Platform.isWindows) {
      final local = Platform.environment['LOCALAPPDATA'];
      if (local == null || local.isEmpty) {
        throw StateError('LOCALAPPDATA 未设置');
      }
      return p.join(local, 'FileManager');
    }
    final xdg = Platform.environment['XDG_DATA_HOME'];
    final home = Platform.environment['HOME'] ?? Directory.current.path;
    final base = (xdg != null && xdg.isNotEmpty)
        ? xdg
        : p.join(home, '.local', 'share');
    return p.join(base, 'filemanager');
  }

  static Future<List<FileLocation>> prepareLocations(String appRoot) async {
    if (Platform.isAndroid) {
      final ext = await getExternalStorageDirectory() ??
          await getApplicationDocumentsDirectory();
      await _seedDemoFiles(ext.path);
      final list = <FileLocation>[];
      final root = androidStorageRoot;
      if (Directory(root).existsSync()) {
        list.add(FileLocation(
          id: 'root',
          name: '内部存储',
          path: root,
          description: '设备内部存储（真实文件系统）',
          kind: 'root',
        ));
        for (final (dir, name, kind) in const [
          ('Download', '下载', 'downloads'),
          ('DCIM', '相册', 'pictures'),
          ('Pictures', '图片', 'pictures'),
          ('Music', '音乐', 'music'),
          ('Movies', '视频', 'videos'),
          ('Documents', '文档', 'documents'),
        ]) {
          final path = p.join(root, dir);
          if (!Directory(path).existsSync()) continue;
          list.add(FileLocation(
            id: 'android-$dir',
            name: name,
            path: path,
            description: path,
            kind: kind,
          ));
        }
      }
      list.add(FileLocation(
        id: 'files',
        name: '应用文件',
        path: ext.path,
        description: '应用可读写的文件目录',
        kind: 'files',
      ));
      list.add(FileLocation(
        id: 'data',
        name: '应用数据',
        path: appRoot,
        description: '设置与缓存数据目录',
        kind: 'data',
      ));
      return list;
    }
    if (Platform.isIOS) {
      final docs = await getApplicationDocumentsDirectory();
      await _seedDemoFiles(docs.path);
      return [
        FileLocation(
          id: 'docs',
          name: '我的文档',
          path: docs.path,
          description: '应用文档目录',
          kind: 'documents',
        ),
        FileLocation(
          id: 'data',
          name: '应用数据',
          path: appRoot,
          description: '应用私有数据目录',
          kind: 'data',
        ),
      ];
    }
    final home = Platform.environment['HOME'] ?? Directory.current.path;
    final list = <FileLocation>[
      FileLocation(
        id: 'home',
        name: '主目录',
        path: home,
        description: '用户主目录',
        kind: 'home',
      ),
    ];
    void addIfExists(String id, String name, String path, String kind) {
      if (Directory(path).existsSync()) {
        list.add(FileLocation(
          id: id,
          name: name,
          path: path,
          description: path,
          kind: kind,
        ));
      }
    }

    addIfExists('desktop', '桌面', p.join(home, 'Desktop'), 'desktop');
    addIfExists('documents', '文档', p.join(home, 'Documents'), 'documents');
    addIfExists('downloads', '下载', p.join(home, 'Downloads'), 'downloads');
    addIfExists('pictures', '图片', p.join(home, 'Pictures'), 'pictures');
    addIfExists('music', '音乐', p.join(home, 'Music'), 'music');
    addIfExists('videos', '视频', p.join(home, 'Videos'), 'videos');
    list.add(FileLocation(
      id: 'data',
      name: '应用数据',
      path: appRoot,
      description: '应用私有数据目录',
      kind: 'data',
    ));
    addIfExists('root', '文件系统', '/', 'root');
    return list;
  }

  /// 首页常用位置：按平台给出可访问的常用目录快捷入口
  static List<FileLocation> quickLocations(
    String appRoot,
    List<FileLocation> locations,
  ) {
    final list = <FileLocation>[];
    void add(
      String id,
      String name,
      String path,
      String kind, {
      String? description,
    }) {
      final norm = p.normalize(path);
      if (list.any((l) => p.equals(p.normalize(l.path), norm))) return;
      if (!Directory(norm).existsSync()) return;
      list.add(FileLocation(
        id: id,
        name: name,
        path: norm,
        description: description ?? norm,
        kind: kind,
      ));
    }

    if (Platform.isAndroid || Platform.isIOS) {
      final root = androidStorageRoot;
      if (!Platform.isIOS && Directory(root).existsSync()) {
        add('quick-storage', '内部存储', root, 'root', description: '设备内部存储');
        for (final (dir, name, kind) in const [
          ('Download', '下载', 'downloads'),
          ('DCIM', '相册', 'pictures'),
          ('Pictures', '图片', 'pictures'),
          ('Music', '音乐', 'music'),
          ('Movies', '视频', 'videos'),
          ('Documents', '文档', 'documents'),
        ]) {
          add('quick-$dir', name, p.join(root, dir), kind);
        }
        add('quick-data', '应用数据', appRoot, 'data', description: '设置与缓存数据目录');
        return list;
      }
      final baseLoc = locations.where(
        (l) => l.kind == 'files' || l.kind == 'documents',
      );
      final base = baseLoc.isEmpty ? null : baseLoc.first;
      final appBase = base?.path ?? appRoot;
      add(
        'quick-base',
        base?.name ?? '应用文件',
        appBase,
        base?.kind ?? 'files',
        description: '可访问的文件目录',
      );
      const folders = [
        ('文档', 'documents'),
        ('下载', 'downloads'),
        ('图片', 'pictures'),
        ('音乐', 'music'),
      ];
      for (final (name, kind) in folders) {
        add('quick-$kind', name, p.join(appBase, name), kind);
      }
      add('quick-data', '应用数据', appRoot, 'data', description: '设置与缓存数据目录');
      return list;
    }

    final home = Platform.isWindows
        ? (Platform.environment['USERPROFILE'] ??
              Platform.environment['HOME'] ??
              Directory.current.path)
        : (Platform.environment['HOME'] ?? Directory.current.path);
    add('quick-home', '主目录', home, 'home');
    const folders = [
      ('desktop', '桌面', 'Desktop'),
      ('documents', '文档', 'Documents'),
      ('downloads', '下载', 'Downloads'),
      ('pictures', '图片', 'Pictures'),
      ('music', '音乐', 'Music'),
      ('videos', '视频', 'Videos'),
    ];
    for (final (kind, name, dir) in folders) {
      add('quick-$kind', name, p.join(home, dir), kind);
    }
    add('quick-data', '应用数据', appRoot, 'data', description: '设置与缓存数据目录');
    return list;
  }

  static Future<void> _seedDemoFiles(String root) async {
    final dir = Directory(root);
    await dir.create(recursive: true);
    final entries = dir.listSync();
    if (entries.isNotEmpty) return;
    for (final name in ['文档', '下载', '图片', '音乐']) {
      await Directory(p.join(root, name)).create(recursive: true);
    }
    await File(p.join(root, '欢迎使用.txt')).writeAsString(
      '这是一个文件管理器 Demo。\n\n点击文件夹即可进入浏览，返回键可回到上一级目录。\n',
      flush: true,
    );
    await File(p.join(root, '文档', '说明.txt')).writeAsString(
      '这里用来演示文件浏览界面。\n',
      flush: true,
    );
  }
}
