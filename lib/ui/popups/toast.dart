import 'dart:async';

import 'package:flutter/material.dart';

import '../widgets.dart';

void showToast(BuildContext context, String message) {
  final overlay = Overlay.of(context, rootOverlay: true);
  final entry = OverlayEntry(
    builder: (context) {
      final fg = glassIsDark(context)
          ? Colors.white
          : Theme.of(context).colorScheme.onSurface;
      return Positioned.fill(
        child: IgnorePointer(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.end,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(
                  24,
                  0,
                  24,
                  96 + MediaQuery.paddingOf(context).bottom,
                ),
                child: GlassSurface(
                  shape: GlassShape.panel,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 560),
                    child: Text(
                      message,
                      style: TextStyle(fontSize: 13, color: fg),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
  overlay.insert(entry);
  Timer(const Duration(milliseconds: 2400), () {
    if (entry.mounted) {
      entry.remove();
    }
  });
}

/// 居中短暂提示弹窗：用于收藏 / 取消收藏等即时反馈
void showCenteredPopup(
  BuildContext context, {
  required String message,
  IconData? icon,
  Color? iconColor,
}) {
  final overlay = Overlay.of(context, rootOverlay: true);
  final entry = OverlayEntry(
    builder: (context) {
      final scheme = Theme.of(context).colorScheme;
      final dark = glassIsDark(context);
      final fg = dark ? Colors.white : scheme.onSurface;
      return Positioned.fill(
        child: IgnorePointer(
          child: Center(
            child: GlassSurface(
              shape: GlassShape.panel,
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
              blur: false,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon != null) ...[
                    Icon(
                      icon,
                      size: 20,
                      color:
                          iconColor ??
                          (dark ? Colors.white70 : scheme.onSurfaceVariant),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Text(message, style: TextStyle(fontSize: 14, color: fg)),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
  overlay.insert(entry);
  Timer(const Duration(milliseconds: 1300), () {
    if (entry.mounted) entry.remove();
  });
}
