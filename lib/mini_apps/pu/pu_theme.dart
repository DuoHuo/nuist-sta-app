import 'package:flutter/material.dart';

import '../../core/colors.dart';
import 'pu_models.dart';

/// 明暗主题校准后的克制 PU 品牌强调色（取代硬编码 `Colors.deepOrange`）。
Color puAccent(AppPalette palette) => palette.brightness == Brightness.dark
    ? const Color(0xFFDA8E5B)
    : const Color(0xFFC2642A);

/// 活动状态徽章的低饱和柔和配色。
({Color background, Color foreground}) puStatusStyle(
  AppPalette palette,
  PuActivityStatus status,
) {
  final isDark = palette.brightness == Brightness.dark;
  final tint = switch (status) {
    PuActivityStatus.pending =>
      isDark ? const Color(0xFFD6A86E) : const Color(0xFF9E6B2B),
    PuActivityStatus.upcoming =>
      isDark ? const Color(0xFF8FB4D9) : const Color(0xFF456D94),
    PuActivityStatus.ongoing =>
      isDark ? const Color(0xFF82B896) : const Color(0xFF3E7554),
    PuActivityStatus.ended =>
      isDark ? const Color(0xFF9FA5B2) : const Color(0xFF5D6472),
    PuActivityStatus.completed =>
      isDark ? const Color(0xFF8BA89E) : const Color(0xFF4A6B60),
  };
  return (
    background: Color.alphaBlend(
      tint.withValues(alpha: isDark ? 0.14 : 0.09),
      palette.surface,
    ),
    foreground: Color.alphaBlend(
      tint.withValues(alpha: isDark ? 0.72 : 0.85),
      palette.titleText,
    ),
  );
}

/// 分类标签的低调中性配色。
({Color background, Color border, Color foreground}) puCategoryStyle(
  AppPalette palette,
) {
  final isDark = palette.brightness == Brightness.dark;
  return (
    background: palette.divider.withValues(alpha: isDark ? 0.25 : 0.35),
    border: palette.divider.withValues(alpha: isDark ? 0.45 : 0.7),
    foreground: palette.labelText,
  );
}
