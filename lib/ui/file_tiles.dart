import 'package:flutter/material.dart';

import '../core/file_service.dart';
import '../core/models.dart';
import 'file_visual.dart';
import 'viewers/file_open.dart';
import 'widgets.dart';

/// 图片 / 视频等可由媒体浏览展示的条目
bool isMediaEntry(FileEntry e) =>
    !e.isDirectory &&
    const ['image', 'video'].contains(FileOpenService.kindOf(e.extension));

/// 浏览页标准副标题：文件夹 / 大小 + 修改时间
String defaultEntryMeta(FileEntry e) => e.isDirectory
    ? '文件夹 · ${FileService.formatDate(e.modified)}'
    : '${FileService.formatSize(e.size)} · ${FileService.formatDate(e.modified)}';

/// 文件条目列表 / 多列网格视图：卡片、多列封面、缩略图统一渲染，
/// 各页面通过回调注入点击、多选与右侧拓展功能按钮
class FileEntriesView extends StatelessWidget {
  const FileEntriesView({
    super.key,
    required this.entries,
    this.controller,
    required this.viewMode,
    required this.onTap,
    this.gridColumns = 3,
    this.onLongPress,
    this.onMore,
    this.onRefresh,
    this.topPadding = 0,
    this.selecting = false,
    this.selected = const {},
    this.borderless = false,
    this.subtitleOf,
    this.isDimmedOf,
    this.shrinkWrap = false,
    this.sliver = false,
  });

  final List<FileEntry> entries;
  final ScrollController? controller;
  final String viewMode; // list / grid
  final int gridColumns;
  final ValueChanged<FileEntry> onTap;
  final ValueChanged<FileEntry>? onLongPress;

  /// 点击条目右侧拓展功能按钮时回调，[anchorContext] 为按钮位置用于锚定弹窗
  final void Function(FileEntry entry, BuildContext anchorContext)? onMore;
  final Future<void> Function()? onRefresh;
  final double topPadding;
  final bool selecting;
  final Set<String> selected;
  final bool borderless; // 去掉圆角卡片边框：多列矩形紧排，单行用分隔线
  final bool shrinkWrap; // 嵌入外层滚动视图时使用：自身不滚动
  final bool sliver; // 作为 sliver 嵌入 CustomScrollView：条目懒构建

  final String? Function(FileEntry)? subtitleOf;
  final bool Function(FileEntry)? isDimmedOf;

  bool _selected(FileEntry e) => selected.contains(e.path);
  bool _dimmed(FileEntry e) => isDimmedOf?.call(e) ?? false;
  String _subtitle(FileEntry e) => subtitleOf?.call(e) ?? defaultEntryMeta(e);

