import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../state/app_state.dart';
import 'backdrop.dart';

const int kGlassTransparency = 72;
const double kGlassRadius = 20;
const double kGlassInnerRadius = 14;
const double kGlassPillRadius = 999;
const double kGlassThumbRadius = 10;
const double kGlassIconButtonSize = 36;
const double kGlassIconButtonIconSize = 20;
const double kGlassIconButtonInsetRatio = 0.11;
const double kGlassToolbarPadding = 3;
const double kGlassPageBarInset = 8;
const double kGlassButtonHeight = 40;
const double kGlassButtonCompactHeight = 34;
const double kGlassButtonPadding = 16;
const double kGlassButtonCompactPadding = 10;
const double kGlassChipHeight = 32;
const double kGlassChipPadding = 12;
const double kGlassMediaControlSize = 44;
const double kGlassMediaPrimarySize = 52;
const double kGlassSwitchWidth = 46;
const double kGlassSwitchHeight = 26;
const double kGlassPreviewThumbSize = 46;
const double kGlassDockHeight = 58;
const double kGlassDisabledStrength = 0.45;
const double kGlassPressScale = 1.10;
const Duration kGlassPressInDuration = Duration(milliseconds: 110);
const Duration kGlassPressOutDuration = Duration(milliseconds: 230);
const Curve kGlassPressInCurve = Curves.easeOutCubic;
const Curve kGlassPressOutCurve = Curves.easeOutBack;

const double kRadiusButton = 12;
const double kRadiusCard = 14;
const double kRadiusMedia = 8;
const double kRadiusBadge = 6;
const double kTapAlpha = 0.15;

// ===== 统一行样式（存储概览 / 文件列表 / 快捷卡片共用，避免各页面设计漂移）=====
/// 行圆角
const double kRowRadius = kGlassInnerRadius;
/// 行内边距
const EdgeInsets kRowPadding = EdgeInsets.symmetric(horizontal: 8, vertical: 9);
/// 行之间的间距（列表分隔）
const double kRowGap = 6;
/// 标准行控件：轻玻璃圆角行，可选描边与着色
class GlassRow extends StatelessWidget {
  const GlassRow({
    super.key,
    required this.child,
    this.tintColor,
    this.border = true,
    this.padding = kRowPadding,
    this.radiusOverride,
  });

  final Widget child;
  final Color? tintColor;
  final bool border;
  final EdgeInsetsGeometry padding;
  final BorderRadiusGeometry? radiusOverride;

  @override
  Widget build(BuildContext context) {
    return GlassSurface(
      shape: GlassShape.panel,
      borderRadiusOverride:
          radiusOverride ?? BorderRadius.circular(kRowRadius),
      blur: false,
      border: border,
      tintColor: tintColor,
      padding: padding,
      child: child,
    );
  }
}

/// 液态玻璃形态：面板 / 面板内选中项 / 预览缩略图 / 全胶囊
enum GlassShape {
  panel(kGlassRadius),
  inner(kGlassInnerRadius),
  thumb(kGlassThumbRadius),
  pill(kGlassPillRadius);

  const GlassShape(this.radius);

  final double radius;

  BorderRadius get borderRadius => BorderRadius.circular(radius);
}

bool glassDarkBackground() {
  try {
    return AppState.instance.settings.background == 8;
  } catch (_) {
    return false;
  }
}

/// 局部强制深色玻璃（例如覆盖在深色媒体画面上的控件）
class GlassDarkScope extends InheritedWidget {
  const GlassDarkScope({super.key, required this.dark, required super.child});

  final bool dark;

  static bool? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GlassDarkScope>()?.dark;

  @override
  bool updateShouldNotify(GlassDarkScope oldWidget) => oldWidget.dark != dark;
}

bool glassIsDark(BuildContext context) =>
    GlassDarkScope.maybeOf(context) ?? glassDarkBackground();

class GlassSpec {
  const GlassSpec({
    required this.opacity,
    required this.blurSigma,
    required this.fillAlpha,
    required this.borderAlpha,
    required this.borderColor,
  });

  final double opacity;
  final double blurSigma;
  final double fillAlpha;
  final double borderAlpha;
  final Color borderColor;

  static const double op = 1 - kGlassTransparency / 100;

