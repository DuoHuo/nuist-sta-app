import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/colors.dart';
import '../../core/ui/system_bars.dart';
import 'timetable_colors.dart';
import 'timetable_models.dart';

/// 实时课表 UI Token（对齐 design/timetable-spec.md v0.2）。
///
/// 颜色分两类：
/// - 页面 chrome（底色、面色、文字、分隔线、强调色、非本周格）随系统明暗切换，
///   调用方用 [TimetableTheme.colorsOf] 从 context 取 [TimetableColors]，不要自己写
///   `isDark ? xxxDark : xxx`。本类里的 `static const` 只是两套基准值，用于构造
///   [TimetableColors.light] / [TimetableColors.dark]，以及确实需要 `const` 的场景。
/// - 课程色板（[coursePalettes]、[courseColor]、[courseTextColor]、[blendCellBg]）
///   是用户在设置里选的固定色板，明暗两套主题取值相同，理由见 [blendCellBg]。
abstract final class TimetableTheme {
  // ---- 颜色（复用 AppColors + 课表专用 *）----
  // 每个 token 的浅色值与深色值并列，成对喂给 [TimetableColors]。
  static const Color pageBg = AppColors.pageBg;
  static const Color pageBgDark = Color(0xFF121316);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color surfaceDark = Color(0xFF1C1D21);
  static const Color titleText = AppColors.titleText;
  static const Color titleTextDark = Color(0xFFF2F3F5);
  static const Color labelText = AppColors.labelText;
  static const Color labelTextDark = Color(0xFFC8CBD2);
  static const Color hint = AppColors.hint;
  static const Color hintDark = Color(0xFF8A8F99);
  static const Color divider = AppColors.divider;
  static const Color dividerDark = Color(0xFF2A2C32);

  /// 列表行右侧箭头，与 App 其余列表一致（[AppPalette.chevron]）。
  static const Color chevron = AppColors.chevron;
  static const Color chevronDark = AppColorsDark.chevron;

  /// 未选中的筹码（周次 FilterChip）底色：浅色沿用 [AppColors.rowDivider]。
  static const Color chipBg = AppColors.rowDivider;
  static const Color chipBgDark = Color(0xFF2A2C31);
  static const Color accent = AppColors.accent;
  static const Color accentDark = Color(0xFF4DA3F5);
  static const Color success = AppColors.success;
  static const Color successDark = AppColorsDark.success;
  static const Color warning = AppColors.warning;
  static const Color warningDark = AppColorsDark.warning;
  static const Color danger = AppColors.danger;
  static const Color dangerDark = AppColorsDark.danger;

  // ---- 同步变动类型胶囊（浅/深成对，设计师定稿）----
  // 浅色：浅底 + 同色系深字；深色：同系提亮字 + 压暗底，保证对比。
  static const Color changeAddedBg = Color(0xFFE8F5E9);
  static const Color changeAddedBgDark = Color(0xFF1F3A24);
  static const Color changeAddedFg = Color(0xFF2E7D32);
  static const Color changeAddedFgDark = Color(0xFF81C784);

  static const Color changeRemovedBg = Color(0xFFFDECEA);
  static const Color changeRemovedBgDark = Color(0xFF3D1F1F);
  static const Color changeRemovedFg = Color(0xFFC62828);
  static const Color changeRemovedFgDark = Color(0xFFEF9A9A);

  static const Color changeTimeBg = Color(0xFFFFF3E0);
  static const Color changeTimeBgDark = Color(0xFF3D2C14);
  static const Color changeTimeFg = Color(0xFFE65100);
  static const Color changeTimeFgDark = Color(0xFFFFB74D);

  static const Color changeLocationBg = Color(0xFFE3F2FD);
  static const Color changeLocationBgDark = Color(0xFF1A2C3D);
  static const Color changeLocationFg = Color(0xFF1565C0);
  static const Color changeLocationFgDark = Color(0xFF90CAF9);

  static const Color changeTeacherBg = Color(0xFFF3E5F5);
  static const Color changeTeacherBgDark = Color(0xFF2E1F36);
  static const Color changeTeacherFg = Color(0xFF6A1B9A);
  static const Color changeTeacherFgDark = Color(0xFFCE93D8);

  static const Color changeRetakeBg = Color(0xFFECEFF1);
  static const Color changeRetakeBgDark = Color(0xFF263238);
  static const Color changeRetakeFg = Color(0xFF455A64);
  static const Color changeRetakeFgDark = Color(0xFFB0BEC5);

  /// 今天表头底色：accent @12%。
  static Color get accentSoft => accent.withValues(alpha: 0.12);

  static Color get accentSoftDark => accentDark.withValues(alpha: 0.18);

  /// 当前主题的课表 chrome 配色。取不到色板时退化成浅色（同 [AppPalette.of]）。
  static TimetableColors colorsOf(BuildContext context) =>
      colorsForBrightness(AppPalette.of(context).brightness);

  /// 按明暗取课表 chrome 配色。
  static TimetableColors colorsForBrightness(Brightness brightness) =>
      brightness == Brightness.dark
      ? TimetableColors.dark
      : TimetableColors.light;

  /// 非本周格（spec §13.8）：白底 + 1px #DADDE3 描边（随圆角）+ #6B7280 字。
  /// 不使用任何配色色值，A/B/C 三套都不会撞色；不透明度设置不作用于它。
  static const Color offWeekBg = Color(0xFFFFFFFF);
  static const Color offWeekBorder = Color(0xFFDADDE3);
  static const double offWeekBorderWidth = 1;

  /// 深色下的非本周格：纯白格子太刺眼，改用比 [surfaceDark] 略亮一档的中性面色，
  /// 同样不取任何配色色值，A/B/C 三套都不会撞色。
  static const Color offWeekBgDark = Color(0xFF22242A);
  static const Color offWeekBorderDark = Color(0xFF3A3D45);

  /// 非本周格文字（课名/地点/老师/代码）与「非本周」胶囊的描边和字（§13.8，
  /// 白底对比度约 4.8）。
  static const Color offWeekText = Color(0xFF6B7280);

  /// 深色下的非本周格文字：在 [offWeekBgDark] 上对比度约 6.1，不低于浅色的 4.8。
  static const Color offWeekTextDark = Color(0xFF9CA3AF);

  /// 旧名保留为别名（指向 §13.8 新 token，不再有独立灰色值）。
  static const Color inactiveCellBg = offWeekBg;
  static const Color inactiveCellFg = offWeekText;
  static const Color inactiveCellBgDark = Color(0xFF2A2C32);
  static const Color inactiveCellFgDark = Color(0xFF8A8F99);

  /// 内置配色方案（底层只保存浅色底色，浅色文字与深色色对均实时计算）。
  static Map<CoursePaletteScheme, List<CourseColorPair>> get coursePalettes => {
    for (final scheme in CoursePaletteScheme.values) scheme: pairsOf(scheme),
  };

  /// 默认方案（不传 scheme 时用）。
  static const CoursePaletteScheme currentScheme = kDefaultCoursePaletteScheme;

