import 'package:flutter/material.dart';

/// 计算锚定面板的屏幕位置：优先放在触发控件右侧 / 下方，空间不足时翻到左侧 / 上方，
/// 最后夹紧到屏幕四边 8px 安全边距内。
({double dx, double dy}) clampPanelPosition({
  required Rect anchorRect,
  required Size panelSize,
  required Size screenSize,
}) {
  const margin = 8.0;
  final origin = anchorRect.topLeft;
  final tw = anchorRect.width;
  final th = anchorRect.height;
  var dx = origin.dx + tw + margin;
  if (origin.dx + tw / 2 > screenSize.width / 2) {
    dx = origin.dx - margin - panelSize.width;
  }
  if (dx + panelSize.width > screenSize.width - margin) {
    dx = screenSize.width - margin - panelSize.width;
  }
  if (dx < margin) dx = margin;
  var dy = origin.dy + th + margin;
  if (origin.dy + th / 2 > screenSize.height / 2) {
    dy = origin.dy - margin - panelSize.height;
  }
  if (dy + panelSize.height > screenSize.height - margin) {
    dy = screenSize.height - margin - panelSize.height;
  }
  if (dy < margin) dy = margin;
  return (dx: dx, dy: dy);
}

class AnchoredPopup {
  AnchoredPopup({this.onDismiss});

  final VoidCallback? onDismiss;
  OverlayEntry? _entry;

  static final List<AnchoredPopup> _openStack = [];

  static bool closeAnyOpen() {
    if (_openStack.isEmpty) return false;
    _openStack.last.close();
    return true;
  }

  bool get isOpen => _entry != null;

  /// [anchorContext] 为触发控件（按钮）的 BuildContext，按其实测屏幕矩形定位；
  /// [position] 按指针坐标定位；[centered] 屏幕居中。
  void toggle(
    BuildContext context, {
    BuildContext? anchorContext,
    bool centered = false,
    Offset? position,
    required Widget Function(BuildContext context) panelBuilder,
  }) {
    if (_entry != null) {
      close();
      return;
    }
    final box = anchorContext?.findRenderObject() as RenderBox?;
    // 在 layout 之外先缓存触发控件的屏幕矩形；
    // 面板定位发生在 overlay 布局期间，此时读 RenderBox 会触发 size 访问断言
    Rect? anchorRect;
    if (box != null && box.attached) {
      try {
        anchorRect = box.localToGlobal(Offset.zero) & box.size;
      } catch (_) {
        anchorRect = null;
      }
    }
    _entry = OverlayEntry(
      builder: (context) => Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              onTap: close,
              behavior: HitTestBehavior.opaque,
              child: const SizedBox(),
            ),
          ),
          if (position != null)
            Positioned.fill(
              child: CustomSingleChildLayout(
                delegate: _PointAnchorLayout(position),
                child: Builder(builder: panelBuilder),
              ),
            )
          else if (centered)
            Positioned.fill(
              child: Center(child: Builder(builder: panelBuilder)),
            )
          else
            Positioned.fill(
              child: CustomSingleChildLayout(
                delegate: _TriggerAnchorLayout(anchorRect),
                child: Builder(builder: panelBuilder),
              ),
            ),
        ],
      ),
    );
    Overlay.of(context, rootOverlay: true).insert(_entry!);
    _openStack.add(this);
  }

  void close() {
    if (_entry == null) return;
    _entry?.remove();
    _entry = null;
    _openStack.remove(this);
    onDismiss?.call();
  }

  void dispose() {
    _entry?.remove();
    _entry = null;
    _openStack.remove(this);
  }
}

/// 以触发控件的屏幕矩形（已缓存）为锚点，面板实际尺寸测量后自动定位并夹紧屏幕
class _TriggerAnchorLayout extends SingleChildLayoutDelegate {
  const _TriggerAnchorLayout(this.anchorRect);

  final Rect? anchorRect;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final rect = anchorRect;
    if (rect == null) {
      return Offset(
        ((size.width - childSize.width) / 2).clamp(8.0, double.infinity),
        ((size.height - childSize.height) / 2).clamp(8.0, double.infinity),
      );
    }
    final pos = clampPanelPosition(
      anchorRect: rect,
      panelSize: childSize,
      screenSize: size,
    );
    return Offset(pos.dx, pos.dy);
  }

  @override
  bool shouldRelayout(covariant _TriggerAnchorLayout oldDelegate) =>
      oldDelegate.anchorRect != anchorRect;
}

/// 将面板放在鼠标 / 触摸点附近，并自动夹紧屏幕边界
class _PointAnchorLayout extends SingleChildLayoutDelegate {
  const _PointAnchorLayout(this.point);

  final Offset point;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      constraints.loosen();

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    const margin = 8.0;
    final maxX = (size.width - childSize.width - margin).clamp(
      margin,
      double.infinity,
    );
    final maxY = (size.height - childSize.height - margin).clamp(
      margin,
      double.infinity,
    );
    var dx = point.dx;
    var dy = point.dy;
    if (dx + childSize.width > size.width - margin) {
      dx = point.dx - childSize.width;
    }
    if (dy + childSize.height > size.height - margin) {
      dy = point.dy - childSize.height;
    }
    dx = dx.clamp(margin, maxX).toDouble();
    dy = dy.clamp(margin, maxY).toDouble();
    return Offset(dx, dy);
  }

  @override
  bool shouldRelayout(covariant _PointAnchorLayout oldDelegate) =>
      oldDelegate.point != point;
}
