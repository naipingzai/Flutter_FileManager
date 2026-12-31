import 'package:flutter/material.dart';

import 'glass.dart';

/// 语义色令牌：收藏 / 复制 / 移动 / 成功 / 搜索高亮等跨页面统一配色。
class AppColors {
  static const favorite = Color(0xFFE2A04A);
  static const copy = Color(0xFF4A8FE7);
  static const move = Color(0xFFE0A458);
  static const success = Color(0xFF3A9E74);
  static const folder = Color(0xFFD27CA3);
  static const badge = Color(0xFFE0475B);
  static const matchCurrent = Color(0xFFFFB74D);
  static const matchOther = Color(0xFFFFF176);
}

class AppTheme {
  static const lightSurface = Color(0xFFF7F4F8);
  static const lightCard = Color(0xFFFFFFFF);
  static const lightSurface2 = Color(0xFFEFE9F1);
  static const lightText = Color(0xFF1D1B20);
  static const lightTextDim = Color(0xFF5F5B66);
  static const lightDivider = Color(0xFFE2DDE5);
  static const brandPink = Color(0xFFE58BB8); // 淡粉（品牌主色）
  static const dangerRed = Color(0xFFC93A62);

  static ThemeData build() {
    final scheme = ColorScheme.light(
      surface: lightSurface,
      surfaceContainerHighest: lightSurface2,
      primary: brandPink,
      onPrimary: Colors.white,
      secondary: brandPink,
      onSurface: lightText,
      onSurfaceVariant: lightTextDim,
      outline: const Color(0xFF8A8490),
      error: dangerRed,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: lightSurface,
      cardColor: lightCard,
      dividerColor: lightDivider,
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      textTheme: const TextTheme(
        bodyMedium: TextStyle(color: lightText, fontSize: 14),
        bodySmall: TextStyle(color: lightTextDim, fontSize: 12),
        titleLarge: TextStyle(
          color: lightText,
          fontSize: 20,
          fontWeight: FontWeight.w600,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(kRadiusButton),
            ),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: ButtonStyle(
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(kRadiusButton),
            ),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: ButtonStyle(
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(kRadiusButton),
            ),
          ),
        ),
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(kRadiusButton),
        ),
      ),
      dialogTheme: DialogThemeData(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(kRadiusCard),
        ),
        backgroundColor: lightCard.withValues(alpha: .92),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(kRadiusButton),
            ),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(kRadiusButton),
        ),
      ),
    );
  }
}

class BackgroundPreset {
  static const colors = <Color>[
    Color(0xFFF7F4F8), // 0 默认（同主题表面色，与标题栏一致）
    Color(0xFFF7F3EA), // 1 米白
    Color(0xFFFAEEF3), // 2 淡粉
    Color(0xFFEAF4F2), // 3 浅青
    Color(0xFFEAF1F8), // 4 淡蓝
    Color(0xFFEDF4E9), // 5 淡绿
    Color(0xFFF8F2E0), // 6 淡黄
    Color(0xFFECECEC), // 7 浅灰
    Color(0xFF1E1E24), // 8 深色
  ];
  static const labels = ['默认', '米白', '淡粉', '浅青', '淡蓝', '淡绿', '淡黄', '浅灰', '深色'];
}