  /// [scheme] 方案的浅色 (底色, 文字色) 列表（由浅色底色实时计算）。
  static List<CourseColorPair> pairsOf(CoursePaletteScheme scheme) {
    final colors = kPaletteLightBgArgb[scheme] ?? kSoftPaletteColors;
    return [for (final argb in colors) lightCoursePair(Color(argb))];
  }

  /// 底色按不透明度 [opacity]（30–100）往页面底色 [pageBg] 混合（spec §13.4/§13.6），
  /// 结果不透明。文字、角标、冲突圆点不走这里。
  static Color blendCellBg(Color bg, int opacity, {bool dark = false}) {
    final t = (opacity.clamp(30, 100)) / 100.0;
    if (t >= 1) return bg;
    return Color.lerp(dark ? darkCellMixBase : pageBg, bg, t)!;
  }

  /// 深色下课程格 / 考试格换算的混合目标（= 深色页面底 #121316）。
  static const Color darkCellMixBase = pageBgDark;

  /// 深色考试格底色：考试色往 #121316 混的比例。
  static const double darkExamMix = 0.25;

  /// 从任意浅色底色实时计算浅色模式（底色, 文字色）：
  /// - 浅色/粉彩底（相对亮度 > 0.50）：保留原底色，生成同色系深字（对比度 ≥ 5.2）；
  /// - 中深/高饱和实底（如 WakeUp 9 色，相对亮度 ≤ 0.50）：保留原底色配纯白字。
  static CourseColorPair lightCoursePair(Color lightBg) {
    final bg = lightBg.withValues(alpha: 1);
    final lum = bg.computeLuminance();
    if (lum > 0.50) {
      final hsl = HSLColor.fromColor(bg);
      final candidate = hsl.saturation < 0.08
          ? const Color(0xFF2A2E35)
          : HSLColor.fromAHSL(
              1.0,
              hsl.hue,
              (hsl.saturation * 0.85).clamp(0.32, 0.82),
              0.28,
            ).toColor();
      return CourseColorPair(
        bg,
        readableCellText(bg, candidate, minContrast: 5.2),
      );
    }
    return CourseColorPair(bg, forcedWhiteText);
  }

  /// 从任意浅色底色实时计算深色模式（底色, 文字色）：
  /// 保留原色相，按色相感知明度补偿压暗为低明度暗底，配同色系高明度浅字（对比度 ≥ 7.0）。
  static CourseColorPair darkCoursePairFromLight(Color lightBg) {
    final opaque = lightBg.withValues(alpha: 1);
    final hsl = HSLColor.fromColor(opaque);
    final hue = hsl.hue;
    final sat = hsl.saturation;
    final double darkL;
    if (hue >= 40 && hue <= 175) {
      darkL = 0.165;
    } else if (hue >= 205 && hue <= 295) {
      darkL = 0.215;
    } else {
      darkL = 0.185;
    }
    final darkS = sat < 0.08 ? sat : (sat * 0.52).clamp(0.24, 0.48);
    final darkBg = HSLColor.fromAHSL(1.0, hue, darkS, darkL).toColor();
    final candidateFg = sat < 0.08
        ? const Color(0xFFDDE1E8)
        : HSLColor.fromAHSL(
            1.0,
            hue,
            (sat * 0.85).clamp(0.45, 0.90),
            0.80,
          ).toColor();
    return CourseColorPair(
      darkBg,
      readableCellText(darkBg, candidateFg, minContrast: 7.0),
    );
  }

  /// 兼容旧签名：从浅色 [CourseColorPair] 实时换算深色色对。
  static CourseColorPair darkCoursePair(CourseColorPair light) =>
      darkCoursePairFromLight(light.bg);

  static const int _coursePairCacheCapacity = 128;
  static final _coursePairCache = <(Color, bool), CourseColorPair>{};

  /// 任意浅色底色 → 当前明暗下的（底色, 文字色），带 128 条有界 LRU 缓存。
  static CourseColorPair pairFromLightColor(
    Color lightBg, {
    bool dark = false,
  }) {
    final normalized = lightBg.withValues(alpha: 1);
    final key = (normalized, dark);
    final cached = _coursePairCache.remove(key);
    if (cached != null) {
      _coursePairCache[key] = cached;
      return cached;
    }
    final pair = dark
        ? darkCoursePairFromLight(normalized)
        : lightCoursePair(normalized);
    if (_coursePairCache.length >= _coursePairCacheCapacity) {
      _coursePairCache.remove(_coursePairCache.keys.first);
    }
    _coursePairCache[key] = pair;
    return pair;
  }

  /// 指定色卡定义 + 色号 → 当前明暗下的（底色, 文字色）。
  ///
  /// WakeUp 风格色卡保留高饱和原色与纯白字（`courseTextColor = #FFFFFFFF`）；
  /// 普通色卡在深色模式下按感知明度压暗并生成高对比度同系浅字。
  static CourseColorPair resolveCoursePair(
    int index,
    CoursePaletteDefinition palette, {
    bool dark = false,
  }) {
    final base = Color(palette.argbAt(index));
    if (palette.useWakeupStyle) {
      return CourseColorPair(base.withValues(alpha: 1), forcedWhiteText);
    }
    return pairFromLightColor(base, dark: dark);
  }

  /// 将浅色自定义课表背景自动压暗为适配深色模式的柔和低亮度底色。
  static Color autoDarkBackgroundColor(Color lightBg) {
    final hsl = HSLColor.fromColor(lightBg.withValues(alpha: 1));
    final darkL = hsl.lightness > 0.22
        ? (0.105 + (hsl.lightness - 0.22) * 0.045).clamp(0.105, 0.14)
        : hsl.lightness.clamp(0.06, 0.16);
    final darkS = hsl.saturation < 0.08
        ? hsl.saturation
        : (hsl.saturation * 0.42).clamp(0.08, 0.35);
    return HSLColor.fromAHSL(1.0, hsl.hue, darkS, darkL).toColor();
  }

