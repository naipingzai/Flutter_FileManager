import 'package:flutter/material.dart';

import 'glass.dart';

/// 非玻璃语义接口：不模糊的纯色 / 描边 / 占位 / 遮罩 / 徽标。
/// 文件条目、状态徽标、图片与视频画面等不套 `GlassSurface`，统一从这里取值。
class NoGlass {
  NoGlass._();

  static BoxDecoration decoration({
    required Color color,
    BorderRadiusGeometry? borderRadius,
    Color? borderColor,
    double borderWidth = 1,
  }) {
    return BoxDecoration(
      color: color,
      borderRadius: borderRadius ?? BorderRadius.circular(kRadiusCard),
      border: borderColor == null
          ? null
          : Border.all(color: borderColor, width: borderWidth),
    );
  }

  /// 实底卡片：白底 + 细描边，深色背景自动切换为半透明黑底。
  static BoxDecoration surface(
    BuildContext context, {
    double radius = kRadiusCard,
    bool selected = false,
    bool pressed = false,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final dark = glassIsDark(context);
    final base = dark
        ? Colors.black.withValues(alpha: .34)
        : Colors.white.withValues(alpha: .78);
    if (selected) {
      return decoration(
        color: Color.alphaBlend(
          scheme.primary.withValues(alpha: kTapAlpha),
          base,
        ),
        borderRadius: BorderRadius.circular(radius),
        borderColor: scheme.primary,
        borderWidth: 1.4,
      );
    }
    return decoration(
      color: pressed
          ? Color.alphaBlend(scheme.primary.withValues(alpha: .10), base)
          : base,
      borderRadius: BorderRadius.circular(radius),
      borderColor: dark
          ? Colors.white.withValues(alpha: .12)
          : scheme.outlineVariant.withValues(alpha: .9),
    );
  }

  /// 图标色调色：浅色背景保持原色，深色背景提亮。
  static Color tint(BuildContext context, Color color) {
    if (!glassIsDark(context)) return color;
    return Color.lerp(color, Colors.white, .35) ?? color;
  }

  /// 圆形非玻璃底色（头像底、勾选角标底等）。
  static Widget circle({
    required Widget child,
    required double size,
    Color? color,
  }) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color ?? Colors.black.withValues(alpha: .35),
        shape: BoxShape.circle,
      ),
      child: child,
    );
  }
}
