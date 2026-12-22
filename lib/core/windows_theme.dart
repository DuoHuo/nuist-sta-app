import 'package:flutter/material.dart';

import 'app_snack_bar.dart';
import 'colors.dart';

/// Windows 调色板、字号、表单和窗口级控件样式。
ThemeData buildWindowsTheme(Brightness brightness) {
  final base = AppPalette.forBrightness(brightness);
  final palette = base.isDark
      ? base.copyWith(
          pageBg: const Color(0xff101925),
          surface: const Color(0xff19283a),
          titleText: const Color(0xffe3efff),
          labelText: const Color(0xffb4c6d9),
          hint: const Color(0xffa1b6cd),
          accent: const Color(0xff69bcff),
          divider: const Color(0xff2b3e53),
          rowDivider: const Color(0xff2b3e53),
        )
      : base.copyWith(
          pageBg: const Color(0xfff2f6fa),
          titleText: const Color(0xff142e47),
          labelText: const Color(0xff39536d),
          hint: const Color(0xff60758b),
          accent: const Color(0xff086db8),
          divider: const Color(0xffe2ebf3),
          rowDivider: const Color(0xffe2ebf3),
        );
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    // Windows 保留 Segoe UI 显示英文和数字，优先用简体中文字体补齐汉字，
    // 避免同一个词回退到不同字重的日文和繁体中文字体。
    fontFamilyFallback: const [
      'Microsoft YaHei UI',
      'Microsoft YaHei',
      'Noto Sans SC',
    ],
    // 品牌色不走 M3 seed 推导：seed 会把 primary 调成算法生成的近似色，
    // 和设计稿的 accent 对不上。这里直接指定 primary / surface。
    colorScheme:
        ColorScheme.fromSeed(
          seedColor: palette.accent,
          brightness: brightness,
        ).copyWith(
          primary: palette.accent,
          surface: palette.surface,
          error: palette.danger,
        ),
    cardTheme: CardThemeData(
      color: palette.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: palette.divider),
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: palette.surface,
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: palette.divider),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: palette.accent),
      ),
    ),
    scaffoldBackgroundColor: palette.pageBg,
    dividerColor: palette.divider,
    snackBarTheme: SnackBarThemeData(
      backgroundColor: palette.surface,
      contentTextStyle: TextStyle(
        color: palette.titleText,
        fontSize: 15,
        height: 1.35,
      ),
      actionTextColor: appSnackBarActionColor(palette),
      actionBackgroundColor: palette.accent.withValues(alpha: 0.08),
      disabledActionTextColor: palette.labelText,
      elevation: 3,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: palette.divider),
      ),
      behavior: SnackBarBehavior.floating,
      insetPadding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      // 操作始终与正文同一行；正文在按钮左侧自然换行。
      actionOverflowThreshold: 1,
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: palette.surface,
      surfaceTintColor: Colors.transparent,
      foregroundColor: palette.titleText,
      centerTitle: false,
      elevation: 0,
      titleTextStyle: TextStyle(
        color: palette.titleText,
        fontSize: 19,
        fontWeight: FontWeight.w600,
      ),
    ),
    extensions: <ThemeExtension<dynamic>>[palette],
  );
}