  /// 综合系统明暗、用户自定义背景与当前色卡，解析完整的课表背景与渲染规格。
  static TimetableBackgroundSpec resolveBackground({
    required Brightness brightness,
    required TimetableSettings settings,
    required CoursePaletteDefinition palette,
    int? overrideOpacity,
  }) {
    final isSystemDark = brightness == Brightness.dark;
    final customArgb = settings.backgroundColor;
    final paletteLightArgb = palette.backgroundColor;

    late final bool hasCustomBackground;
    late final Color topColor;
    Color? bottomColor;

    if (customArgb != null) {
      hasCustomBackground = true;
      final light = Color(customArgb | 0xFF000000);
      topColor = isSystemDark ? autoDarkBackgroundColor(light) : light;
    } else if (paletteLightArgb != null) {
      hasCustomBackground = true;
      if (isSystemDark) {
        topColor = palette.darkBackgroundColor != null
            ? Color(palette.darkBackgroundColor! | 0xFF000000)
            : autoDarkBackgroundColor(Color(paletteLightArgb | 0xFF000000));
      } else {
        topColor = Color(paletteLightArgb | 0xFF000000);
        if (palette.backgroundGradientEndColor != null) {
          bottomColor = Color(palette.backgroundGradientEndColor! | 0xFF000000);
        }
      }
    } else {
      hasCustomBackground = false;
      topColor = isSystemDark ? pageBgDark : pageBg;
    }

    final representativeBg = bottomColor != null
        ? Color.lerp(topColor, bottomColor, 0.5)!
        : topColor;
    final isDarkSurface = representativeBg.computeLuminance() < 0.35;
    final topIsDark = topColor.computeLuminance() < 0.35;
    final useWakeupStyle = palette.useWakeupStyle;
    final rawOpacity =
        overrideOpacity ??
        (!settings.cellOpacityCustomized && palette.defaultCellOpacity != null
            ? palette.defaultCellOpacity!
            : settings.cellOpacity);
    final opacity = rawOpacity.clamp(30, 100);
    final showGridLines = settings.showGridLines && !useWakeupStyle;
    final useTrueAlpha = opacity < 100 || hasCustomBackground;

    final Color effectiveTitle;
    final Color effectiveLabel;
    final Color effectiveHint;
    final Color effectiveDivider;
    if (!hasCustomBackground) {
      effectiveTitle = isDarkSurface ? titleTextDark : titleText;
      effectiveLabel = isDarkSurface ? labelTextDark : labelText;
      effectiveHint = isDarkSurface ? hintDark : hint;
      effectiveDivider = isDarkSurface ? dividerDark : divider;
    } else if (useWakeupStyle) {
      effectiveTitle = isDarkSurface ? Colors.white : Colors.black;
      effectiveLabel = effectiveTitle.withValues(alpha: 0.72);
      effectiveHint = effectiveTitle.withValues(alpha: 0.56);
      effectiveDivider = effectiveTitle.withValues(
        alpha: isDarkSurface ? 0.14 : 0.10,
      );
    } else {
      effectiveTitle = isDarkSurface
          ? const Color(0xFFF2F3F5)
          : const Color(0xFF171A1F);
      effectiveLabel = isDarkSurface
          ? const Color(0xFFD0D5DD)
          : const Color(0xFF3E4451);
      effectiveHint = effectiveTitle.withValues(alpha: 0.62);
      effectiveDivider = effectiveTitle.withValues(
        alpha: isDarkSurface ? 0.14 : 0.10,
      );
    }

    final Color todayWeekday;
    final Color todayBadgeBg;
    final Color todayBadgeFg;
    if (useWakeupStyle) {
      todayWeekday = effectiveTitle;
      todayBadgeBg = effectiveTitle.withValues(alpha: 199 / 255.0);
      todayBadgeFg = isDarkSurface ? const Color(0xFF1C1E24) : Colors.white;
    } else {
      final candidateAccent = isDarkSurface ? accentDark : accent;
      todayWeekday = hasCustomBackground
          ? readableCellText(topColor, candidateAccent)
          : candidateAccent;
      todayBadgeBg = Colors.transparent;
      todayBadgeFg = todayWeekday;
    }

    return TimetableBackgroundSpec(
      hasCustomBackground: hasCustomBackground,
      topColor: topColor,
      bottomColor: bottomColor,
      representativeBg: representativeBg,
      isDarkSurface: isDarkSurface,
      topIsDark: topIsDark,
      useWakeupStyle: useWakeupStyle,
      useTrueAlpha: useTrueAlpha,
      showGridLines: showGridLines,
      effectiveOpacity: opacity,
      titleText: effectiveTitle,
      labelText: effectiveLabel,
      hint: effectiveHint,
      divider: effectiveDivider,
      todayWeekdayText: todayWeekday,
      todayBadgeBg: todayBadgeBg,
      todayBadgeText: todayBadgeFg,
      nonTodayHeaderAlpha: useWakeupStyle ? 0.32 : 1.0,
      periodTimeAlpha: useWakeupStyle ? 0.56 : 1.0,
      cellBorderColor: useWakeupStyle
          ? const Color(kWakeupCellStrokeColor)
          : null,
      cellBorderWidth: useWakeupStyle ? 1.0 : 0.0,
    );
  }

  /// 内置方案色号 → 当前明暗下的（底色, 文字色），均由浅色底色实时计算。
  static CourseColorPair coursePair(
    int index, {
    CoursePaletteScheme scheme = currentScheme,
    bool dark = false,
  }) {
    final colors = kPaletteLightBgArgb[scheme] ?? kSoftPaletteColors;
    final safe = index < 0 ? 0 : index % colors.length;
    return pairFromLightColor(Color(colors[safe]), dark: dark);
  }

  /// 课程 / 考试共用的 12 个预设（PM 1020 终稿 + 设计给定棕）。
  ///
  /// 冷暖交错排布；B 的大色块 / 选色器 / 考试色共用此列表。
  /// 自动分配后显示为柔和配色；手动选定颜色则由 [userCoursePair] 保留原色。
  static const List<Color> coursePresetColors = [
    Color(0xFFE91E63), // 1 粉 warm
    Color(0xFF2196F3), // 2 蓝 cool
    Color(0xFFFF5722), // 3 深橙 warm
    Color(0xFF009688), // 4 青绿 cool
    Color(0xFFF44336), // 5 红 warm
    Color(0xFF3F51B5), // 6 靛 cool
    Color(0xFFFF9800), // 7 橙 warm
    Color(0xFF4CAF50), // 8 绿 cool
    Color(0xFF9C27B0), // 9 紫 warm
    Color(0xFF00BCD4), // 10 青 cool
    Color(0xFFFFC107), // 11 琥珀 warm
    Color(0xFF795548), // 12 棕 warm（设计给定）
  ];

  /// 冷色相带：约青绿–靛蓝（100°–260°）。其余视为暖色（红橙黄粉紫等）。
  static bool isCoolHue(double hue) {
    final h = hue % 360.0;
    return h > 100 && h < 260;
  }

  /// 冷暖交错排列，保证无连续 ≥3 个冷色。
  static List<Color> interleaveWarmCool(List<Color> colors) {
    final warm = <Color>[];
    final cool = <Color>[];
    for (final c in colors) {
      if (isCoolHue(HSVColor.fromColor(c).hue)) {
        cool.add(c);
      } else {
        warm.add(c);
      }
    }
    final out = <Color>[];
    var wi = 0, ci = 0, consecutiveCool = 0;
    while (wi < warm.length || ci < cool.length) {
      final canCool = ci < cool.length && consecutiveCool < 2;
      final preferCool =
          canCool &&
          (wi >= warm.length || (out.isNotEmpty && consecutiveCool == 0));
      if (preferCool) {
        out.add(cool[ci++]);
        consecutiveCool++;
      } else if (wi < warm.length) {
        out.add(warm[wi++]);
        consecutiveCool = 0;
      } else if (canCool) {
        out.add(cool[ci++]);
        consecutiveCool++;
      } else {
        break;
      }
    }
    return out;
  }

