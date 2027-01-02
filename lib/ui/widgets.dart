import 'dart:math' as math;

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../core/file_types.dart';
import '../state/models.dart';
import '../platform/thumb_service.dart';
import 'app_image.dart';
import 'file_visual.dart';
import 'glass.dart';
import 'no_glass.dart';
import 'theme.dart';

export 'glass.dart';
export 'no_glass.dart';

class AppScrollbar extends StatelessWidget {
  const AppScrollbar({
    super.key,
    required this.controller,
    required this.child,
  });

  final ScrollController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ScrollbarTheme(
      data: ScrollbarTheme.of(context).copyWith(
        thickness: const WidgetStatePropertyAll(8.0),
        thumbVisibility: const WidgetStatePropertyAll(true),
        radius: const Radius.circular(4),
        crossAxisMargin: 2,
        mainAxisMargin: 4,
      ),
      child: Scrollbar(
        controller: controller,
        thumbVisibility: true,
        interactive: true,
        child: child,
      ),
    );
  }
}

/// 居中液态玻璃弹窗：透明遮罩 120ms 淡入，面板自身模糊，点击外部关闭
Future<T?> showGlassDialog<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  bool dismissOnTapInside = false,
}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: '关闭',
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 120),
    transitionBuilder: (context, animation, secondaryAnimation, child) =>
        FadeTransition(opacity: animation, child: child),
    pageBuilder: (dialogContext, _, __) {
      Widget panel = builder(dialogContext);
      if (dismissOnTapInside) {
        panel = GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => Navigator.of(dialogContext).pop(),
          child: panel,
        );
      } else {
        panel = Listener(behavior: HitTestBehavior.opaque, child: panel);
      }
      return Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: barrierDismissible
                ? () => Navigator.of(dialogContext).pop()
                : null,
            child: const SizedBox.expand(),
          ),
          SafeArea(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 32,
                  vertical: 24,
                ),
                child: panel,
              ),
            ),
          ),
        ],
      );
    },
  );
}

Future<bool> showConfirmDialog(
  BuildContext context, {
  required String title,
  required String content,
  String confirmLabel = '确定',
  String cancelLabel = '取消',
  bool destructive = false,
}) async {
  final scheme = Theme.of(context).colorScheme;
  final ok = await showGlassDialog<bool>(
    context,
    builder: (context) => GlassDialogFrame(
      title: title,
      content: Text(
        content,
        style: const TextStyle(fontSize: 13, height: 1.45),
      ),
      actions: Row(
        children: [
          Expanded(
            child: GlassButton(
              label: cancelLabel,
              expand: true,
              onPressed: () => Navigator.pop(context, false),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: GlassButton(
              label: confirmLabel,
              expand: true,
              accent: destructive ? scheme.error : scheme.primary,
              onPressed: () => Navigator.pop(context, true),
            ),
          ),
        ],
      ),
    ),
  );
  return ok ?? false;
}

/// 居中提示弹窗：无标题无按钮，点击任意位置关闭
Future<void> showInfoDialog(BuildContext context, {required String content}) {
  FocusManager.instance.primaryFocus?.unfocus();
  return showGlassDialog<void>(
    context,
    dismissOnTapInside: true,
    builder: (context) {
      final dark = glassIsDark(context);
      final scheme = Theme.of(context).colorScheme;
      return Material(
        type: MaterialType.transparency,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: GlassSurface(
            shape: GlassShape.panel,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
            child: Text(
              content,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                height: 1.45,
                color: dark ? Colors.white : scheme.onSurface,
              ),
            ),
          ),
        ),
      );
    },
  );
}

class DockSpace extends InheritedWidget {
  const DockSpace({super.key, required this.bottom, required super.child});

  final double bottom;

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DockSpace>()?.bottom ?? 0;

  @override
  bool updateShouldNotify(DockSpace oldWidget) => oldWidget.bottom != bottom;
}

