import 'dart:async';

import 'package:flutter/material.dart';

import '../state/task_center.dart';
import 'widgets.dart';

class OperationProgressState {
  const OperationProgressState({
    required this.label,
    this.done = 0,
    this.total = 0,
    this.busy = false,
  });

  final String label;
  final int done;
  final int total;
  final bool busy;

  double? get value => total > 0 ? (done / total).clamp(0.0, 1.0) : null;
}

/// 全局操作进度：导入 / 复制 / 移动 / 删除等耗时操作显示屏幕进度条
class OperationProgress {
  OperationProgress._();

  static final ValueNotifier<OperationProgressState?> notifier = ValueNotifier(
    null,
  );
  static String? _activeTaskId;

  static void start(String label, {bool busy = false}) {
    _activeTaskId = TaskCenter.instance.create(label);
    notifier.value = OperationProgressState(label: label, busy: busy);
  }

  static void update(int done, int total, {String? label}) {
    final current = notifier.value;
    final name = label ?? current?.label ?? '';
    if (_activeTaskId != null) {
      TaskCenter.instance.update(_activeTaskId!, done, total);
    }
    notifier.value = OperationProgressState(
      label: name,
      done: done,
      total: total,
    );
  }

  static void finish({bool failed = false}) {
    if (_activeTaskId != null) {
      TaskCenter.instance.finish(_activeTaskId!, failed: failed);
      _activeTaskId = null;
    }
    notifier.value = null;
  }
}

/// 在全局进度条展示下执行异步任务；[onProgress] 上报 (done, total)，
/// total 为 0 时显示不定进度
Future<T> runWithProgress<T>(
  String label,
  Future<T> Function(void Function(int done, int total) onProgress) task,
) async {
  OperationProgress.start(label);
  var failed = false;
  try {
    return await task((done, total) {
      OperationProgress.update(done, total);
    });
  } catch (_) {
    failed = true;
    rethrow;
  } finally {
    OperationProgress.finish(failed: failed);
  }
}

/// 居中旋转加载状态：任务耗时超过短暂延迟后才显示，避免快速操作闪烁
Future<T> runWithBusy<T>(String label, Future<T> Function() task) async {
  var shown = false;
  final timer = Timer(const Duration(milliseconds: 120), () {
    shown = true;
    OperationProgress.start(label, busy: true);
  });
  var failed = false;
  try {
    return await task();
  } catch (_) {
    failed = true;
    rethrow;
  } finally {
    timer.cancel();
    if (shown) OperationProgress.finish(failed: failed);
  }
}

class OperationProgressOverlay extends StatelessWidget {
  const OperationProgressOverlay({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ValueListenableBuilder<OperationProgressState?>(
      valueListenable: OperationProgress.notifier,
      builder: (context, state, _) {
        if (state == null) return const SizedBox.shrink();
        final fg = glassIsDark(context) ? Colors.white : scheme.onSurface;
        return AbsorbPointer(
          child: Center(
            child: GlassSurface(
              width: 260,
              shape: GlassShape.panel,
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
              blur: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    state.label.isEmpty ? '处理中…' : state.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14, color: fg),
                  ),
                  const SizedBox(height: 12),
                  if (state.busy)
                    const Center(
                      child: SizedBox(
                        width: 26,
                        height: 26,
                        child: CircularProgressIndicator(strokeWidth: 2.4),
                      ),
                    )
                  else ...[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(kRadiusMedia),
                      child: LinearProgressIndicator(
                        value: state.value,
                        minHeight: 6,
                        backgroundColor: scheme.surfaceContainerHighest
                            .withValues(alpha: .8),
                      ),
                    ),
                    if (state.total > 1) ...[
                      const SizedBox(height: 6),
                      Text(
                        '${state.done} / ${state.total}',
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: fg.withValues(alpha: .75)),
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