  static List<Color>? _hueSteppedCache;
  static int _hueSteppedCacheCount = -1;

  /// 自动补色列表：优先 [coursePresetColors]（已冷暖交错）；count>12 时再步进补齐。
  /// 过滤过灰（S<30%）或过暗/过亮；无连续 ≥3 个冷色。
  /// 显示自动色请用 [autoCoursePair] / [autoCoursePairForName]，勿再对 16 色号映射。
  static List<Color> hueSteppedColors(int count) {
    if (count <= 0) return const [];
    if (_hueSteppedCache != null &&
        _hueSteppedCacheCount == count &&
        _hueSteppedCache!.length >= count) {
      return _hueSteppedCache!.sublist(0, count);
    }
    // 预设本身已冷暖交错，直接作自动色底，避免再交错打乱与选色器一致的顺序。
    final out = <Color>[for (final c in coursePresetColors) c];
    if (out.length >= count) {
      _hueSteppedCache = out;
      _hueSteppedCacheCount = count;
      return out.sublist(0, count);
    }

    bool tooClose(Color c, double hue) {
      return out.any((o) {
        final dh = (HSVColor.fromColor(o).hue - hue).abs();
        final d = dh > 180 ? 360 - dh : dh;
        return d < 12;
      });
    }

    final warmExtra = <Color>[];
    final coolExtra = <Color>[];
    for (var step = 0; step < 72; step++) {
      final hue = (step * 5.0) % 360.0;
      for (final s in const [0.70, 0.55, 0.85]) {
        for (final v in const [0.92, 0.80, 0.70]) {
          if (s < 0.30) continue;
          final c = HSVColor.fromAHSV(1, hue, s, v).toColor();
          final lum = c.computeLuminance();
          if (lum < 0.18 || lum > 0.90) continue;
          if (tooClose(c, hue)) continue;
          if (isCoolHue(hue)) {
            coolExtra.add(c);
          } else {
            warmExtra.add(c);
          }
        }
      }
    }
    out.addAll(interleaveWarmCool([...warmExtra, ...coolExtra]));
    // 去重保序（步进候选可能与 seed 近似已滤，但同列表内仍可能重复引用）。
    final seen = <int>{};
    final unique = <Color>[];
    for (final c in out) {
      final key = c.toARGB32();
      if (seen.add(key)) unique.add(c);
      if (unique.length >= count) break;
    }
    // 若仍不足，放宽色相间距再扫一轮。
    if (unique.length < count) {
      for (var step = 0; step < 72 && unique.length < count; step++) {
        final hue = (step * 7.0 + 3.0) % 360.0;
        final c = HSVColor.fromAHSV(1, hue, 0.65, 0.88).toColor();
        final lum = c.computeLuminance();
        if (lum < 0.18 || lum > 0.90) continue;
        if (!seen.add(c.toARGB32())) continue;
        // 追加时仍遵守「无连续 3 冷」。
        final lastCool =
            unique.length >= 2 &&
            isCoolHue(HSVColor.fromColor(unique[unique.length - 1]).hue) &&
            isCoolHue(HSVColor.fromColor(unique[unique.length - 2]).hue);
        if (lastCool && isCoolHue(hue)) continue;
        unique.add(c);
      }
    }
    _hueSteppedCache = unique;
    _hueSteppedCacheCount = count;
    return unique.length > count ? unique.sublist(0, count) : unique;
  }

  /// 未自选 [userColors] 的课：按下标取「晴空清透」16 色对（与 [coursePair] 一致）。
  static CourseColorPair autoCoursePair(int index, {bool dark = false}) =>
      coursePair(index, scheme: CoursePaletteScheme.soft, dark: dark);

  /// 课名 → 自动色对：稳定哈希进 16 色（同名同色）。
  static CourseColorPair autoCoursePairForName(
    String name, {
    bool dark = false,
  }) => autoCoursePair(courseColorIndexForName(name), dark: dark);

  /// 用户自选颜色：浅色与深色均统一走实时换算（深色自动转为同色相暗底浅字）。
  static CourseColorPair userCoursePair(Color c, {bool dark = false}) =>
      pairFromLightColor(c, dark: dark);

  /// item 14「文字颜色」强制白字 / 黑字（明暗都一样）。
  static const Color forcedWhiteText = Color(0xFFFFFFFF);
  static const Color forcedBlackText = Color(0xFF1F2329);

  /// 课程格 / 考试格文字：自动用 [auto]（色板字色或深色规则），白字 / 黑字强制。
  static Color cellTextFor(Color auto, CellTextColorMode mode) =>
      switch (mode) {
        CellTextColorMode.auto => auto,
        CellTextColorMode.white => forcedWhiteText,
        CellTextColorMode.black => forcedBlackText,
      };

  /// 根据已混合的实际格子背景保证自动文字的对比度至少为 4.5，文字始终不透明。
  /// 已可读时保留原色，否则向对比度更高的黑或白调整，尽量保留原有色相。
  /// 强制黑字或白字的用户设置仍由 [cellTextFor] 在此计算之后应用。
  static Color readableCellText(
    Color background,
    Color preferred, {
    double minContrast = 4.5,
  }) {
    final bgLuminance = background.computeLuminance();
    double contrast(Color color) {
      final luminance = color.computeLuminance();
      return bgLuminance >= luminance
          ? (bgLuminance + 0.05) / (luminance + 0.05)
          : (luminance + 0.05) / (bgLuminance + 0.05);
    }

    final opaque = preferred.withValues(alpha: 1);
    if (contrast(opaque) >= minContrast) return opaque;
    const black = Color(0xFF000000);
    final target = contrast(black) >= contrast(forcedWhiteText)
        ? black
        : forcedWhiteText;
    var result = target;
    var lower = 0.0;
    var upper = 1.0;
    for (var i = 0; i < 12; i++) {
      final amount = (lower + upper) / 2;
      final candidate = Color.lerp(opaque, target, amount)!;
      if (contrast(candidate) >= minContrast) {
        upper = amount;
        result = candidate;
      } else {
        lower = amount;
      }
    }
    return result;
  }

  /// 考试格底色：浅色原样；深色往 #121316 混 25%（白字 [examText]）。
  /// 用户自选的考试色同样在显示时换算，不另存。
  static Color examCellBg(Color exam, {bool dark = false}) =>
      dark ? Color.lerp(exam, darkCellMixBase, darkExamMix)! : exam;

  /// 当前方案的 16 个 (底色, 文字色)。
  static List<CourseColorPair> get coursePalettePairs =>
      coursePalettes[currentScheme]!;

  /// 当前方案 16 色底色（A 柔和为浅底；文字色见 [coursePaletteText]）。
  static List<Color> get coursePalette =>
      List.unmodifiable([for (final p in coursePalettePairs) p.bg]);

  /// 当前方案 16 色文字色；课名、地点、冲突圆点、「N 门」等角标都用它，始终不透明。
  static List<Color> get coursePaletteText =>
      List.unmodifiable([for (final p in coursePalettePairs) p.fg]);