class CardBox extends StatelessWidget {
  const CardBox({
    super.key,
    required this.child,
    this.padding,
    this.minHeight,
    this.height,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;

  final double? minHeight;

  final double? height;

  @override
  Widget build(BuildContext context) {
    return GlassSurface(
      shape: GlassShape.panel,
      padding: padding ?? const EdgeInsets.all(16),
      height: height,
      child: Container(
        constraints: minHeight != null
            ? BoxConstraints(minHeight: minHeight!)
            : null,
        alignment: (minHeight != null || height != null)
            ? Alignment.centerLeft
            : null,
        child: child,
      ),
    );
  }
}

class IconTextButton extends StatelessWidget {
  const IconTextButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap; // null 表示禁用
  final Color? color; // 图标/文字主色（默认 onSurface）

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = onTap != null;
    final c = !enabled
        ? scheme.onSurface.withValues(alpha: .38)
        : (color ?? scheme.onSurface);
    return GlassTap(
      scale: enabled,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18, color: c),
            const SizedBox(height: 1),
            Text(
              label,
              style: TextStyle(fontSize: 11, height: 1.2, color: c),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }
}

class StatusChip extends StatelessWidget {
  const StatusChip({super.key, required this.label, this.color});

  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final c = color ?? scheme.primary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: NoGlass.decoration(
        color: c.withValues(alpha: .15),
        borderRadius: BorderRadius.circular(kRadiusBadge),
      ),
      child: Text(label, style: TextStyle(fontSize: 11, color: c)),
    );
  }
}

class CountBadge extends StatelessWidget {
  const CountBadge({super.key, required this.count, required this.child});

  final int count;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        child,
        if (count > 0)
          Positioned(
            top: -5,
            right: -7,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              constraints: const BoxConstraints(minWidth: 15),
              decoration: BoxDecoration(
                color: AppColors.badge,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: Theme.of(context).cardColor,
                  width: 1,
                ),
              ),
              alignment: Alignment.center,
              child: Text(
                count > 99 ? '99+' : '$count',
                style: const TextStyle(
                  fontSize: 10,
                  height: 1.2,
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// 设置项轻玻璃容器：无模糊，保留 1px 描边与纯色底
class SettingTile extends StatelessWidget {
  const SettingTile({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: GlassSurface(
        shape: GlassShape.inner,
        padding: padding,
        blur: false,
        child: child,
      ),
    );
  }
}

class SettingRow extends StatelessWidget {
  const SettingRow({
    super.key,
    required this.title,
    required this.trailing,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    return SettingTile(
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontSize: 14)),
                if (subtitle != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      subtitle!,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          trailing,
        ],
      ),
    );
  }
}

class NumberStepper extends StatelessWidget {
  const NumberStepper({
    super.key,
    required this.value,
    required this.onChanged,
    this.min = 0,
    this.max = 32,
    this.step = 1,
  });

  final int value;
  final ValueChanged<int> onChanged;
  final int min;
  final int max;
  final int step;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CompactIconButton(
          icon: Icons.remove_circle_outline,
          tooltip: '减少',
          onPressed: value - step >= min ? () => onChanged(value - step) : null,
        ),
        SizedBox(
          width: 44,
          child: Text(
            step > 1 ? '${value ~/ step * step}s' : '$value',
            textAlign: TextAlign.center,
          ),
        ),
        CompactIconButton(
          icon: Icons.add_circle_outline,
          tooltip: '增加',
          onPressed: value + step <= max ? () => onChanged(value + step) : null,
        ),
      ],
    );
  }
}

String formatBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var v = bytes.toDouble();
  var u = 0;
  while (v >= 1024 && u < units.length - 1) {
    v /= 1024;
    u++;
  }
  return u == 0
      ? '${v.toStringAsFixed(0)} B'
      : '${v.toStringAsFixed(1)} ${units[u]}';
}

String formatSpeed(double bytesPerSecond) {
  if (bytesPerSecond <= 0) return '0 B/s';
  return '${formatBytes(bytesPerSecond.round())}/s';
}

/// 居中加载提示框：玻璃面板 + 转圈 + 文案，用于异步等待中的页面与局部区域
class CenteredLoadingBox extends StatelessWidget {
  const CenteredLoadingBox({
    super.key,
    this.label = '正在加载…',
    this.detail,
    this.compact = false,
    this.width,
  });

  final String label;
  final String? detail;
  final bool compact;
  final double? width;

