import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../state/app_state.dart';
import '../backdrop.dart';
import '../page_nav.dart';
import '../popups/anchored_popup.dart';
import '../widgets.dart';
import 'browse_page.dart';
import 'favorites_page.dart';
import 'recycle_page.dart';
import 'home_page.dart';

class MainPage extends StatefulWidget {
  const MainPage({super.key});

  @override
  State<MainPage> createState() => _MainPageState();
}

class _MainPageState extends State<MainPage> {
  Dest _dest = Dest.home;

  /// 页面实例常驻（IndexedStack 保活），避免每次 setState 重建整棵页面树
  late final List<Widget> _pages = [
    HomePage(onOpenBrowse: _openBrowse),
    const BrowsePage(),
    FavoritesPage(onOpenBrowse: _openBrowse),
    const RecyclePage(),
  ];

  static const _dockHeight = kGlassDockHeight;
  static const _dockBottom = 12.0;

  double _dockBottomInset(BuildContext context) {
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    return safeBottom > 0 ? safeBottom : _dockBottom;
  }

  double get _dockSpace => _dockHeight + _dockBottomInset(context) + 4;

  @override
  void initState() {
    super.initState();
    AppState.instance.addListener(_onStateChanged);
  }

  @override
  void dispose() {
    AppState.instance.removeListener(_onStateChanged);
    super.dispose();
  }

  void _onStateChanged() {
    if (mounted) setState(() {});
  }

  void _go(Dest dest) => setState(() => _dest = dest);

  void _openBrowse(String path) {
    browseOpenLocationRequest.value = path;
    _go(Dest.browse);
  }

  void _selectDockTab(int index) {
    if (_dest.index == index) {
      pageTopNotifier.request(Dest.values[index]);
      return;
    }
    setState(() => _dest = Dest.values[index]);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (AnchoredPopup.closeAnyOpen()) return;
        if (_dest == Dest.browse && browseCanGoBack.value) {
          browseBackRequest.value++;
          return;
        }
        if (_dest != Dest.home) {
          _go(Dest.home);
          return;
        }
        SystemNavigator.pop();
      },
      child: AppBackground(
        child: SafeArea(
          top: false,
          bottom: false,
          child: Stack(
            children: [
              Column(
                children: [
                  Expanded(
                    child: DockSpace(
                      bottom: _dockSpace,
                      child: _contentStack(),
                    ),
                  ),
                ],
              ),
              _floatingDock(context),
            ],
          ),
        ),
      ),
    );
  }

  Widget _contentStack() {
    return IndexedStack(
      index: _dest.index,
      children: [
        for (var i = 0; i < _pages.length; i++)
          _AnimatedPage(active: _dest.index == i, child: _pages[i]),
      ],
    );
  }

  Widget _floatingDock(BuildContext context) {
    final darkBg = MediaBackdrop.bgColor.computeLuminance() < 0.45;
    return Positioned(
      left: 18,
      right: 18,
      bottom: _dockBottomInset(context),
      child: _LiquidDock(
        selectedIndex: _dest.index,
        darkBg: darkBg,
        onTap: _selectDockTab,
      ),
    );
  }
}

class _LiquidDock extends StatefulWidget {
  const _LiquidDock({
    required this.selectedIndex,
    required this.darkBg,
    required this.onTap,
  });

  final int selectedIndex;
  final bool darkBg;
  final void Function(int index) onTap;

  @override
  State<_LiquidDock> createState() => _LiquidDockState();
}

class _LiquidDockState extends State<_LiquidDock> {
  static const _dockHeight = kGlassDockHeight;
  static const _itemCount = 4;
  static const _items = <({IconData icon, IconData? activeIcon, String label})>[
    (icon: Icons.home_outlined, activeIcon: Icons.home, label: '首页'),
    (icon: Icons.folder_outlined, activeIcon: Icons.folder, label: '浏览'),
    (icon: Icons.star_border_outlined, activeIcon: Icons.star, label: '收藏'),
    (icon: Icons.delete_outline, activeIcon: Icons.delete, label: '回收站'),
  ];

  bool _pressing = false;
  int? _pointer;
  double _pressX = 0;
  double _lastItemWidth = 1;

  void _onPointerDown(PointerDownEvent e) {
    if (_pressing) return;
    setState(() {
      _pointer = e.pointer;
      _pressX = e.localPosition.dx.clamp(0.0, double.infinity);
      _pressing = true;
    });
  }

  void _onPointerMove(PointerMoveEvent e) {
    if (_pointer != e.pointer) return;
    setState(() => _pressX = e.localPosition.dx.clamp(0.0, double.infinity));
  }