  /// 暗色模式课程色浅变体（字用 #121316）。
  static const List<Color> coursePaletteDark = [
    Color(0xFF7FA9F0),
    Color(0xFFF09A7D),
    Color(0xFF72C690),
    Color(0xFFB99BF2),
    Color(0xFFEBB15C),
    Color(0xFF5FC6CC),
    Color(0xFFEE8DB2),
    Color(0xFFA4B0C8),
    Color(0xFF8FA6EC),
    Color(0xFFCF9BE8),
    Color(0xFFA8C66A),
    Color(0xFFF2917F),
    Color(0xFF6CC7B7),
    Color(0xFFE3A574),
    Color(0xFF9AA4F0),
    Color(0xFFE88FB9),
  ];

  static const Color courseTextOnDarkPalette = Color(0xFF121316);

  /// 考试格默认底色（§14.3，白字对比度 5.6）；实际取设置 `examColor`。
  static const Color examDefault = Color(0xFFC62828);

  /// 考试格文字 / 「考试」胶囊（白）。
  static const Color examText = Color(0xFFFFFFFF);

  /// 设置「考试 → 颜色」与课程同一套 12 预设（spec-next-1020 item 3）。
  /// 默认考试色仍为 [examDefault]（不在 12 色内时预览/重置用）。
  static const List<Color> examColorOptions = coursePresetColors;

  /// 课名稳定哈希 → 0-based 色号（与 [Course.resolvedColorIndex] 一致）。
  static int colorIndexFor(String courseName) =>
      courseColorIndexForName(courseName);

  /// 课程底色（色号 → 当前方案底色）。
  static Color courseColor(
    int index, {
    bool dark = false,
    CoursePaletteScheme scheme = currentScheme,
  }) {
    if (dark) {
      if (index < 0) return coursePaletteDark[0];
      return coursePaletteDark[index % coursePaletteDark.length];
    }
    final list = pairsOf(scheme);
    if (index < 0) return list[0].bg;
    return list[index % list.length].bg;
  }

  /// 课程文字色（色号 → 当前方案文字色；暗色模式沿用 #121316）。
  /// 课名、地点、冲突圆点、「N 门」/单双周（及将来的「调」）角标都用它，不受底色不透明度影响。
  static Color courseTextColor(
    int index, {
    bool dark = false,
    CoursePaletteScheme scheme = currentScheme,
  }) {
    if (dark) return courseTextOnDarkPalette;
    final list = pairsOf(scheme);
    if (index < 0) return list[0].fg;
    return list[index % list.length].fg;
  }

  // ---- 字号（sp）----
  static const double displaySize = 20;
  static const FontWeight displayWeight = FontWeight.w600;
  static const double titleSize = 17;
  static const FontWeight titleWeight = FontWeight.w600;
  static const double bodySize = 14;
  static const FontWeight bodyWeight = FontWeight.w400;
  static const double cellSize = 12;

  /// 选择中等字重字体，可变字体进一步使用 450，保留适度加粗。
  static const FontWeight cellWeight = FontWeight.w500;
  static const List<FontVariation> cellFontVariations = [
    FontVariation.weight(450),
  ];
  static const double cellSubSize = 11;
  static const FontWeight cellSubWeight = FontWeight.w400;
  static const double captionSize = 12;
  static const FontWeight captionWeight = FontWeight.w400;
  static const double microSize = 10;
  static const FontWeight microWeight = FontWeight.w400;
  static const double badgeSize = 9;

  // ---- 间距与圆角（dp）----
  static const double pagePaddingH = 16;

  /// 仅用于 4×6 周课表小组件预览，不随应用卡片圆角变化。
  static const double cardRadius = 12;

  static const double cardPaddingH = 16;
  static const double cardPaddingV = 12;
  static const double listRowHeight = 52;
  static const double cellRadius = 4;
  static const double cellMargin = 1.5;

  /// 把逻辑像素对齐到物理像素，减轻半像素发虚。
  static double snapDevicePx(double logical, double dpr) {
    if (!(dpr > 0) || !logical.isFinite) return logical;
    return (logical * dpr).round() / dpr;
  }

  /// 分别对齐左右 / 上下边再求宽高，避免宽高单独取整后错位。
  static ({double left, double top, double width, double height})
  snapDeviceRect({
    required double left,
    required double top,
    required double width,
    required double height,
    required double dpr,
  }) {
    final l = snapDevicePx(left, dpr);
    final t = snapDevicePx(top, dpr);
    final r = snapDevicePx(left + width, dpr);
    final b = snapDevicePx(top + height, dpr);
    final w = r - l;
    final h = b - t;
    return (left: l, top: t, width: w > 0 ? w : 0, height: h > 0 ? h : 0);
  }

  /// 格内字号取整（逻辑 sp 整数），避免 10.8 这类半像素字号发虚。
  static double snapFontSp(double sp) {
    if (!sp.isFinite) return sp;
    return sp.roundToDouble();
  }

  /// 格内字号随用户设置和系统字号缩放，实际字号不小于 [minSize]。
  static double cellFontSize(
    double base,
    double factor,
    TextScaler scaler, {
    double minSize = 10,
  }) {
    final scale = scaler.scale(1);
    final sized = base * factor;
    if (scale <= 0) return snapFontSp(sized);
    final minUnscaled = (minSize / scale).ceilToDouble();
    final snapped = snapFontSp(sized);
    return snapped < minUnscaled ? minUnscaled : snapped;
  }

  /// 窄格以 [referenceText] 为一行的宽度锚点；足够宽时保持用户设置，不放大。
  /// 副文字按相同比例缩小，保留实际 [minSize] 下限。
  static ({double nameSize, double subSize}) cellTextSizesForWidth({
    required double maxWidth,
    required TextStyle nameStyle,
    double factor = 1,
    double nameBaseSize = cellSize,
    double subBaseSize = cellSubSize,
    double minSize = 10,
    String referenceText = '课课课',
    TextScaler textScaler = TextScaler.noScaling,
    TextDirection textDirection = TextDirection.ltr,
  }) {
    nameStyle = measurementStyle(nameStyle);
    if (!_cellFontCacheStarted) {
      _cellFontCacheStarted = true;
      PaintingBinding.instance.systemFonts.addListener(_cellFontSizes.clear);
    }
    final key = (
      maxWidth,
      nameStyle,
      factor,
      nameBaseSize,
      subBaseSize,
      minSize,
      referenceText,
      textScaler,
      textDirection,
    );
    final cached = _cellFontSizes.remove(key);
    if (cached != null) {
      _cellFontSizes[key] = cached;
      return cached;
    }
    final initialSize = cellFontSize(
      nameBaseSize,
      factor,
      textScaler,
      minSize: minSize,
    );
    var nameSize = initialSize;
    if (maxWidth.isFinite && maxWidth > 0) {
      final scale = textScaler.scale(1);
      final unit = scale > 0 ? 1 / scale : 1.0;
      final minimum = scale > 0 ? (minSize / scale).ceilToDouble() : minSize;
      for (var step = 0; ; step++) {
        final candidate = initialSize - step * unit;
        nameSize = snapFontSp(candidate < minimum ? minimum : candidate);
        final painter = TextPainter(
          text: TextSpan(
            text: referenceText,
            style: nameStyle.copyWith(fontSize: nameSize),
          ),
          textDirection: textDirection,
          textScaler: textScaler,
        )..layout();
        final fits = painter.width <= maxWidth + 0.01;
        painter.dispose();
        if (fits || nameSize <= minimum + 0.01) break;
      }
    }
    final sizes = (
      nameSize: nameSize,
      subSize: cellFontSize(
        subBaseSize,
        factor * nameSize / initialSize,
        textScaler,
        minSize: minSize,
      ),
    );
    // 课程与日程在同列使用相同字号，只保存有限的尺寸/样式组合。
    if (_cellFontSizes.length >= 128) {
      _cellFontSizes.remove(_cellFontSizes.keys.first);
    }
    _cellFontSizes[key] = sizes;
    return sizes;
  }