  factory GlassSpec.of(BuildContext context, {bool enabled = true}) {
    final scheme = Theme.of(context).colorScheme;
    final borderBase =
        Color.lerp(Colors.white, scheme.outlineVariant, 0.55) ??
        scheme.outlineVariant;
    final k = enabled ? 1.0 : kGlassDisabledStrength;
    final borderAlpha = (op * 0.65 * k).clamp(0.0, 1.0).toDouble();
    // 液态程度：用户可配置的模糊强度百分比，默认 100%
    var level = 1.0;
    try {
      level = AppState.instance.settings.glassLevel / 100;
    } catch (_) {}
    return GlassSpec(
      opacity: op,
      blurSigma: (op * 12 * k * level).toDouble(),
      fillAlpha: (op * 0.80 * k).clamp(0.0, 1.0).toDouble(),
      borderAlpha: borderAlpha,
      borderColor: borderBase.withValues(alpha: borderAlpha),
    );
  }
}

class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.shape = GlassShape.panel,
    this.borderRadiusOverride,
    this.tintColor,
    this.enabled = true,
    this.padding,
    this.border = true,
    this.blur = true,
    this.width,
    this.height,
  });

  final Widget child;
  final GlassShape shape;
  final BorderRadiusGeometry? borderRadiusOverride;
  final Color? tintColor;
  final bool enabled;
  final EdgeInsetsGeometry? padding;
  final bool border;
  final bool blur;
  final double? width;
  final double? height;

  @override
  Widget build(BuildContext context) {
    final dark = glassIsDark(context);
    var tint = tintColor ?? (dark ? Colors.black : Colors.white);
    // 动态取色：从玻璃覆盖的内容（应用背景）中提取实际颜色渲染玻璃
    if (tintColor == null && AppState.instance.settings.glassAdaptiveColor) {
      tint = AdaptiveGlassTint.color ?? tint;
    }
    final spec = GlassSpec.of(context, enabled: enabled);
    final radius = borderRadiusOverride ?? shape.borderRadius;
    final content = Container(
      width: width,
      height: height,
      padding: padding,
      decoration: BoxDecoration(
        borderRadius: radius,
        color: tint.withValues(alpha: spec.fillAlpha),
      ),
      foregroundDecoration: border
          ? BoxDecoration(
              borderRadius: radius,
              border: Border.all(color: spec.borderColor),
            )
          : null,
      child: child,
    );
    Widget surface = content;
    if (blur && spec.blurSigma > 0.01) {
      final blur = ImageFilter.blur(
        sigmaX: spec.blurSigma,
        sigmaY: spec.blurSigma,
      );
      surface = BackdropFilter(filter: blur, child: surface);
    }
    return Material(
      type: MaterialType.transparency,
      child: ClipRRect(borderRadius: radius, child: surface),
    );
  }
}

/// 无 Material 水波纹的玻璃交互：按下放大 1.10，松手回弹
class GlassTap extends StatefulWidget {
  const GlassTap({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.scale = true,
    this.behavior = HitTestBehavior.translucent,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool scale;
  final HitTestBehavior behavior;

  @override
  State<GlassTap> createState() => _GlassTapState();
}

class _GlassTapState extends State<GlassTap> {
  bool _pressed = false;

  bool get _enabled => widget.onTap != null || widget.onLongPress != null;

  void _setPressed(bool value) {
    if (!widget.scale || _pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: _enabled ? SystemMouseCursors.click : MouseCursor.defer,
      child: GestureDetector(
        behavior: widget.behavior,
        onTapDown: _enabled ? (_) => _setPressed(true) : null,
        onTapUp: _enabled ? (_) => _setPressed(false) : null,
        onTapCancel: _enabled ? () => _setPressed(false) : null,
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: AnimatedScale(
          scale: _pressed ? kGlassPressScale : 1.0,
          duration: _pressed ? kGlassPressInDuration : kGlassPressOutDuration,
          curve: _pressed ? kGlassPressInCurve : kGlassPressOutCurve,
          child: widget.child,
        ),
      ),
    );
  }
}

class CompactIconButton extends StatelessWidget {
  const CompactIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.color,
    this.child,
    this.overlay = true,
    this.glass,
  });