  Widget _buildListTile(BuildContext context, FileEntry e) {
    final scheme = Theme.of(context).colorScheme;
    final selected = _selected(e);
    final dimmed = _dimmed(e);
    final dark = glassIsDark(context);
    final showThumb = isMediaEntry(e) && !dimmed;
    final radius = borderless ? 0.0 : kRadiusCard;
    final fg = dimmed
        ? (dark ? Colors.white.withValues(alpha: .55) : scheme.onSurfaceVariant)
        : (dark ? Colors.white : scheme.onSurface);
    final subFg = dark
        ? Colors.white.withValues(alpha: .62)
        : scheme.onSurfaceVariant;
    final tile = _FileTile(
      selected: selected,
      onTap: () => onTap(e),
      onLongPress: onLongPress == null ? null : () => onLongPress!(e),
      builder: (context, selected, pressed) {
        final tileTint = selected
            ? scheme.primary
            : (pressed ? scheme.primary.withValues(alpha: .55) : null);
        return GlassSurface(
          shape: GlassShape.panel,
          borderRadiusOverride: borderless
              ? BorderRadius.zero
              : BorderRadius.circular(radius),
          blur: false,
          border: !borderless,
          tintColor: tileTint,
          padding: EdgeInsets.symmetric(
            horizontal: borderless ? 4 : 10,
            vertical: borderless ? 10 : 8,
          ),
          child: Row(
            children: [
              if (showThumb)
                _EntryThumb(entry: e, size: 44)
              else
                FileTypeBadge(entry: e, size: 44, iconSize: 22, dimmed: dimmed),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      e.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        height: 1.15,
                        color: fg,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      _subtitle(e),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: subFg),
                    ),
                  ],
                ),
              ),
              if (selecting)
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Icon(
                    selected
                        ? Icons.check_circle
                        : Icons.radio_button_unchecked,
                    size: 22,
                    color: selected
                        ? scheme.primary
                        : (dark ? Colors.white54 : scheme.outline),
                  ),
                )
              else if (onMore != null)
                Padding(
                  padding: const EdgeInsets.only(left: 2),
                  child: _MoreButton(entry: e, onMore: onMore!),
                ),
            ],
          ),
        );
      },
    );
    return KeyedSubtree(key: ValueKey('file-${e.path}'), child: tile);
  }

  Widget _buildGridTile(BuildContext context, FileEntry e) {
    final scheme = Theme.of(context).colorScheme;
    final selected = _selected(e);
    final dimmed = _dimmed(e);
    final dark = glassIsDark(context);
    final isMedia = isMediaEntry(e) && !dimmed;
    final radius = borderless ? 0.0 : kRadiusCard;
    final fg = dimmed
        ? (dark ? Colors.white.withValues(alpha: .55) : scheme.onSurfaceVariant)
        : (dark ? Colors.white : scheme.onSurface);
    final tile = _FileTile(
      selected: selected,
      onTap: () => onTap(e),
      onLongPress: onLongPress == null ? null : () => onLongPress!(e),
      builder: (context, selected, pressed) {
        final decoration = borderless
            ? (selected
                  ? NoGlass.decoration(
                      color: scheme.primary.withValues(alpha: kTapAlpha),
                      borderRadius: BorderRadius.zero,
                    )
                  : null)
            : NoGlass.surface(
                context,
                radius: radius,
                selected: selected,
                pressed: pressed,
              );
        return AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOut,
          decoration: decoration,
          foregroundDecoration: selected && !borderless
              ? BoxDecoration(
                  borderRadius: BorderRadius.circular(radius),
                  border: Border.all(color: scheme.primary, width: 1.4),
                )
              : null,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(radius),
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (isMedia)
                  EntryThumbnail(entry: e, cover: true, cornerRadius: 0)
                else
                  Container(
                    color: decoration == null
                        ? (dark
                              ? Colors.black.withValues(alpha: .28)
                              : scheme.surfaceContainerHighest.withValues(
                                  alpha: .45,
                                ))
                        : Colors.transparent,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        FileTypeBadge(
                          entry: e,
                          size: borderless ? 40 : 46,
                          iconSize: 24,
                          dimmed: dimmed,
                        ),
                        const SizedBox(height: 8),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: Text(
                            e.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 11,
                              height: 1.2,
                              color: fg,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                if (selecting)
                  Positioned(
                    right: 6,
                    top: 6,
                    child: selected
                        ? Icon(
                            Icons.check_circle,
                            size: 20,
                            color: scheme.primary,
                          )
                        : NoGlass.circle(
                            size: 20,
                            color: Colors.black.withValues(alpha: .28),
                            child: const Icon(
                              Icons.radio_button_unchecked,
                              size: 15,
                              color: Colors.white70,
                            ),
                          ),
                  ),
              ],
            ),
          ),
        );
      },
    );
    return KeyedSubtree(key: ValueKey('file-${e.path}'), child: tile);
  }

  Widget _scrollBody(BuildContext context) {
    final bottom = shrinkWrap ? 0.0 : 12 + DockSpace.of(context);
    final scheme = Theme.of(context).colorScheme;
    final scrollController = controller;
    if (shrinkWrap || scrollController == null) {
      // 嵌入外层滚动视图时不创建滚动条。
    }
    if (viewMode == 'grid') {
      final columns = gridColumns.clamp(2, 5);
      final outer = borderless ? 1.0 : 6.0;
      final gap = borderless ? 1.0 : 4.0;
      final grid = GridView.builder(
        controller: controller,
        shrinkWrap: shrinkWrap,
        physics: shrinkWrap
            ? const NeverScrollableScrollPhysics()
            : const AlwaysScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(outer, topPadding, outer, bottom),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          mainAxisSpacing: gap,
          crossAxisSpacing: gap,
          childAspectRatio: 1,
        ),
        itemCount: entries.length,
        itemBuilder: (context, i) => _buildGridTile(context, entries[i]),
      );
      if (shrinkWrap || scrollController == null) return grid;
      return AppScrollbar(controller: scrollController, child: grid);
    }
    final list = ListView.separated(
      controller: controller,
      shrinkWrap: shrinkWrap,
      physics: shrinkWrap
          ? const NeverScrollableScrollPhysics()
          : const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        borderless ? 12 : 16,
        topPadding,
        borderless ? 12 : 16,
        bottom,
      ),
      itemCount: entries.length,
      separatorBuilder: (context, _) => borderless
          ? Divider(
              height: 1,
              thickness: 1,
              color: glassIsDark(context)
                  ? Colors.white.withValues(alpha: .12)
                  : scheme.outlineVariant.withValues(alpha: .7),
            )
          : const SizedBox(height: 8),
      itemBuilder: (context, i) => _buildListTile(context, entries[i]),
    );
    if (shrinkWrap || scrollController == null) return list;
    return AppScrollbar(controller: scrollController, child: list);
  }

  @override
  Widget build(BuildContext context) {
    if (sliver) return _sliverBody(context);
    final body = _scrollBody(context);
    if (onRefresh == null) return body;
    return RefreshIndicator(onRefresh: onRefresh!, child: body);
  }

  /// sliver 模式：SliverGrid / SliverList，条目随滚动懒构建
  Widget _sliverBody(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bottom = 12 + DockSpace.of(context);
    if (viewMode == 'grid') {
      final columns = gridColumns.clamp(2, 5);
      final outer = borderless ? 1.0 : 6.0;
      final gap = borderless ? 1.0 : 4.0;
      return SliverPadding(
        padding: EdgeInsets.fromLTRB(outer, topPadding, outer, bottom),
        sliver: SliverGrid(
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: gap,
            crossAxisSpacing: gap,
            childAspectRatio: 1,
          ),
          delegate: SliverChildBuilderDelegate(
            (context, i) => _buildGridTile(context, entries[i]),
            childCount: entries.length,
          ),
        ),
      );
    }
    return SliverPadding(
      padding: EdgeInsets.fromLTRB(
        borderless ? 12 : 16,
        topPadding,
        borderless ? 12 : 16,
        bottom,
      ),
      sliver: SliverList(
        delegate: SliverChildBuilderDelegate(
          (context, i) {
            final tile = _buildListTile(context, entries[i]);
            if (!borderless || i == entries.length - 1) return tile;
            return Column(
              children: [
                tile,
                Divider(
                  height: 1,
                  thickness: 1,
                  color: glassIsDark(context)
                      ? Colors.white.withValues(alpha: .12)
                      : scheme.outlineVariant.withValues(alpha: .7),
                ),
              ],
            );
          },
          childCount: entries.length,
        ),
      ),
    );
  }
}

