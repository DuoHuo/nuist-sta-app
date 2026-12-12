import 'package:flutter/material.dart';

import 'app_snack_bar.dart';
import 'colors.dart';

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
    // Android 全局使用 Flutter 内置的 Material 转场，覆盖 go_router 与直接 push 的
    // Material 路由；默认接入预测性返回手势跟手，关闭时换成预测性返回在非手势导航下
    // 使用的同款转场，进出页观感不变。两者时长都按 [transitionDuration]。
    // 明暗主题共用配置，其余平台沿用 Flutter 默认转场。
    pageTransitionsTheme: PageTransitionsTheme(
      builders: {
        ...const PageTransitionsTheme().builders,
        TargetPlatform.android: predictiveBack
            ? _PredictiveBackTransitions(
                duration: transitionDuration,
                fallbackColor: palette.pageBg,
              )
            : _FadeForwardsTransitions(
                duration: transitionDuration,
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

/// 时长可调的 [PredictiveBackPageTransitionsBuilder]，动画本身沿用 Flutter 内置实现。
class _PredictiveBackTransitions extends PredictiveBackPageTransitionsBuilder {
  const _PredictiveBackTransitions({
    required this.duration,
    super.fallbackColor,
  });

  final Duration duration;

  @override
  Duration get transitionDuration => duration;
}

/// 时长可调的 [FadeForwardsPageTransitionsBuilder]，动画本身沿用 Flutter 内置实现。
class _FadeForwardsTransitions extends FadeForwardsPageTransitionsBuilder {
  const _FadeForwardsTransitions({
    required this.duration,
    super.backgroundColor,
  });

  final Duration duration;

  @override
  Duration get transitionDuration => duration;
}