  final IconData icon;
  final Widget? child;
  final String tooltip;
  final VoidCallback? onPressed;
  final Color? color;
  final bool overlay;
  final bool? glass;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final scheme = Theme.of(context).colorScheme;
    final inToolbar = GlassToolbarScope.of(context);
    final useGlass = (glass ?? overlay) && !inToolbar;
    final dark = glassIsDark(context);
    final fg = !enabled
        ? scheme.onSurface.withValues(alpha: .38)
        : (color ?? (dark ? Colors.white : scheme.onSurfaceVariant));
    Widget iconWidget =
        child ?? Icon(icon, size: kGlassIconButtonIconSize, color: fg);
    Widget button = Align(
      widthFactor: 1,
      heightFactor: 1,
      child: SizedBox(
        width: kGlassIconButtonSize,
        height: kGlassIconButtonSize,
        child: useGlass
            ? Center(
                child: GlassSurface(
                  width:
                      kGlassIconButtonSize *
                      (1 - 2 * kGlassIconButtonInsetRatio),
                  height:
                      kGlassIconButtonSize *
                      (1 - 2 * kGlassIconButtonInsetRatio),
                  shape: GlassShape.pill,
                  enabled: enabled,
                  tintColor: dark ? Colors.black : null,
                  padding: EdgeInsets.zero,
                  child: Center(child: iconWidget),
                ),
              )
            : Center(child: iconWidget),
      ),
    );
    button = GlassTap(onTap: onPressed, scale: enabled, child: button);
    return Tooltip(message: tooltip, child: button);
  }
}

class GlassToolbarScope extends InheritedWidget {
  const GlassToolbarScope({
    super.key,
    required this.inToolbar,
    required super.child,
  });

  final bool inToolbar;

  static bool of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<GlassToolbarScope>()
          ?.inToolbar ??
      false;

  @override
  bool updateShouldNotify(GlassToolbarScope oldWidget) =>
      oldWidget.inToolbar != inToolbar;
}

class GlassToolbar extends StatelessWidget {
  const GlassToolbar({super.key, required this.children, this.padding});

  final List<Widget> children;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final dark = glassIsDark(context);
    return GlassSurface(
      shape: GlassShape.pill,
      padding: padding ?? const EdgeInsets.all(kGlassToolbarPadding),
      tintColor: dark ? Colors.black : null,
      child: GlassToolbarScope(
        inToolbar: true,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: kGlassIconButtonSize),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0) const SizedBox(width: 1),
                children[i],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class GlassTitle extends StatelessWidget {
  const GlassTitle({super.key, required this.text, this.maxWidth});

  final String text;
  final double? maxWidth;

  @override
  Widget build(BuildContext context) {
    final dark = glassIsDark(context);
    final scheme = Theme.of(context).colorScheme;
    return GlassSurface(
      shape: GlassShape.pill,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      tintColor: dark ? Colors.black : null,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth ?? 260),
        child: Text(
          text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: dark ? Colors.white : scheme.onSurface,
          ),
        ),
      ),
    );
  }
}

class GlassBackButton extends StatelessWidget {
  const GlassBackButton({
    super.key,
    this.onPressed,
    this.tooltip = '返回',
    this.icon = Icons.arrow_back,
  });

  final VoidCallback? onPressed;
  final String tooltip;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      widthFactor: 1,
      heightFactor: 1,
      child: GlassToolbar(
        padding: const EdgeInsets.all(kGlassToolbarPadding),
        children: [
          CompactIconButton(
            icon: icon,
            tooltip: tooltip,
            overlay: false,
            onPressed: onPressed ?? () => Navigator.of(context).maybePop(),
          ),
        ],
      ),
    );
  }
}

/// 页面顶栏标准左侧容器：距屏幕左侧统一 8px，内部为单个玻璃工具栏
class GlassNavLeading extends StatelessWidget {
  const GlassNavLeading({super.key, required this.children});

  final List<Widget> children;

  static double widthFor(int count) {
    final toolbarWidth =
        count * kGlassIconButtonSize +
        (count > 0 ? count - 1 : 0) +
        kGlassToolbarPadding * 2;
    return toolbarWidth + kGlassPageBarInset * 2;
  }

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.only(left: kGlassPageBarInset),
        child: GlassToolbar(children: children),
      ),
    );
  }
}