  @override
  Widget build(BuildContext context) {
    final dark = glassIsDark(context);
    final scheme = Theme.of(context).colorScheme;
    final fg = dark ? Colors.white : scheme.onSurface;
    final sub = dark
        ? Colors.white.withValues(alpha: .68)
        : scheme.onSurfaceVariant;
    final size = compact ? 20.0 : 26.0;
    final boxWidth = (width ?? (compact ? null : 220.0))?.clamp(
      0.0,
      MediaQuery.sizeOf(context).width - 48,
    );
    return Center(
      child: GlassSurface(
        shape: GlassShape.panel,
        width: boxWidth,
        padding: compact
            ? const EdgeInsets.all(12)
            : const EdgeInsets.fromLTRB(20, 18, 20, 16),
        blur: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: size,
              height: size,
              child: const CircularProgressIndicator(strokeWidth: 2.2),
            ),
            if (label.isNotEmpty) ...[
              SizedBox(height: compact ? 8 : 10),
              Text(
                label,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: compact ? 12 : 13,
                  fontWeight: FontWeight.w500,
                  color: fg,
                ),
              ),
            ],
            if (detail != null && detail!.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                detail!,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: sub),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class EmptyPlaceholder extends StatelessWidget {
  const EmptyPlaceholder({super.key, required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 48, color: scheme.outline),
          const SizedBox(height: 10),
          Text(text, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }
}

class AdaptiveActionRow extends MultiChildRenderObjectWidget {
  const AdaptiveActionRow({
    super.key,
    required super.children,
    this.spacing = 8,
    this.runSpacing = 8,
    this.minChildWidth = 108,
  });

  final double spacing;
  final double runSpacing;

  final double minChildWidth;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderAdaptiveActionRow(
        spacing: spacing,
        runSpacing: runSpacing,
        minChildWidth: minChildWidth,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderAdaptiveActionRow renderObject,
  ) {
    renderObject
      ..spacing = spacing
      ..runSpacing = runSpacing
      ..minChildWidth = minChildWidth;
  }
}

class NoShrink extends ParentDataWidget<_AdaptiveRowParentData> {
  const NoShrink({super.key, required super.child});

  @override
  void applyParentData(RenderObject renderObject) {
    final pd = renderObject.parentData;
    if (pd is _AdaptiveRowParentData && !pd.noShrink) {
      pd.noShrink = true;
      final parent = renderObject.parent;
      if (parent is RenderAdaptiveActionRow) {
        parent.markNeedsLayout();
      }
    }
  }

  @override
  Type get debugTypicalAncestorWidgetClass => AdaptiveActionRow;
}

class _AdaptiveRowParentData extends ContainerBoxParentData<RenderBox> {
  bool noShrink = false;
}

class RenderAdaptiveActionRow extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _AdaptiveRowParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _AdaptiveRowParentData> {
  RenderAdaptiveActionRow({
    required double spacing,
    required double runSpacing,
    required double minChildWidth,
  }) : _spacing = spacing,
       _runSpacing = runSpacing,
       _minChildWidth = minChildWidth;

  double _spacing;
  double get spacing => _spacing;
  set spacing(double v) {
    if (_spacing == v) return;
    _spacing = v;
    markNeedsLayout();
  }

  double _runSpacing;
  double get runSpacing => _runSpacing;
  set runSpacing(double v) {
    if (_runSpacing == v) return;
    _runSpacing = v;
    markNeedsLayout();
  }

  double _minChildWidth;
  double get minChildWidth => _minChildWidth;
  set minChildWidth(double v) {
    if (_minChildWidth == v) return;
    _minChildWidth = v;
    markNeedsLayout();
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _AdaptiveRowParentData) {
      child.parentData = _AdaptiveRowParentData();
    }
  }

  bool _rowFeasible(
    List<int> row,
    List<double> natW,
    List<_AdaptiveRowParentData> pds,
    double avail,
  ) {
    var need = spacing * (row.length - 1);
    for (final i in row) {
      need += pds[i].noShrink ? natW[i] : math.min(natW[i], minChildWidth);
    }
    return need <= avail;
  }

  @override
  void performLayout() {
    final boxes = <RenderBox>[];
    final pds = <_AdaptiveRowParentData>[];
    for (
      RenderBox? child = firstChild;
      child != null;
      child = childAfter(child)
    ) {
      boxes.add(child);
      pds.add(child.parentData as _AdaptiveRowParentData);
    }
    final n = boxes.length;
    final natW = List<double>.filled(n, 0);
    var natSum = 0.0;
    for (var i = 0; i < n; i++) {
      boxes[i].layout(const BoxConstraints(), parentUsesSize: true);
      natW[i] = boxes[i].size.width;
      natSum += natW[i];
    }
    final hasBounded = constraints.hasBoundedWidth;
    final avail = hasBounded
        ? constraints.maxWidth
        : natSum + spacing * math.max(0, n - 1);

    final rows = List<List<int>>.empty(growable: true);
    var cur = <int>[];
    for (var i = 0; i < n; i++) {
      if (cur.isNotEmpty && !_rowFeasible([...cur, i], natW, pds, avail)) {
        rows.add(cur);
        cur = <int>[i];
      } else {
        cur.add(i);
      }
    }
    if (cur.isNotEmpty) rows.add(cur);

    var y = 0.0;
    for (final row in rows) {
      final m = row.length;
      final budget = math.max(0.0, avail - spacing * (m - 1));
      var rowNat = 0.0;
      var rowLo = 0.0;
      for (final i in row) {
        rowNat += natW[i];
        rowLo += pds[i].noShrink ? natW[i] : math.min(natW[i], minChildWidth);
      }
      final widths = List<double>.generate(m, (k) => natW[row[k]]);
      if (rowNat > budget) {
        final deficit = rowNat - budget;
        final capacity = rowNat - rowLo; // 全部可缩小项压到下限的总量
        if (deficit <= capacity) {
          for (var k = 0; k < m; k++) {
            final i = row[k];
            final lo = math.min(natW[i], minChildWidth);
            if (!pds[i].noShrink && natW[i] > lo) {
              widths[k] = natW[i] - (natW[i] - lo) * deficit / capacity;
            }
          }
        } else {
          for (var k = 0; k < m; k++) {
            widths[k] = math.max(24, math.min(natW[row[k]], budget));
          }
        }
      }
      var x = 0.0;
      var rowH = 0.0;
      for (var k = 0; k < m; k++) {
        final child = boxes[row[k]];
        child.layout(
          BoxConstraints.tightFor(width: math.max(0, widths[k])),
          parentUsesSize: true,
        );
        (child.parentData as _AdaptiveRowParentData).offset = Offset(x, y);
        x += widths[k] + spacing;
        rowH = math.max(rowH, child.size.height);
      }
      y += rowH + runSpacing;
    }
    if (rows.isNotEmpty) y -= runSpacing;
    size = constraints.constrain(
      Size(
        hasBounded
            ? constraints.maxWidth
            : natSum + spacing * math.max(0, n - 1),
        y,
      ),
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    return defaultHitTestChildren(result, position: position);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    defaultPaint(context, offset);
  }
}

/// 统一样式输入弹窗（新建 / 重命名等），返回输入内容；取消返回 null
Future<String?> showInputDialog(
  BuildContext context, {
  required String title,
  String initial = '',
  String hint = '',
  String confirmLabel = '确定',
}) async {
  final controller = TextEditingController(text: initial);
  final ok = await showGlassDialog<String>(
    context,
    builder: (context) => GlassDialogFrame(
      title: title,
      content: TextField(
        controller: controller,
        autofocus: true,
        style: const TextStyle(fontSize: 14),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(
            fontSize: 13,
            color: Theme.of(context).hintColor,
          ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 10,
          ),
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
              label: confirmLabel,
              expand: true,
              onPressed: () => Navigator.pop(context, controller.text),
            ),
          ),
        ],
      ),
    ),
  );
  controller.dispose();
  return ok;
}

