import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../state/models.dart';
import '../state/operation_history.dart';
import '../platform/platform_paths.dart';
import '../state/storage.dart';
import '../platform/thumb_service.dart';

class AppState extends ChangeNotifier {
  AppState._(this.storage, this.settings, this.locations, this.favorites);

  static late AppState instance;

  final Storage storage;
  List<FileLocation> locations;
  AppSettings settings;
  List<String> favorites; // 已收藏路径（目录 / 文件），保持收藏顺序
  bool _hasBackgroundImage = false;

  static Future<AppState> init() async {
    final root = await PlatformPaths.appDataRoot();
    final storage = await Storage.init(rootDir: root);
    final locations = await PlatformPaths.prepareLocations(root);
    final state = AppState._(
      storage,
      storage.loadSettings(),
      locations,
      storage.loadFavorites(),
    );
    instance = state;
    await ThumbService.init(p.join(root, 'thumbs'));
    OperationHistory.instance.init(p.join(root, 'history.json'));
    return state;
  }

  String get appDataRoot => storage.rootDir;

  /// 授权存储后重扫平台位置列表（Android 真实文件系统目录）
  Future<void> refreshLocations() async {
    locations = await PlatformPaths.prepareLocations(storage.rootDir);
    notifyListeners();
  }

  /// 回收站根目录（应用私有，iOS 上同样位于沙盒内）
  String get trashRoot => p.join(storage.rootDir, 'trash');

  /// 应用背景图路径（应用私有数据根下的 background）
  String get backgroundImagePath => storage.backgroundFile;

  bool get hasBackgroundImage => _hasBackgroundImage;

  Future<void> setBackgroundImage(List<int> bytes) async {
    await File(backgroundImagePath).writeAsBytes(bytes, flush: true);
    _hasBackgroundImage = true;
    notifyListeners();
  }

  Future<void> clearBackgroundImage() async {
    final file = File(backgroundImagePath);
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
    _hasBackgroundImage = false;
    notifyListeners();
  }

  bool isFavorite(String path) => favorites.contains(path);

  Future<void> setFavorites(Iterable<String> paths, bool value) async {
    var changed = false;
    for (final path in paths) {
      final has = favorites.contains(path);
      if (has == value) continue;
      if (value) {
        favorites.add(path);
      } else {
        favorites.remove(path);
      }
      changed = true;
    }
    if (!changed) return;
    notifyListeners();
    await storage.saveFavorites(favorites);
  }

  Future<void> toggleFavorite(String path) =>
      setFavorites([path], !isFavorite(path));

  Future<void> _save() async {
    await storage.saveSettings(settings);
  }

  Future<void> setViewMode(String mode) async {
    settings.viewMode = mode;
    notifyListeners();
    await _save();
  }

  /// 目录的显示模式：优先使用该目录记忆的模式，否则回退全局默认
  String viewModeFor(String dirPath) =>
      settings.dirViewModes[dirPath] ?? settings.viewMode;

  Future<void> setDirViewMode(String dirPath, String mode) async {
    if (settings.dirViewModes[dirPath] == mode && settings.viewMode == mode) {
      return;
    }
    settings.dirViewModes[dirPath] = mode;
    settings.viewMode = mode;
    notifyListeners();
    await _save();
  }

  Future<void> setSortMode(String mode) async {
    settings.sortMode = mode;
    notifyListeners();
    await _save();
  }

  Future<void> setShowHidden(bool value) async {
    settings.showHidden = value;
    notifyListeners();
    await _save();
  }

  Future<void> setBackground(int value) async {
    settings.background = value;
    notifyListeners();
    await _save();
  }

  Future<void> setGridColumns(int value) async {
    settings.gridColumns = value;
    notifyListeners();
    await _save();
  }

  Future<void> setShowBreadcrumb(bool value) async {
    settings.showBreadcrumb = value;
    notifyListeners();
    await _save();
  }

  Future<void> setBorderless(bool value) async {
    settings.borderless = value;
    notifyListeners();
    await _save();
  }

  Future<void> setSortReverse(bool value) async {
    settings.sortReverse = value;
    notifyListeners();
    await _save();
  }

  Future<void> setFoldersFirst(bool value) async {
    settings.foldersFirst = value;
    notifyListeners();
    await _save();
  }

  Future<void> setPdfColumns(int value) async {
    final columns = value.clamp(1, 4);
    if (settings.pdfColumns == columns) return;
    settings.pdfColumns = columns;
    notifyListeners();
    await _save();
  }

  Future<void> addRecentDir(String dir) async {
    if (dir.isEmpty) return;
    final list = settings.recentDirs;
    list.remove(dir);
    list.insert(0, dir);
    if (list.length > 20) list.removeRange(20, list.length);
    await _save();
  }

  int? videoPosition(String path) => settings.videoPositions[path];

  Future<void> saveVideoPosition(String path, int ms) async {
    if (ms <= 0) {
      settings.videoPositions.remove(path);
    } else {
      settings.videoPositions[path] = ms;
      if (settings.videoPositions.length > 100) {
        settings.videoPositions.remove(settings.videoPositions.keys.first);
      }
    }
    await _save();
  }

  Future<void> setShowMediaStrip(bool value) async {
    settings.showMediaStrip = value;
    notifyListeners();
    await _save();
  }

  Future<void> setShowProgressMs(bool value) async {
    settings.showProgressMs = value;
    notifyListeners();
    await _save();
  }

  Future<void> setGlassLevel(int value) async {
    final level = value.clamp(0, 100);
    if (settings.glassLevel == level) return;
    settings.glassLevel = level;
    notifyListeners();
    await _save();
  }

  Future<void> setGlassAdaptiveColor(bool value) async {
    settings.glassAdaptiveColor = value;
    notifyListeners();
    await _save();
  }

  Future<void> setShowLineNumbers(bool value) async {
    settings.showLineNumbers = value;
    notifyListeners();
    await _save();
  }

  Future<void> setPreferNativePlayer(bool value) async {
    settings.preferNativePlayer = value;
    notifyListeners();
    await _save();
  }
}
