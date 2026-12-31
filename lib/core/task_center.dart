import 'package:flutter/foundation.dart';

enum TaskState { running, done, failed }

class TaskEntry {
  TaskEntry({
    required this.id,
    required this.title,
    required this.startedAt,
  });

  final String id;
  final String title;
  final DateTime startedAt;
  DateTime? finishedAt;
  int done = 0;
  int total = 0;
  TaskState state = TaskState.running;

  double? get progress => total > 0 ? (done / total).clamp(0.0, 1.0) : null;
}

/// 后台任务中心：统一记录正在进行与已完成的耗时操作
class TaskCenter extends ChangeNotifier {
  TaskCenter._();

  static final TaskCenter instance = TaskCenter._();
  static const _maxEntries = 80;

  final List<TaskEntry> tasks = [];
  int _seq = 0;

  String create(String title) {
    final id = 'task_${DateTime.now().microsecondsSinceEpoch}_${_seq++}';
    tasks.insert(0, TaskEntry(id: id, title: title, startedAt: DateTime.now()));
    if (tasks.length > _maxEntries) {
      tasks.removeRange(_maxEntries, tasks.length);
    }
    notifyListeners();
    return id;
  }

  void update(String id, int done, int total) {
    final task = _find(id);
    if (task == null) return;
    task.done = done;
    task.total = total;
    notifyListeners();
  }

  void finish(String id, {bool failed = false}) {
    final task = _find(id);
    if (task == null) return;
    task.state = failed ? TaskState.failed : TaskState.done;
    task.finishedAt = DateTime.now();
    notifyListeners();
  }

  TaskEntry? _find(String id) {
    for (final task in tasks) {
      if (task.id == id) return task;
    }
    return null;
  }

  void clearFinished() {
    tasks.removeWhere((t) => t.state != TaskState.running);
    notifyListeners();
  }
}
