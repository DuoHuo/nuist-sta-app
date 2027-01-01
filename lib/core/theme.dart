import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'app_snack_bar.dart';
import 'colors.dart';
import 'navigation/app_page_transitions.dart';
import 'radii.dart';

/// 浅色主题。[predictiveBack]、[transitionDuration] 见 [_buildTheme]。
ThemeData appLightTheme({
  bool predictiveBack = true,
  Duration transitionDuration = Durations.extralong1,
}) => _buildTheme(
  Brightness.light,
  predictiveBack: predictiveBack,
  transitionDuration: transitionDuration,
);

/// 深色主题。[predictiveBack]、[transitionDuration] 见 [_buildTheme]。
ThemeData appDarkTheme({
  bool predictiveBack = true,
  Duration transitionDuration = Durations.extralong1,
}) => _buildTheme(
  Brightness.dark,
  predictiveBack: predictiveBack,
  transitionDuration: transitionDuration,
);

/// 按明暗构造主题。
///
/// 两套主题只有色板不同，结构保持一致，避免明暗下控件尺寸、圆角出现差异。
/// 色板挂在 `extensions` 上，业务代码用 [AppPalette.of] 取。
/// [predictiveBack] 为 `false` 时 Android 页面只保留普通进出转场，返回手势不再跟手。
/// [transitionDuration] 是 Android 页面进出与返回的转场时长，见 `AppBackAnimationSpeed`。
ThemeData _buildTheme(
  Brightness brightness, {
  required bool predictiveBack,
  required Duration transitionDuration,
}) {
  final palette = AppPalette.forBrightness(brightness);
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    // Windows 保留 Segoe UI 显示英文和数字，优先用简体中文字体补齐汉字，
    // 避免同一个词回退到不同字重的日文和繁体中文字体。
    fontFamilyFallback:
        !kIsWeb && defaultTargetPlatform == TargetPlatform.windows
        ? const ['Microsoft YaHei UI', 'Microsoft YaHei', 'Noto Sans SC']
        : null,
    // Android 普通进出小幅平移并淡入淡出；预测性返回
    // 拖动时缩小预览，松手后从预览状态滑出。关闭时保留同款普通进出转场。
    // 明暗主题共用配置，其余平台沿用 Flutter 默认转场。
    pageTransitionsTheme: PageTransitionsTheme(
      builders: {
        ...const PageTransitionsTheme().builders,
        TargetPlatform.android: AppPageTransitionsBuilder(
          duration: transitionDuration,
          predictiveBack: predictiveBack,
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
        borderRadius: BorderRadius.circular(AppRadii.snackBar),
        side: BorderSide(color: palette.divider),
      ),
      behavior: SnackBarBehavior.floating,
      insetPadding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      // 操作始终与正文同一行；正文在按钮左侧自然换行。
      actionOverflowThreshold: 1,
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: palette.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.settingsGroupDefault),
        side: BorderSide(color: palette.divider),
      ),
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
    extensions: <ThemeExtension<dynamic>>[palette, AppRadii.defaults],
  );
}