  static bool _cellFontCacheStarted = false;
  static final _cellFontSizes = <Object, ({double nameSize, double subSize})>{};

  /// 排版只依赖字体与行高，颜色/背景不影响度量，避免每个配色重复整形。
  static TextStyle measurementStyle(TextStyle style) => TextStyle(
    inherit: style.inherit,
    fontFamily: style.fontFamily,
    fontFamilyFallback: style.fontFamilyFallback,
    fontSize: style.fontSize,
    fontWeight: style.fontWeight,
    fontStyle: style.fontStyle,
    fontVariations: style.fontVariations,
    fontFeatures: style.fontFeatures,
    letterSpacing: style.letterSpacing,
    wordSpacing: style.wordSpacing,
    textBaseline: style.textBaseline,
    height: style.height,
    leadingDistribution: style.leadingDistribution,
    locale: style.locale,
  );

  static bool _textMetricsStarted = false;
  static final _textMetrics = <Object, ({double height, int lines})>{};

  /// 网格行高与格内排版共用纯文本度量，最多保留512个输入组合。
  static ({double height, int lines}) measureText(
    String text,
    TextStyle style, {
    required double maxWidth,
    required TextScaler scaler,
    required TextDirection direction,
    int? maxLines,
  }) {
    if (!_textMetricsStarted) {
      _textMetricsStarted = true;
      PaintingBinding.instance.systemFonts.addListener(_textMetrics.clear);
    }
    final clean = measurementStyle(style);
    final key = (text, clean, maxWidth, scaler, direction, maxLines);
    final cached = _textMetrics.remove(key);
    if (cached != null) {
      _textMetrics[key] = cached;
      return cached;
    }
    final painter = TextPainter(
      text: TextSpan(text: text, style: clean),
      textScaler: scaler,
      textDirection: direction,
      maxLines: maxLines,
    )..layout(maxWidth: maxWidth);
    final result = (
      height: painter.height,
      lines: painter.computeLineMetrics().length,
    );
    painter.dispose();
    if (_textMetrics.length >= 512) {
      _textMetrics.remove(_textMetrics.keys.first);
    }
    _textMetrics[key] = result;
    return result;
  }

  static const double periodHeight = 64;
  static const double periodHeightMin = 52;
  static const double periodHeightMax = 90;
  static const double todayHeaderRadius = 6;
  static const double sheetTopRadius = 16;
  static const double appBarHeight = 56;

  /// 周视图表头高度（设计师 10/18：统一 48dp，点击热区 ≥48dp，EV40）。
  static const double weekHeaderHeight = 48;
  static const double periodColumnWidth = 34;
  static const double iconSize = 24;
  static const double iconTapSize = 48;
  static const double syncBarHeight = 32;
  static const double conflictDotSize = 6;

  /// 单日修改圆点（第 1 条）。
  static const double dateEditDotSize = 4;

  /// AS-1：自动同步失败时顶栏同步图标右上角的小圆点（6dp，#C62828）。
  static const Color syncErrorDot = Color(0xFFC62828);
  static const double syncErrorDotSize = 6;

  /// 设置「教务账号」行登录已过期时的「已过期」字色（同 [syncErrorDot]）。
  static const Color sessionExpiredText = syncErrorDot;
  static const int defaultNodesPerDay = 11;
  static const int maxNodesPerDay = 20;
  static const int defaultMaxWeeks = 20;

  // ---- 文字样式 ----
  // [color] 省略时退化成浅色基准值；深色下请显式传
  // `TimetableTheme.colorsOf(context)` 里的对应色。

  static TextStyle displayStyle({Color? color}) => TextStyle(
    fontSize: displaySize,
    fontWeight: displayWeight,
    color: color ?? titleText,
    height: 1.2,
  );

  static TextStyle titleStyle({Color? color}) => TextStyle(
    fontSize: titleSize,
    fontWeight: titleWeight,
    color: color ?? titleText,
  );

  static TextStyle bodyStyle({Color? color}) => TextStyle(
    fontSize: bodySize,
    fontWeight: bodyWeight,
    color: color ?? labelText,
  );

  /// 设置项选中文字：浅色主题适当压深品牌色，确保在浅蓝底上可读。
  static Color settingsAccentText(BuildContext context) {
    final colors = colorsOf(context);
    return colors.isDark
        ? colors.accent
        : Color.lerp(colors.accent, colors.titleText, 0.35)!;
  }

  static TextStyle cellStyle({Color? color}) => TextStyle(
    fontSize: cellSize,
    fontWeight: cellWeight,
    fontVariations: cellFontVariations,
    color: color ?? titleText,
    // 1.1：中文上下笔画不被切；再低会裁切（设计定稿）。
    height: 1.1,
  );

  static TextStyle cellSubStyle({Color? color}) => TextStyle(
    fontSize: cellSubSize,
    fontWeight: cellSubWeight,
    color: color ?? labelText,
    height: 1.1,
  );

  /// 课程与日程地点：沿用副文字字号，与课程名使用相同字重。
  static TextStyle cellLocationStyle({Color? color}) =>
      cellSubStyle(color: color)
          .copyWith(fontWeight: cellWeight, fontVariations: cellFontVariations);

  /// 胶囊实际尺寸，包含内边距与描边，按当前宽度和系统字号测量。
  static Size cellBadgeSize(
    BuildContext context,
    String text, {
    required double maxWidth,
    double fontSize = badgeSize,
    double paddingH = 5,
    double minimumHeight = 0,
  }) {
    return measureCellBadgeSize(
      text,
      baseStyle: DefaultTextStyle.of(context).style,
      textScaler: MediaQuery.textScalerOf(context),
      textDirection: Directionality.of(context),
      maxWidth: maxWidth,
      fontSize: fontSize,
      paddingH: paddingH,
      minimumHeight: minimumHeight,
    );
  }

  static const int _badgeSizeCacheCapacity = 128;
  static bool _badgeSizeCacheStarted = false;
  static final _badgeSizeCache = <Object, Size>{};