/// 条目缩略图：图片直接缩放显示，视频用封面帧（ThumbService），
/// 其他类型回退为类型图标
class EntryThumbnail extends StatefulWidget {
  const EntryThumbnail({
    super.key,
    required this.entry,
    this.width,
    this.height,
    this.cover = false,
    this.cornerRadius = kRadiusMedia,
  });

  final FileEntry entry;
  final double? width;
  final double? height;
  final bool cover; // true 时按 cover 填满容器（网格）
  final double cornerRadius;

  @override
  State<EntryThumbnail> createState() => _EntryThumbnailState();
}

class _EntryThumbnailState extends State<EntryThumbnail> {
  Uint8List? _videoBytes;
  bool _videoLoading = false;

  bool get _isImage => FileTypes.isImage(widget.entry.extension);
  bool get _isVideo => FileTypes.isVideo(widget.entry.extension);

  @override
  void initState() {
    super.initState();
    if (_isVideo) _loadVideoThumb();
  }

  @override
  void didUpdateWidget(covariant EntryThumbnail old) {
    super.didUpdateWidget(old);
    if (old.entry.path != widget.entry.path && _isVideo) {
      _loadVideoThumb();
    }
  }

  void _loadVideoThumb() {
    final path = widget.entry.path;
    if (ThumbService.hasCachedVideoThumb(path)) {
      _videoBytes = ThumbService.cachedVideoThumb(path);
      _videoLoading = false;
      return;
    }
    _videoBytes = null;
    _videoLoading = true;
    ThumbService.videoThumb(path).then((bytes) {
      if (!mounted || widget.entry.path != path) return;
      setState(() {
        _videoBytes = bytes;
        _videoLoading = false;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final visual = visualFor(widget.entry);
    if (_isImage) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(widget.cornerRadius),
        child: SizedBox(
          width: widget.width,
          height: widget.height,
          child: FittedBox(
            fit: widget.cover ? BoxFit.cover : BoxFit.contain,
            clipBehavior: Clip.antiAlias,
            child: AppImage(
              path: widget.entry.path,
              ext: widget.entry.extension,
              fit: BoxFit.contain,
              cacheWidth: 256,
              placeholder: _placeholder(visual, loading: true),
              errorBuilder: (_, __, ___) => _placeholder(visual),
            ),
          ),
        ),
      );
    }
    if (_isVideo) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(widget.cornerRadius),
        child: SizedBox(
          width: widget.width,
          height: widget.height,
          child: _videoLoading
              ? _placeholder(visual, loading: true)
              : _videoBytes != null
              ? Stack(
                  fit: StackFit.expand,
                  children: [
                    FittedBox(
                      fit: widget.cover ? BoxFit.cover : BoxFit.contain,
                      clipBehavior: Clip.antiAlias,
                      child: Image.memory(
                        _videoBytes!,
                        gaplessPlayback: true,
                      ),
                    ),
                    const Positioned(
                      right: 4,
                      bottom: 4,
                      child: Icon(
                        Icons.play_circle_fill_outlined,
                        size: 16,
                        color: Colors.white70,
                      ),
                    ),
                  ],
                )
              : _placeholder(visual),
        ),
      );
    }
    return _placeholder(visual);
  }

