import 'package:flutter/material.dart';

import '../../state/models.dart';
import '../widgets.dart';

class ConvertSelection {
  const ConvertSelection({required this.target, required this.lossless});

  final String target;
  final bool lossless;
}

/// 选择目标格式与是否无损的弹窗；取消返回 null
Future<ConvertSelection?> showConvertDialog(
  BuildContext context,
  FileEntry entry,
  List<String> targets, {
  required bool isMedia,
}) {
  String? selected;
  var lossless = true;
  return showGlassDialog<ConvertSelection>(
    context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => GlassDialogFrame(
        title: '格式转换',
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${entry.name} → 选择目标格式',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final target in targets)
                    GlassChip(
                      label: target.toUpperCase(),
                      selected: selected == target,
                      onTap: () => setState(() => selected = target),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('无损转换', style: TextStyle(fontSize: 13)),
                        const SizedBox(height: 2),
                        Text(
                          isMedia
                              ? (selected == 'wav'
                                    ? 'WAV 目标自动编码为 PCM（16-bit），保证播放器兼容'
                                    : '流复制不重新编码，目标格式需兼容源编码')
                              : 'PNG / BMP / TIFF / GIF / ICO / TGA 无损；WebP 无损编码，JPG 本身有损',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  GlassSwitch(
                    value: lossless,
                    onChanged: (v) => setState(() => lossless = v),
                  ),
                ],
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
                label: '转换',
                expand: true,
                onPressed: selected == null
                    ? null
                    : () => Navigator.pop(
                        context,
                        ConvertSelection(target: selected!, lossless: lossless),
                      ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