  void _onPointerEnd(PointerEvent e, {required bool commit}) {
    if (_pointer != e.pointer) return;
    final itemW = _lastItemWidth;
    final idx = (_pressX / itemW).floor().clamp(0, _itemCount - 1);
    setState(() {
      _pointer = null;
      _pressing = false;
    });
    if (commit) widget.onTap(idx);
  }

  @override
  Widget build(BuildContext context) {
    final darkBg = widget.darkBg;
    final glassTint = darkBg ? Colors.black : Colors.white;
    final opacity = GlassSpec.op;
    return GlassSurface(
      shape: GlassShape.pill,
      tintColor: glassTint,
      height: _dockHeight,
      padding: const EdgeInsets.all(5),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final innerH = constraints.maxHeight;
          final itemW = width / _itemCount;
          _lastItemWidth = itemW;
          final pressed = _pressing;
          final pressX = _pressX.clamp(0.0, width);
          final hovered = pressed
              ? (pressX / itemW).floor().clamp(0, _itemCount - 1)
              : -1;
          final selIdx = widget.selectedIndex;
          final normalW = itemW;
          final bigW = normalW * 1.12;
          final bigH = innerH * 1.12;
          final overflow = (bigH - innerH) / 2;
          double indLeft;
          double indTop;
          double indW;
          double indH;
          if (pressed) {
            final centerX = pressX.clamp(
              bigW / 2 - overflow,
              width - bigW / 2 + overflow,
            );
            indW = bigW;
            indH = bigH;
            indTop = -overflow;
            indLeft = centerX - bigW / 2;
          } else {
            final idx = selIdx >= 0 ? selIdx : 0;
            indW = normalW;
            indH = innerH;
            indTop = 0;
            indLeft = idx * itemW;
          }
          final fillColor = Colors.white.withValues(
            alpha: darkBg ? 0.10 + opacity * 0.16 : 0.16 + opacity * 0.30,
          );
          final borderColor = Colors.white.withValues(
            alpha: darkBg ? 0.28 : 0.72,
          );
          return Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: _onPointerDown,
            onPointerMove: _onPointerMove,
            onPointerUp: (e) => _onPointerEnd(e, commit: true),
            onPointerCancel: (e) => _onPointerEnd(e, commit: false),
            child: Stack(
              fit: StackFit.expand,
              clipBehavior: Clip.none,
              children: [
                AnimatedPositioned(
                  duration: pressed
                      ? const Duration(milliseconds: 90)
                      : const Duration(milliseconds: 320),
                  curve: pressed ? Curves.easeOutCubic : Curves.easeOutBack,
                  left: indLeft,
                  top: indTop,
                  width: indW,
                  height: indH,
                  child: IgnorePointer(
                    child: AnimatedOpacity(
                      duration: const Duration(milliseconds: 120),
                      opacity: (pressed || selIdx >= 0) ? 1 : 0,
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(
                            pressed ? bigH / 2 : innerH / 2,
                          ),
                          color: fillColor,
                          border: Border.all(color: borderColor, width: 1),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(
                                alpha: darkBg ? .26 : (pressed ? .16 : .10),
                              ),
                              blurRadius: pressed ? 16 : 10,
                              offset: const Offset(0, 3),
                              spreadRadius: -2,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < _items.length; i++)
                      _dockItem(
                        context,
                        icon: _items[i].icon,
                        activeIcon: _items[i].activeIcon,
                        label: _items[i].label,
                        index: i,
                        pressed: pressed,
                        hovered: hovered == i,
                      ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _dockItem(
    BuildContext context, {
    required IconData icon,
    IconData? activeIcon,
    required String label,
    required int index,
    required bool pressed,
    required bool hovered,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final darkBg = widget.darkBg;
    final sel = widget.selectedIndex == index;
    final active = hovered || (!pressed && sel);
    final itemColor = active
        ? scheme.primary
        : (darkBg
              ? Colors.white.withValues(alpha: .78)
              : scheme.onSurfaceVariant);
    return Expanded(
      child: AnimatedScale(
        scale: hovered ? kGlassPressScale : 1.0,
        duration: hovered ? kGlassPressInDuration : kGlassPressOutDuration,
        curve: hovered ? kGlassPressInCurve : kGlassPressOutCurve,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                active ? (activeIcon ?? icon) : icon,
                size: 20,
                color: itemColor,
              ),
              const SizedBox(height: 1),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  height: 1.2,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                  color: itemColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AnimatedPage extends StatelessWidget {
  const _AnimatedPage({required this.active, required this.child});

  final bool active;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      opacity: active ? 1 : 0,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      child: AnimatedSlide(
        offset: active ? Offset.zero : const Offset(0, 0.02),
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        child: child,
      ),
    );
  }
}