  Widget _placeholder(FileVisual visual, {bool loading = false}) {
    final accent = NoGlass.tint(context, visual.color);
    return Container(
      width: widget.width,
      height: widget.height,
      color: accent.withValues(alpha: glassIsDark(context) ? .20 : .12),
      child: loading
          ? const Center(
              child: SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 1.6),
              ),
            )
          : Icon(visual.icon, size: 26, color: accent),
    );
  }
}

/// 可手势缩放的媒体查看容器：双指缩放、拖动、双击定点缩放/复位、单击回调
class ZoomableMedia extends StatefulWidget {
  const ZoomableMedia({super.key, required this.child, this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  @override
  State<ZoomableMedia> createState() => _ZoomableMediaState();
}

class _ZoomableMediaState extends State<ZoomableMedia>
    with SingleTickerProviderStateMixin {
  final _transform = TransformationController();
  TapDownDetails? _doubleTapDetails;
  late final AnimationController _anim;

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    )..addListener(() {
        final a = _zoomAnim;
        if (a != null) _transform.value = a.value;
      });
  }

  Animation<Matrix4>? _zoomAnim;

  void _onDoubleTap() {
    final details = _doubleTapDetails;
    final current = _transform.value;
    if (details == null || current.getMaxScaleOnAxis() > 1.01) {
      // 已放大：复位
      _zoomAnim = Matrix4Tween(
        begin: current,
        end: Matrix4.identity(),
      ).animate(CurvedAnimation(parent: _anim, curve: Curves.easeOutCubic));
      _anim.forward(from: 0);
      return;
    }
    const scale = 2.5;
    final position = details.localPosition;
    final zoomed = Matrix4.identity()
      ..translateByDouble(position.dx, position.dy, 0, 1)
      ..scaleByDouble(scale, scale, 1, 1)
      ..translateByDouble(-position.dx, -position.dy, 0, 1);
    _zoomAnim = Matrix4Tween(
      begin: current,
      end: zoomed,
    ).animate(CurvedAnimation(parent: _anim, curve: Curves.easeOutCubic));
    _anim.forward(from: 0);
  }

