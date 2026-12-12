import 'package:flutter/material.dart';

import 'app_snack_bar.dart';
import 'colors.dart';

/// 浅色主题。[predictiveBack] 见 [_buildTheme]。
ThemeData appLightTheme({bool predictiveBack = true}) =>
    _buildTheme(Brightness.light, predictiveBack: predictiveBack);

/// 深色主题。[predictiveBack] 见 [_buildTheme]。
ThemeData appDarkTheme({bool predictiveBack = true}) =>
    _buildTheme(Brightness.dark, predictiveBack: predictiveBack);

/// 按明暗构造主题。
///
/// 两套主题只有色板不同，结构保持一致，避免明暗下控件尺寸、圆角出现差异。
/// 色板挂在 `extensions` 上，业务代码用 [AppPalette.of] 取。
/// [predictiveBack] 为 `false` 时 Android 页面只保留普通进出转场，返回手势不再跟手。
ThemeData _buildTheme(Brightness brightness, {required bool predictiveBack}) {
  final palette = AppPalette.forBrightness(brightness);
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    // Android 默认全局启用预测性返回，覆盖 go_router 与直接 push 的 Material 路由。
    // 关闭时换成预测性返回在非手势导航下使用的同款转场，进出页观感不变。
    // 明暗主题共用配置，其余平台沿用 Flutter 默认转场。
    pageTransitionsTheme: PageTransitionsTheme(
      builders: {
        ...const PageTransitionsTheme().builders,
        TargetPlatform.android: predictiveBack
            ? PredictiveBackPageTransitionsBuilder(
                fallbackColor: palette.pageBg,
              )
            : FadeForwardsPageTransitionsBuilder(
                backgroundColor: palette.pageBg,
              ),
      },
    ),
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
      centerTitle: true,
      elevation: 0,
      titleTextStyle: TextStyle(
        color: palette.titleText,
        fontSize: 17,
        fontWeight: FontWeight.w600,
      ),
    ),
    extensions: <ThemeExtension<dynamic>>[palette],
  );
}