/// 统一顶栏：左侧 GlassNavLeading（返回 / 前进 / 多选退出），中间 GlassTitle，
/// 右侧距屏幕 8px 的单个 GlassToolbar
/// 顶部固定区（状态栏 + 玻璃顶栏）总高度：内容滚动时从其下方穿过
double glassTopInset(BuildContext context) =>
    MediaQuery.paddingOf(context).top + kToolbarHeight;

class GlassAppBar extends StatelessWidget implements PreferredSizeWidget {
  const GlassAppBar({
    super.key,
    this.title,
    this.leading = const [],
    this.actions = const [],
  });

  final String? title;
  final List<Widget> leading;
  final List<Widget> actions;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    return AppBar(
      automaticallyImplyLeading: false,
      centerTitle: false,
      titleSpacing: leading.isEmpty ? kGlassPageBarInset : 0,
      leadingWidth: leading.isEmpty
          ? null
          : GlassNavLeading.widthFor(leading.length),
      leading: leading.isEmpty ? null : GlassNavLeading(children: leading),
      title: (title == null || title!.isEmpty)
          ? null
          : GlassTitle(text: title!),
      actions: actions.isEmpty
          ? null
          : [
              Padding(
                padding: const EdgeInsets.only(
                  left: kGlassPageBarInset,
                  right: kGlassPageBarInset,
                ),
                child: GlassToolbar(children: actions),
              ),
            ],
    );
  }
}

class GlassButton extends StatelessWidget {
  const GlassButton({
    super.key,
    this.label,
    this.icon,
    this.child,
    required this.onPressed,
    this.accent,
    this.foregroundColor,
    this.framed = true,
    this.compact = false,
    this.expand = false,
  });

  final String? label;
  final IconData? icon;
  final Widget? child;
  final VoidCallback? onPressed;
  final Color? accent;
  final Color? foregroundColor;
  final bool framed;
  final bool compact;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final scheme = Theme.of(context).colorScheme;
    final dark = glassIsDark(context);
    final fg = !enabled
        ? (dark ? Colors.white : scheme.onSurface).withValues(alpha: .38)
        : (foregroundColor ??
              accent ??
              (dark ? Colors.white : scheme.onSurface));
    final height = compact ? kGlassButtonCompactHeight : kGlassButtonHeight;
    final content = Row(
      mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (icon != null) ...[
          Icon(icon, size: compact ? 16 : 18, color: fg),
          if (label != null || child != null) const SizedBox(width: 6),
        ],
        if (child != null)
          DefaultTextStyle(
            style: TextStyle(
              fontSize: compact ? 12 : 14,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
            child: child!,
          )
        else if (label != null)
          Text(
            label!,
            style: TextStyle(
              fontSize: compact ? 12 : 14,
              fontWeight: FontWeight.w600,
              color: fg,
            ),
          ),
      ],
    );
    final padding = EdgeInsets.symmetric(
      horizontal: compact ? kGlassButtonCompactPadding : kGlassButtonPadding,
    );
    final button = SizedBox(
      height: height,
      width: expand ? double.infinity : null,
      child: framed
          ? GlassSurface(
              shape: GlassShape.panel,
              tintColor: accent != null ? accent : (dark ? Colors.black : null),
              enabled: enabled,
              padding: padding,
              child: content,
            )
          : Padding(padding: padding, child: content),
    );
    return GlassTap(
      onTap: onPressed,
      scale: enabled,
      behavior: HitTestBehavior.opaque,
      child: button,
    );
  }
}