typedef _FileTileBuilder = Widget Function(
  BuildContext context,
  bool selected,
  bool pressed,
);

/// 文件条目交互壳：无 Material 水波纹，按压时叠加主色浅底
class _FileTile extends StatefulWidget {
  const _FileTile({
    required this.selected,
    required this.builder,
    required this.onTap,
    this.onLongPress,
  });

  final bool selected;
  final _FileTileBuilder builder;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  State<_FileTile> createState() => _FileTileState();
}

class _FileTileState extends State<_FileTile> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => _setPressed(true),
      onTapUp: (_) => _setPressed(false),
      onTapCancel: () => _setPressed(false),
      onTap: widget.onTap,
      onLongPress: widget.onLongPress == null
          ? null
          : () {
              _setPressed(false);
              widget.onLongPress!();
            },
      child: widget.builder(context, widget.selected, _pressed),
    );
  }
}

class _EntryThumb extends StatelessWidget {
  const _EntryThumb({required this.entry, required this.size});

  final FileEntry entry;
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = glassIsDark(context);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: dark
            ? Colors.black.withValues(alpha: .25)
            : scheme.surfaceContainerHighest.withValues(alpha: .5),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: dark
              ? Colors.white.withValues(alpha: .12)
              : scheme.outlineVariant.withValues(alpha: .85),
          width: .8,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: EntryThumbnail(
        entry: entry,
        width: size,
        height: size,
        cover: true,
        cornerRadius: 0,
      ),
    );
  }
}

/// 条目右侧拓展功能按钮：列表内为普通图标点击区
class _MoreButton extends StatelessWidget {
  const _MoreButton({
    required this.entry,
    required this.onMore,
  });

  final FileEntry entry;
  final void Function(FileEntry entry, BuildContext anchorContext) onMore;

  @override
  Widget build(BuildContext context) {
    return Builder(
      builder: (anchorContext) {
        return CompactIconButton(
          icon: Icons.more_horiz,
          tooltip: '更多功能',
          overlay: false,
          onPressed: () => onMore(entry, anchorContext),
        );
      },
    );
  }
}