  @override
  void dispose() {
    _anim.dispose();
    _transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: widget.onTap,
      onDoubleTapDown: (details) => _doubleTapDetails = details,
      onDoubleTap: _onDoubleTap,
      child: InteractiveViewer(
        transformationController: _transform,
        maxScale: 6,
        minScale: 1,
        panEnabled: true,
        constrained: true,
        alignment: Alignment.center,
        child: widget.child,
      ),
    );
  }
}

/// 文本 / 文档 / 十六进制内容的统一外框：四周固定间距、圆角描边内容框，
/// 右侧保留竖直滚动进度条区域
class FramedScrollArea extends StatelessWidget {
  const FramedScrollArea({
    super.key,
    required this.controller,
    required this.child,
  });

  final ScrollController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // 顶部系统安全区已由页面级的 glassTopInset 统一处理，这里只留内框间距
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(4, 4, 4, 4 + bottom),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: Theme.of(context).cardColor,
                borderRadius: BorderRadius.circular(kRadiusCard),
                border: Border.all(color: scheme.outlineVariant),
              ),
              clipBehavior: Clip.antiAlias,
              child: ScrollConfiguration(
                behavior: ScrollConfiguration.of(context)
                    .copyWith(scrollbars: false),
                child: child,
              ),
            ),
          ),
          const SizedBox(width: 8),
          VerticalScrollProgress(controller: controller, width: 10),
        ],
      ),
    );
  }
}

/// 竖直滚动进度条：显示当前滚动位置与视口比例，支持点击 / 拖动跳转
class VerticalScrollProgress extends StatelessWidget {
  const VerticalScrollProgress({
    super.key,
    required this.controller,
    this.width = 10,
  });

  final ScrollController controller;
  final double width;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final trackHeight = constraints.maxHeight;
        bool ready() =>
            controller.hasClients && controller.position.hasContentDimensions;
        double thumbRatio() {
          if (!ready()) return 1.0;
          final pos = controller.position;
          final content = pos.maxScrollExtent + pos.viewportDimension;
          if (content <= 0) return 1.0;
          return (pos.viewportDimension / content).clamp(0.08, 1.0);
        }

        void dragTo(double localY) {
          if (!ready() || trackHeight <= 0) return;
          final pos = controller.position;
          final max = pos.maxScrollExtent;
          if (max <= 0) return;
          final ratio = thumbRatio();
          final thumbHeight = (trackHeight * ratio).clamp(12.0, trackHeight);
          final track = trackHeight - thumbHeight;
          if (track <= 0) return;
          final top = (localY - thumbHeight / 2).clamp(0.0, track);
          controller.jumpTo((top / track).clamp(0.0, 1.0) * max);
        }

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) => dragTo(d.localPosition.dy),
          onVerticalDragUpdate: (d) {
            if (!ready()) return;
            final pos = controller.position;
            final max = pos.maxScrollExtent;
            if (max <= 0) return;
            final ratio = thumbRatio();
            final thumbHeight = (trackHeight * ratio).clamp(12.0, trackHeight);
            final track = trackHeight - thumbHeight;
            if (track <= 0) return;
            final delta = d.delta.dy / track * max;
            controller.jumpTo((pos.pixels + delta).clamp(0.0, max));
          },
          child: Container(
            width: width,
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest.withValues(alpha: .7),
              borderRadius: BorderRadius.circular(width / 2),
            ),
            clipBehavior: Clip.antiAlias,
            child: AnimatedBuilder(
              animation: controller,
              builder: (context, _) {
                if (!ready()) return const SizedBox.shrink();
                final pos = controller.position;
                final ratio = thumbRatio();
                final thumbHeight = (trackHeight * ratio).clamp(
                  12.0,
                  trackHeight,
                );
                final track = trackHeight - thumbHeight;
                final offset = pos.maxScrollExtent <= 0 || track <= 0
                    ? 0.0
                    : (pos.pixels / pos.maxScrollExtent)
                              .clamp(0.0, 1.0)
                              .toDouble() *
                          track;
                return Stack(
                  children: [
                    Positioned(
                      top: offset,
                      left: 0,
                      right: 0,
                      height: thumbHeight,
                      child: Container(
                        decoration: BoxDecoration(
                          color: scheme.primary.withValues(alpha: .78),
                          borderRadius: BorderRadius.circular(width / 2),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
  }
}