  /// 按显式文字环境测量胶囊，供格子渲染与整周首选高度测算共用（带 128 条有界 LRU 缓存）。
  static Size measureCellBadgeSize(
    String text, {
    required TextStyle baseStyle,
    required TextScaler textScaler,
    required TextDirection textDirection,
    required double maxWidth,
    double fontSize = badgeSize,
    double paddingH = 5,
    double minimumHeight = 0,
  }) {
    if (!_badgeSizeCacheStarted) {
      _badgeSizeCacheStarted = true;
      PaintingBinding.instance.systemFonts.addListener(_badgeSizeCache.clear);
    }
    final clean = measurementStyle(baseStyle.copyWith(fontSize: fontSize));
    final key = (
      text,
      clean,
      textScaler,
      textDirection,
      maxWidth,
      paddingH,
      minimumHeight,
    );
    final cached = _badgeSizeCache.remove(key);
    if (cached != null) {
      _badgeSizeCache[key] = cached;
      return cached;
    }
    final textWidth = maxWidth - paddingH * 2 - 2;
    final painter = TextPainter(
      text: TextSpan(text: text, style: clean),
      textDirection: textDirection,
      textScaler: textScaler,
    )..layout(maxWidth: textWidth > 0 ? textWidth : 1);
    final width = painter.width + paddingH * 2 + 2;
    final height = painter.height + 2;
    painter.dispose();
    final result = Size(width, height < minimumHeight ? minimumHeight : height);
    if (_badgeSizeCache.length >= _badgeSizeCacheCapacity) {
      _badgeSizeCache.remove(_badgeSizeCache.keys.first);
    }
    _badgeSizeCache[key] = result;
    return result;
  }

  static TextStyle captionStyle({Color? color}) => TextStyle(
    fontSize: captionSize,
    fontWeight: captionWeight,
    color: color ?? labelText,
  );

  static TextStyle microStyle({Color? color}) => TextStyle(
    fontSize: microSize,
    fontWeight: microWeight,
    color: color ?? hint,
  );
}

/// 一个色号的 (底色, 文字色)。不透明度（以后的设置项）只作用于 [bg]，[fg] 始终不透明。
@immutable
class CourseColorPair {
  const CourseColorPair(this.bg, this.fg);

  final Color bg;
  final Color fg;
}

/// 课表页与预览通用的背景/前景色及单元格叠加规格。
@immutable
class TimetableBackgroundSpec {
  const TimetableBackgroundSpec({
    required this.hasCustomBackground,
    required this.topColor,
    required this.bottomColor,
    required this.representativeBg,
    required this.isDarkSurface,
    required this.topIsDark,
    required this.useWakeupStyle,
    required this.useTrueAlpha,
    required this.showGridLines,
    required this.effectiveOpacity,
    required this.titleText,
    required this.labelText,
    required this.hint,
    required this.divider,
    required this.todayWeekdayText,
    required this.todayBadgeBg,
    required this.todayBadgeText,
    required this.nonTodayHeaderAlpha,
    required this.periodTimeAlpha,
    this.cellBorderColor,
    this.cellBorderWidth = 0,
  });

  final bool hasCustomBackground;
  final Color topColor;
  final Color? bottomColor;
  final Color representativeBg;
  final bool isDarkSurface;
  final bool topIsDark;
  final bool useWakeupStyle;
  final bool useTrueAlpha;
  final bool showGridLines;
  final int effectiveOpacity;
  final Color titleText;
  final Color labelText;
  final Color hint;
  final Color divider;
  final Color todayWeekdayText;
  final Color todayBadgeBg;
  final Color todayBadgeText;
  final double nonTodayHeaderAlpha;
  final double periodTimeAlpha;
  final Color? cellBorderColor;
  final double cellBorderWidth;

  bool get hasGradient => bottomColor != null;

  BoxDecoration get backgroundDecoration => bottomColor != null
      ? BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [topColor, bottomColor!],
          ),
        )
      : BoxDecoration(color: topColor);

  /// 状态栏和导航栏都压在课表背景上，图标深浅分别按背景顶部和底部颜色判断。
  SystemUiOverlayStyle get systemBarStyle {
    final bottom = bottomColor ?? topColor;
    final bottomIsDark = bottom.computeLuminance() < 0.35;
    return AppSystemBars.overlayStyle(
      topBrightness: topIsDark ? Brightness.dark : Brightness.light,
      bottomBrightness: bottomIsDark ? Brightness.dark : Brightness.light,
      bottomColor: bottom,
    );
  }

  /// 解析当前课程/日程格的背景底色：真半透明叠加或传统不透明混合。
  Color resolveCellBg(Color baseBg, {double alphaScale = 1.0}) {
    final alpha = (effectiveOpacity / 100.0 * alphaScale).clamp(0.0, 1.0);
    if (useTrueAlpha) return baseBg.withValues(alpha: alpha);
    final mixed = TimetableTheme.blendCellBg(
      baseBg,
      effectiveOpacity,
      dark: isDarkSurface,
    );
    return alphaScale < 1.0 ? mixed.withValues(alpha: alphaScale) : mixed;
  }

  /// 解析当前课程/日程格的文字颜色（WakeUp 保留白字，其余确保对比度）。
  Color resolveCellFg(
    Color baseBg,
    Color defaultFg,
    CellTextColorMode mode, {
    double alphaScale = 1.0,
  }) {
    final Color base;
    if (mode != CellTextColorMode.auto) {
      base = TimetableTheme.cellTextFor(defaultFg, mode);
    } else if (useWakeupStyle) {
      base = TimetableTheme.forcedWhiteText;
    } else if (useTrueAlpha) {
      final composited = Color.alphaBlend(
        baseBg.withValues(alpha: effectiveOpacity / 100.0),
        representativeBg,
      );
      base = TimetableTheme.readableCellText(composited, defaultFg);
    } else {
      final mixed = TimetableTheme.blendCellBg(
        baseBg,
        effectiveOpacity,
        dark: isDarkSurface,
      );
      base = TimetableTheme.readableCellText(mixed, defaultFg);
    }
    return alphaScale < 1.0
        ? base.withValues(alpha: alphaScale.clamp(0.0, 1.0))
        : base;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TimetableBackgroundSpec &&
          hasCustomBackground == other.hasCustomBackground &&
          topColor == other.topColor &&
          bottomColor == other.bottomColor &&
          isDarkSurface == other.isDarkSurface &&
          useWakeupStyle == other.useWakeupStyle &&
          useTrueAlpha == other.useTrueAlpha &&
          showGridLines == other.showGridLines &&
          effectiveOpacity == other.effectiveOpacity &&
          cellBorderColor == other.cellBorderColor &&
          cellBorderWidth == other.cellBorderWidth;

  @override
  int get hashCode => Object.hash(
    hasCustomBackground,
    topColor,
    bottomColor,
    isDarkSurface,
    useWakeupStyle,
    useTrueAlpha,
    showGridLines,
    effectiveOpacity,
    cellBorderColor,
    cellBorderWidth,
  );
}

