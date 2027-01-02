import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../core/file_service.dart';
import '../../state/models.dart';
import '../widgets.dart';

/// 粘贴冲突处理弹窗：跳过 / 覆盖 / 自动重命名
Future<ConflictAction?> showConflictDialog(
  BuildContext context,
  List<String> conflicts,
) {
  final preview = conflicts.take(3).join('、');
  final more = conflicts.length > 3 ? ' 等 ${conflicts.length} 项' : '';
  return showGlassDialog<ConflictAction>(
    context,
    builder: (context) => GlassDialogFrame(
      title: '目标目录存在同名文件',
      content: Text(
        '$preview$more 已存在，请选择处理方式：',
        style: const TextStyle(fontSize: 13, height: 1.45),
      ),
      actions: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: GlassButton(
                  label: '跳过',
                  expand: true,
                  onPressed: () => Navigator.pop(context, ConflictAction.skip),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: GlassButton(
                  label: '覆盖',
                  expand: true,
                  accent: Theme.of(context).colorScheme.error,
                  onPressed: () =>
                      Navigator.pop(context, ConflictAction.overwrite),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          GlassButton(
            label: '自动重命名并保留全部',
            expand: true,
            onPressed: () => Navigator.pop(context, ConflictAction.rename),
          ),
        ],
      ),
    ),
  );
}

class BatchRenameOptions {
  const BatchRenameOptions({
    required this.pattern,
    required this.typeFilter,
    this.startNumber = 1,
    this.numberDigits = 3,
  });

  /// 命名模板：固定字段 + 可变字段（{名称} = 原文件名，{编号} = 001 顺序号）
  final String pattern;

  /// 只重命名该扩展名的文件；null 表示全部
  final String? typeFilter;
  final int startNumber;
  final int numberDigits;

  /// 生成第 [index] 个文件（0 起）的新名称（不含扩展名）；失败返回 null
  String? nameFor(FileEntry entry, int index) {
    final num = startNumber + index;
    final padded = num.toString().padLeft(numberDigits, '0');
    var base = pattern.replaceAll('{编号}', padded);
    final original = p.basenameWithoutExtension(entry.name);
    base = base.replaceAll('{名称}', original);
    base = base.trim();
    if (base.isEmpty || base.contains('/') || base.contains('\\')) return null;
    return base;
  }
}

/// 批量重命名：自动识别所选文件类型，可只对某一类型重命名或全部；
/// 模板支持固定字段与可变字段（{名称} 原文件名、{编号} 001 式顺序号）
Future<BatchRenameOptions?> showBatchRenameDialog(
  BuildContext context,
  List<FileEntry> entries,
) {
  final files = entries.where((e) => !e.isDirectory).toList();
  final types = <String, int>{};
  for (final e in files) {
    if (e.extension.isNotEmpty) {
      types[e.extension] = (types[e.extension] ?? 0) + 1;
    }
  }
  final typeKeys = types.keys.toList()..sort();
  final patternCtrl = TextEditingController(text: '文件-{编号}');
  String? typeFilter;
  var pattern = '文件-{编号}';
  var startNumber = 1;
  var numberDigits = 3;

  String preview(int index) {
    var i = 0;
    for (final f in files) {
      if (typeFilter != null && f.extension != typeFilter) continue;
      if (i == index) {
        final base = BatchRenameOptions(
          pattern: pattern,
          typeFilter: typeFilter,
          startNumber: startNumber,
          numberDigits: numberDigits,
        ).nameFor(f, i);
        return base == null ? '（无效名称）' : '$base.${f.extension}';
      }
      i++;
    }
    return '—';
  }

  return showGlassDialog<BatchRenameOptions>(
    context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        final scheme = Theme.of(context).colorScheme;
        return GlassDialogFrame(
          title: '批量重命名',
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('重命名类型', style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    GlassChip(
                      label: '全部 (${files.length})',
                      selected: typeFilter == null,
                      onTap: () => setState(() => typeFilter = null),
                    ),
                    for (final t in typeKeys)
                      GlassChip(
                        label: '${t.toUpperCase()} (${types[t]})',
                        selected: typeFilter == t,
                        onTap: () => setState(() => typeFilter = t),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                _field(
                  patternCtrl,
                  '命名模板，如：照片-{编号}',
                  onChanged: (v) => setState(() => pattern = v),
                ),
                const SizedBox(height: 6),
                Text(
                  '可变字段：{编号} = 001 式顺序号，{名称} = 原文件名；'
                  '扩展名自动保留。示例：旅行-{编号} → 旅行-001.jpg',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Text('起始编号', style: const TextStyle(fontSize: 13)),
                    const Spacer(),
                    NumberStepper(
                      value: startNumber,
                      min: 0,
                      max: 99999,
                      onChanged: (v) => setState(() => startNumber = v),
                    ),
                    const SizedBox(width: 12),
                    Text('位数', style: const TextStyle(fontSize: 13)),
                    const SizedBox(width: 6),
                    GlassChip(
                      label: '2',
                      selected: numberDigits == 2,
                      onTap: () => setState(() => numberDigits = 2),
                    ),
                    GlassChip(
                      label: '3',
                      selected: numberDigits == 3,
                      onTap: () => setState(() => numberDigits = 3),
                    ),
                    GlassChip(
                      label: '4',
                      selected: numberDigits == 4,
                      onTap: () => setState(() => numberDigits = 4),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest.withValues(alpha: .4),
                    borderRadius: BorderRadius.circular(kRadiusBadge),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('预览', style: Theme.of(context).textTheme.bodySmall),
                      const SizedBox(height: 4),
                      for (var i = 0; i < 3 && i < files.length; i++)
                        Text(
                          preview(i),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            fontFamily: 'monospace',
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: Row(
            children: [
              Expanded(
                child: GlassButton(
                  label: '取消',
                  expand: true,
                  onPressed: () => Navigator.pop(context),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: GlassButton(
                  label: '确定',
                  expand: true,
                  onPressed: () => Navigator.pop(
                    context,
                    BatchRenameOptions(
                      pattern: pattern,
                      typeFilter: typeFilter,
                      startNumber: startNumber,
                      numberDigits: numberDigits,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

Widget _field(
  TextEditingController controller,
  String hint, {
  ValueChanged<String>? onChanged,
}) {
  return TextField(
    controller: controller,
    onChanged: onChanged,
    style: const TextStyle(fontSize: 13),
    decoration: InputDecoration(
      hintText: hint,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    ),
  );
}

Future<({String name, String format})?> showArchiveCreateDialog(
  BuildContext context,
) {
  final name = TextEditingController(text: '新建压缩包');
  var format = 'zip';
  return showGlassDialog<({String name, String format})>(
    context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => GlassDialogFrame(
        title: '新建压缩包',
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _field(name, '压缩包名称'),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final f in ['zip', 'tar', '7z'])
                  GlassChip(
                    label: f.toUpperCase(),
                    selected: format == f,
                    onTap: () => setState(() => format = f),
                  ),
              ],
            ),
          ],
        ),
        actions: Row(
          children: [
            Expanded(
              child: GlassButton(
                label: '取消',
                expand: true,
                onPressed: () => Navigator.pop(context),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: GlassButton(
                label: '创建',
                expand: true,
                onPressed: () =>
                    Navigator.pop(context, (name: name.text, format: format)),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
