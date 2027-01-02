import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../state/models.dart';

class Storage {
  Storage._(this.rootDir);

  final String rootDir;

  String get settingsFile => p.join(rootDir, 'settings.json');

  String get favoritesFile => p.join(rootDir, 'favorites.json');

  String get backgroundFile => p.join(rootDir, 'background');

  Future<void> _settingsChain = Future.value();
  Future<void> _favoritesChain = Future.value();

  static Storage? _instance;
  static Storage get instance {
    final s = _instance;
    if (s != null) return s;
    throw StateError('Storage 未初始化');
  }

  static Future<Storage> init({String? rootDir}) async {
    final dir = rootDir ?? (throw StateError('缺少数据根目录'));
    final storage = Storage._(dir);
    await Directory(dir).create(recursive: true);
    final f = File(storage.settingsFile);
    if (!f.existsSync()) {
      await f.writeAsString(
        const JsonEncoder.withIndent('  ').convert(AppSettings().toJson()),
      );
    }
    _instance = storage;
    return storage;
  }

  AppSettings loadSettings() {
    final f = File(settingsFile);
    if (!f.existsSync()) return AppSettings();
    try {
      return AppSettings.fromJson(
        (jsonDecode(f.readAsStringSync()) as Map).cast<String, dynamic>(),
      );
    } catch (_) {
      return AppSettings();
    }
  }

  Future<void> _queuedWrite(
    Future<void> previous,
    String path,
    String data,
  ) async {
    try {
      await previous;
    } catch (_) {}
    await File(path).writeAsString(data);
  }

  Future<void> saveSettings(AppSettings s) {
    final data = const JsonEncoder.withIndent('  ').convert(s.toJson());
    final next = _queuedWrite(_settingsChain, settingsFile, data);
    _settingsChain = next;
    return next;
  }

  List<String> loadFavorites() {
    final f = File(favoritesFile);
    if (!f.existsSync()) return [];
    try {
      final list = (jsonDecode(f.readAsStringSync()) as List)
          .map((e) => e as String)
          .toList();
      return list.toSet().toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveFavorites(List<String> paths) {
    final data = const JsonEncoder.withIndent('  ').convert(paths);
    final next = _queuedWrite(_favoritesChain, favoritesFile, data);
    _favoritesChain = next;
    return next;
  }
}