/// 向子孙组件（顶栏、周网格、课程格、日程格）提供已解析的课表背景与前景色配置。
class TimetableBackgroundScope extends InheritedWidget {
  const TimetableBackgroundScope({
    super.key,
    required this.spec,
    required super.child,
  });

  final TimetableBackgroundSpec spec;

  static TimetableBackgroundSpec? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<TimetableBackgroundScope>()
      ?.spec;

  @override
  bool updateShouldNotify(TimetableBackgroundScope oldWidget) =>
      oldWidget.spec != spec;
}

/// 课表 chrome（页面底色、表头、文字、分隔线、非本周格）的一套配色。
///
/// 用 `TimetableTheme.colorsOf(context)` 取当前主题的那一套，调用方不要再写
/// `isDark ? xxxDark : xxx`。课程格的配色不在这里（见 [TimetableTheme.courseColor]）。
@immutable
class TimetableColors {
  const TimetableColors({
    required this.brightness,
    required this.pageBg,
    required this.surface,
    required this.titleText,
    required this.labelText,
    required this.hint,
    required this.divider,
    required this.chevron,
    required this.chipBg,
    required this.accent,
    required this.accentSoft,
    required this.offWeekBg,
    required this.offWeekBorder,
    required this.offWeekText,
    required this.warning,
    required this.danger,
    required this.changeAddedBg,
    required this.changeAddedFg,
    required this.changeRemovedBg,
    required this.changeRemovedFg,
    required this.changeTimeBg,
    required this.changeTimeFg,
    required this.changeLocationBg,
    required this.changeLocationFg,
    required this.changeTeacherBg,
    required this.changeTeacherFg,
    required this.changeRetakeBg,
    required this.changeRetakeFg,
  });

  /// 这套配色对应的明暗。
  final Brightness brightness;

  /// 页面底色。
  final Color pageBg;

  /// 卡片 / 弹层 / 表单的面色。
  final Color surface;

  /// 主文字。
  final Color titleText;

  /// 次级文字。
  final Color labelText;

  /// 占位、辅助说明文字。
  final Color hint;

  /// 分隔线、描边。
  final Color divider;

  /// 列表行右侧箭头，比 [hint] 更淡。
  final Color chevron;

  /// 未选中的筹码（周次 FilterChip）底色。
  final Color chipBg;

  /// 品牌强调色。
  final Color accent;

  /// 今天表头底色（[accent] 的低不透明度变体）。
  final Color accentSoft;

  /// 非本周格底色（§13.8）。
  final Color offWeekBg;

  /// 非本周格描边（§13.8）。
  final Color offWeekBorder;

  /// 非本周格文字与「非本周」胶囊（§13.8）。
  final Color offWeekText;

  /// 语义色：待同步 / 提醒。
  final Color warning;

  /// 语义色：失败 / 删除。
  final Color danger;

  /// 变动类型胶囊：新增。
  final Color changeAddedBg;
  final Color changeAddedFg;

  /// 变动类型胶囊：删除。
  final Color changeRemovedBg;
  final Color changeRemovedFg;

  /// 变动类型胶囊：时间变动。
  final Color changeTimeBg;
  final Color changeTimeFg;

  /// 变动类型胶囊：地点变动。
  final Color changeLocationBg;
  final Color changeLocationFg;

  /// 变动类型胶囊：教师变动。
  final Color changeTeacherBg;
  final Color changeTeacherFg;

  /// 变动类型胶囊：调课标记变动。
  final Color changeRetakeBg;
  final Color changeRetakeFg;

  /// 是否为深色模式。
  bool get isDark => brightness == Brightness.dark;

  /// 浅色（设计稿基准）。
  static final light = TimetableColors(
    brightness: Brightness.light,
    pageBg: TimetableTheme.pageBg,
    surface: TimetableTheme.surface,
    titleText: TimetableTheme.titleText,
    labelText: TimetableTheme.labelText,
    hint: TimetableTheme.hint,
    divider: TimetableTheme.divider,
    chevron: TimetableTheme.chevron,
    chipBg: TimetableTheme.chipBg,
    accent: TimetableTheme.accent,
    accentSoft: TimetableTheme.accentSoft,
    offWeekBg: TimetableTheme.offWeekBg,
    offWeekBorder: TimetableTheme.offWeekBorder,
    offWeekText: TimetableTheme.offWeekText,
    warning: TimetableTheme.warning,
    danger: TimetableTheme.danger,
    changeAddedBg: TimetableTheme.changeAddedBg,
    changeAddedFg: TimetableTheme.changeAddedFg,
    changeRemovedBg: TimetableTheme.changeRemovedBg,
    changeRemovedFg: TimetableTheme.changeRemovedFg,
    changeTimeBg: TimetableTheme.changeTimeBg,
    changeTimeFg: TimetableTheme.changeTimeFg,
    changeLocationBg: TimetableTheme.changeLocationBg,
    changeLocationFg: TimetableTheme.changeLocationFg,
    changeTeacherBg: TimetableTheme.changeTeacherBg,
    changeTeacherFg: TimetableTheme.changeTeacherFg,
    changeRetakeBg: TimetableTheme.changeRetakeBg,
    changeRetakeFg: TimetableTheme.changeRetakeFg,
  );

  /// 深色。
  static final dark = TimetableColors(
    brightness: Brightness.dark,
    pageBg: TimetableTheme.pageBgDark,
    surface: TimetableTheme.surfaceDark,
    titleText: TimetableTheme.titleTextDark,
    labelText: TimetableTheme.labelTextDark,
    hint: TimetableTheme.hintDark,
    divider: TimetableTheme.dividerDark,
    chevron: TimetableTheme.chevronDark,
    chipBg: TimetableTheme.chipBgDark,
    accent: TimetableTheme.accentDark,
    accentSoft: TimetableTheme.accentSoftDark,
    offWeekBg: TimetableTheme.offWeekBgDark,
    offWeekBorder: TimetableTheme.offWeekBorderDark,
    offWeekText: TimetableTheme.offWeekTextDark,
    warning: TimetableTheme.warningDark,
    danger: TimetableTheme.dangerDark,
    changeAddedBg: TimetableTheme.changeAddedBgDark,
    changeAddedFg: TimetableTheme.changeAddedFgDark,
    changeRemovedBg: TimetableTheme.changeRemovedBgDark,
    changeRemovedFg: TimetableTheme.changeRemovedFgDark,
    changeTimeBg: TimetableTheme.changeTimeBgDark,
    changeTimeFg: TimetableTheme.changeTimeFgDark,
    changeLocationBg: TimetableTheme.changeLocationBgDark,
    changeLocationFg: TimetableTheme.changeLocationFgDark,
    changeTeacherBg: TimetableTheme.changeTeacherBgDark,
    changeTeacherFg: TimetableTheme.changeTeacherFgDark,
    changeRetakeBg: TimetableTheme.changeRetakeBgDark,
    changeRetakeFg: TimetableTheme.changeRetakeFgDark,
  );
}
