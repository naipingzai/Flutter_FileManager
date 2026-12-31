import 'package:flutter/material.dart';

import '../glass.dart';

class SortPanel extends StatelessWidget {
  const SortPanel({
    super.key,
    required this.current,
    required this.onSelected,
    this.reverse = false,
    this.onToggleReverse,
    this.foldersFirst = true,
    this.onToggleFoldersFirst,
  });

  final String current;
  final ValueChanged<String> onSelected;
  final bool reverse;
  final VoidCallback? onToggleReverse;
  final bool foldersFirst;
  final VoidCallback? onToggleFoldersFirst;

  Widget _row(
    BuildContext context, {
    required IconData icon,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final row = Row(
      children: [
        Icon(icon, size: 17, color: scheme.onSurfaceVariant),
        const SizedBox(width: 8),
        Expanded(child: Text(label, style: const TextStyle(fontSize: 14))),
        if (selected) Icon(Icons.check, size: 16, color: scheme.primary),
      ],
    );
    return GlassTap(
      onTap: onTap,
      child: selected
          ? GlassSurface(
              shape: GlassShape.inner,
              tintColor: scheme.primary,
              blur: false,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: row,
            )
          : Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: row,
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const items = [
      ('name', '名称', Icons.sort_by_alpha),
      ('time', '时间', Icons.schedule),
      ('size', '大小', Icons.data_usage),
    ];
    return GlassSurface(
      width: 168,
      shape: GlassShape.panel,
      padding: const EdgeInsets.all(6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (value, label, icon) in items)
            _row(
              context,
              icon: icon,
              label: label,
              selected: value == current,
              onTap: () => onSelected(value),
            ),
          if (onToggleFoldersFirst != null)
            _row(
              context,
              icon: foldersFirst
                  ? Icons.folder_special
                  : Icons.folder_off_outlined,
              label: '文件夹优先',
              selected: foldersFirst,
              onTap: onToggleFoldersFirst!,
            ),
          if (onToggleReverse != null) ...[
            Divider(height: 8, color: scheme.outlineVariant),
            _row(
              context,
              icon: reverse ? Icons.arrow_downward : Icons.arrow_upward,
              label: '反向排序',
              selected: reverse,
              onTap: onToggleReverse!,
            ),
          ],
        ],
      ),
    );
  }
}
