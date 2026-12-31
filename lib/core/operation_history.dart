import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

class UndoAction {
  UndoAction({
    required this.kind,
    required this.title,
    this.from = '',
    this.to = '',
    required this.time,
  });

  final String kind; // rename / move / trash / create / delete
  final String title;
  final String from;
  final String to;
  final DateTime time;

  Map<String, dynamic> toJson() => {
    'kind': kind,
    'title': title,
    'from': from,
    'to': to,
    'time': time.toIso8601String(),
  };

  static UndoAction? fromJson(Map<String, dynamic> j) {
    try {
      return UndoAction(
        kind: j['kind'] as String,
        title: j['title'] as String? ?? '',
        from: j['from'] as String? ?? '',
        to: j['to'] as String? ?? '',
        time: DateTime.parse(j['time'] as String),
      );
    } catch (_) {
      return null;
    }
  }
}

/// 文件操作历史：记录可撤销操作并持久化到应用数据目录
class OperationHistory extends ChangeNotifier {
  OperationHistory._();

  static final OperationHistory instance = OperationHistory._();
  static const _maxItems = 100;

  String _file = '';
  final List<UndoAction> actions = [];
  Future<void> _saveChain = Future.value();

  void init(String historyPath) {
    _file = historyPath;
    _load();
  }

  void _load() {
    try {
      final f = File(_file);
      if (!f.existsSync()) return;
      final raw = jsonDecode(f.readAsStringSync()) as List;
      actions
        ..clear()
        ..addAll(
          raw
              .whereType<Map>()
              .map((e) => UndoAction.fromJson(e.cast<String, dynamic>()))
              .whereType<UndoAction>(),
        );
    } catch (_) {}
  }

  Future<void> _save() {
    if (_file.isEmpty) return Future.value();
    final data = const JsonEncoder.withIndent('  ')
        .convert(actions.map((e) => e.toJson()).toList());
    final path = _file;
    final next = _saveChain.then((_) async {
      try {
        await File(path).writeAsString(data, flush: true);
      } catch (_) {}
    });
    _saveChain = next;
    return next;
  }

  void record(UndoAction action) {
    actions.add(action);
    if (actions.length > _maxItems) {
      actions.removeRange(0, actions.length - _maxItems);
    }
    _save();
    notifyListeners();
  }

  Future<void> removeAt(int index) async {
    if (index < 0 || index >= actions.length) return;
    actions.removeAt(index);
    await _save();
    notifyListeners();
  }

  Future<void> clear() async {
    actions.clear();
    await _save();
    notifyListeners();
  }

  static String defaultTitle(UndoAction a) {
    final name = a.to.isNotEmpty ? p.basename(a.to) : p.basename(a.from);
    return a.title.isEmpty ? name : a.title;
  }
}
