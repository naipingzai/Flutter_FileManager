import 'package:flutter/material.dart';

import '../../core/file_service.dart';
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
    required this.prefix,
    required this.suffix,
    required this.find,
    required this.replace,
  });

  final String prefix;
  final String suffix;
  final String find;
  final String replace;
}

Future<BatchRenameOptions?> showBatchRenameDialog(BuildContext context) {
  final prefix = TextEditingController();
  final suffix = TextEditingController();
  final find = TextEditingController();
  final replace = TextEditingController();
  return showGlassDialog<BatchRenameOptions>(
    context,
    builder: (context) => GlassDialogFrame(
      title: '批量重命名',
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _field(prefix, '前缀（加在名称前）'),
            const SizedBox(height: 8),
            _field(suffix, '后缀（加在扩展名前）'),
            const SizedBox(height: 8),
            _field(find, '查找文本'),
            const SizedBox(height: 8),
            _field(replace, '替换为'),
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '仅替换名称部分，扩展名保持不变',
                style: Theme.of(context).textTheme.bodySmall,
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
                  prefix: prefix.text,
                  suffix: suffix.text,
                  find: find.text,
                  replace: replace.text,
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

Widget _field(TextEditingController controller, String hint) {
  return TextField(
    controller: controller,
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