class GlassChip extends StatelessWidget {
  const GlassChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = glassIsDark(context);
    final fg = selected
        ? scheme.primary
        : (dark ? Colors.white : scheme.onSurfaceVariant);
    return Center(
      widthFactor: 1,
      child: GlassTap(
        onTap: onTap,
        child: GlassSurface(
          shape: GlassShape.pill,
          padding: const EdgeInsets.symmetric(
            horizontal: kGlassChipPadding,
            vertical: 6,
          ),
          height: kGlassChipHeight,
          tintColor: selected ? scheme.primary : (dark ? Colors.black : null),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 15, color: fg),
                const SizedBox(width: 4),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class GlassSwitch extends StatelessWidget {
  const GlassSwitch({super.key, required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = onChanged != null;
    return GlassTap(
      onTap: enabled ? () => onChanged!(!value) : null,
      scale: enabled,
      child: GlassSurface(
        shape: GlassShape.pill,
        width: kGlassSwitchWidth,
        height: kGlassSwitchHeight,
        padding: const EdgeInsets.all(3),
        enabled: enabled,
        tintColor: value ? scheme.primary : scheme.onSurfaceVariant,
        child: AnimatedAlign(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          alignment: value ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            width: 18,
            height: 18,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: value ? .95 : .55),
              shape: BoxShape.circle,
            ),
          ),
        ),
      ),
    );
  }
}

class GlassDialogFrame extends StatelessWidget {
  const GlassDialogFrame({
    super.key,
    this.title,
    this.titleWidget,
    required this.content,
    this.actions,
  });

  final String? title;
  final Widget? titleWidget;
  final Widget content;
  final Widget? actions;

  @override
  Widget build(BuildContext context) {
    final dark = glassIsDark(context);
    final titleColor = dark
        ? Colors.white
        : Theme.of(context).colorScheme.onSurface;
    final dialogWidth = math.min(360.0, MediaQuery.sizeOf(context).width - 32);
    return Material(
      type: MaterialType.transparency,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: dialogWidth),
        child: GlassSurface(
          shape: GlassShape.panel,
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (titleWidget != null) ...[
                titleWidget!,
                const SizedBox(height: 12),
              ] else if (title != null) ...[
                Text(
                  title!,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: titleColor,
                  ),
                ),
                const SizedBox(height: 12),
              ],
              Flexible(
                fit: FlexFit.loose,
                child: DefaultTextStyle.merge(
                  style: TextStyle(color: titleColor),
                  child: content,
                ),
              ),
              if (actions != null) ...[const SizedBox(height: 16), actions!],
            ],
          ),
        ),
      ),
    );
  }
}

class GlassMenuPanel extends StatelessWidget {
  const GlassMenuPanel({
    super.key,
    required this.width,
    required this.children,
    this.padding = const EdgeInsets.all(6),
  });

  final double width;
  final List<Widget> children;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final panelWidth = math.min(width, MediaQuery.sizeOf(context).width - 24);
    return Material(
      type: MaterialType.transparency,
      child: GlassSurface(
        width: panelWidth,
        shape: GlassShape.panel,
        padding: padding,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
  }
}

/// 统一玻璃菜单项：图标 + 文字，按下缩放 1.10，选中项带主色浅底
class GlassMenuItem extends StatelessWidget {
  const GlassMenuItem({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
    this.iconColor,
    this.selected = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final Color? color;
  final Color? iconColor;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = glassIsDark(context);
    final enabled = onTap != null;
    final baseFg = dark ? Colors.white : scheme.onSurface;
    final fg = !enabled ? baseFg.withValues(alpha: .38) : (color ?? baseFg);
    final iconFg = !enabled
        ? baseFg.withValues(alpha: .38)
        : (iconColor ??
              color ??
              (dark ? Colors.white : scheme.onSurfaceVariant));
    final row = Row(
      children: [
        Icon(icon, size: 17, color: iconFg),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 14, color: fg),
          ),
        ),
      ],
    );
    return GlassTap(
      onTap: onTap,
      scale: enabled,
      child: selected
          ? GlassSurface(
              shape: GlassShape.inner,
              tintColor: scheme.primary,
              blur: false,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              child: row,
            )
          : Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              child: row,
            ),
    );
  }
}

/// 二级页面统一转场：纯水平滑动 240/200ms，无透明叠加
Route<T> glassPageRoute<T>({required WidgetBuilder builder}) {
  return PageRouteBuilder<T>(
    pageBuilder: (context, animation, secondaryAnimation) => builder(context),
    transitionDuration: const Duration(milliseconds: 240),
    reverseTransitionDuration: const Duration(milliseconds: 200),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final position = Tween<Offset>(
        begin: const Offset(1, 0),
        end: Offset.zero,
      ).chain(CurveTween(curve: Curves.easeOutCubic));
      return SlideTransition(position: animation.drive(position), child: child);
    },
  );
}
