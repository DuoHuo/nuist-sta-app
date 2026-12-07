// 课程配色分配、预设色卡、自定义色卡编解码与学期冲突判定（纯函数，不依赖 Flutter）。
//
// 底层只保存浅色底色色卡；深浅色文字色与深色模式底色均在 UI 层实时计算。
// 默认优先保证所有可见课程颜色互不重复（先保证同周不同色，再保证全学期不同色，
// 超出色卡容量时再兜底避开相邻与近似色对）。用户手动选的 colorIndex 与 userColors
// 固定不动，并作为其他自动课的占用参考色。

import 'dart:convert';
import 'dart:math' as math;

import 'timetable_models.dart';

/// 自定义色卡允许的最少 / 最多槽位数。
const int kMinCustomPaletteSize = 4;
const int kMaxCustomPaletteSize = 24;

/// 分享口令前缀（离线自包含，无需后端）。
const String kPaletteSharePrefix = 'NUIST-PALETTE:v1:';

/// 默认内置配色方案 ID（对应晴空清透，兼容旧配置 'A'）。
const String kDefaultCoursePaletteId = 'A';

/// WakeUp 风格预设 ID（同时用于导出至 WakeUp 时强制替换色卡）。
const String kWakeupCoursePaletteId = 'wakeup';

/// 极简微色预设 ID（Notion / Apple Calendar 风格）。
const String kMinimalCoursePaletteId = 'minimal';

/// 色觉友好预设 ID（基于 Paul Tol / Okabe-Ito 思路柔和化）。
const String kCvdCoursePaletteId = 'cvd';

/// 自定义色卡 ID 前缀。
const String kCustomPaletteIdPrefix = 'custom:';

/// 内置课程配色方案枚举。
enum CoursePaletteScheme {
  /// A 晴空清透（默认，16 色）。
  soft,

  /// WakeUp 经典（9 色）。
  wakeup,

  /// 极简微色（12 色）。
  minimal,

  /// 色觉友好（12 色）。
  cvd,
}

/// 晴空清透 16 色浅色底色 ARGB。
const List<int> kSoftPaletteColors = [
  0xFFDCEBFF, // 0 晴空蓝
  0xFFFFE4D6, // 1 珊瑚橙
  0xFFD7F5E6, // 2 薄荷绿
  0xFFECE3FF, // 3 薰衣紫
  0xFFFFF0C7, // 4 蜜柚黄
  0xFFD4F2FA, // 5 冰川青
  0xFFFFE0EC, // 6 蔷薇粉
  0xFFE9F7CC, // 7 青柠绿
  0xFFE0E4FF, // 8 矢车菊
  0xFFFFEBD4, // 9 蜜桃杏
  0xFFD1F2EE, // 10 翡翠青
  0xFFF7E3FC, // 11 丁香紫
  0xFFFFDEDE, // 12 莓果红
  0xFFE2F2DB, // 13 森林绿
  0xFFE3EBF2, // 14 雾霾蓝
  0xFFF5E8D7, // 15 焦糖沙
];

/// WakeUp 课程表经典 9 色色表（半透明高饱和配白字，对齐 WakeUp 6.1.70 默认方案）。
const List<int> kWakeupPaletteColors = [
  0xFFFF1744, // 0 绯红
  0xFFFA6278, // 1 桃粉
  0xFF2979FF, // 2 钴蓝
  0xFF1DE9B6, // 3 翠青
  0xFFA375FF, // 4 薰紫
  0xFFFF9100, // 5 亮橙
  0xFFFF3D00, // 6 朱橙
  0xFF2196F3, // 7 天蓝
  0xFF005CAF, // 8 深靛蓝
];

/// WakeUp 经典浅色渐变背景顶色 / 底色（对齐 `main_gradient_background.xml`）。
const int kWakeupLightBgTopColor = 0xFFE8E8F4;
const int kWakeupLightBgBottomColor = 0xFFBECEE5;

/// WakeUp 经典深色背景（对齐 `ScheduleDarkStyle`）。
const int kWakeupDarkBgColor = 0xFF1C1E24;

/// WakeUp 经典默认格不透明度（%）。
///
/// APK `ScheduleStyleConfig` 源码初始值为 50，实机常见配置（含用户对比图）下本周格子约为
/// 85% 叠底、非本周保持 50% 淡化，兼顾渐变透过感与色彩饱和度。
const int kWakeupDefaultCellOpacity = 85;

/// WakeUp 经典格半透明白描边（`#80FFFFFF`）。
const int kWakeupCellStrokeColor = 0x80FFFFFF;

/// 极简微色 12 色（参考 Notion / Apple Calendar 低饱和微着色风格）。
const List<int> kMinimalPaletteColors = [
  0xFFE7F3F8, // 0 雾蓝
  0xFFFAEBDD, // 1 暖杏
  0xFFEDF3EC, // 2 苔绿
  0xFFF6F3F9, // 3 淡紫
  0xFFFBF3DB, // 4 奶油黄
  0xFFE6F4F1, // 5 青灰
  0xFFFAF1F5, // 6 浅樱
  0xFFF1F4E6, // 7 芽绿
  0xFFEEF0FA, // 8 淡靛
  0xFFFDEBEB, // 9 浅绯
  0xFFF4EEEE, // 10 浅咖
  0xFFEAECEF, // 11 浅岩灰
];

/// 色觉友好 12 色（基于 Paul Tol / Okabe-Ito 思路，在色相与明度双重维度拉开区分度）。
const List<int> kCvdPaletteColors = [
  0xFFCCE5FF, // 0 天蓝
  0xFFFFDFB0, // 1 琥珀橙
  0xFFC2EBDD, // 2 蓝绿
  0xFFE2D4F8, // 3 淡紫
  0xFFFFF2B8, // 4 明黄
  0xFFB3E5FC, // 5 冰蓝
  0xFFF8CCE0, // 6 洋红粉
  0xFFD9E8C4, // 7 橄榄浅绿
  0xFFD0D9F5, // 8 靛青
  0xFFFFCDB8, // 9 朱橙
  0xFFC6E6E8, // 10 青瓷
  0xFFE8E1D5, // 11 暖沙
];

/// 统一的课表色卡定义（内置预设与用户自定义色卡共用；底层只存浅色底色 ARGB）。
class CoursePaletteDefinition {
  const CoursePaletteDefinition({
    required this.id,
    required this.name,
    required this.colors,
    this.isBuiltin = false,
    this.description = '',
    this.backgroundColor,
    this.backgroundGradientEndColor,
    this.darkBackgroundColor,
    this.defaultCellOpacity,
    this.useWakeupStyle = false,
  });

  final String id;
  final String name;

  /// 浅色底色 ARGB 列表（不透明 `0xFFRRGGBB`，长度 4..24）。
  final List<int> colors;

  final bool isBuiltin;
  final String description;

  /// 随色卡打包的浅色课表背景（可选；若设置 [backgroundGradientEndColor] 则作渐变顶色）。
  final int? backgroundColor;

  /// 随色卡打包的浅色渐变底色（可选）。
  final int? backgroundGradientEndColor;

  /// 随色卡打包的深色模式专属背景（可选；为空但 [backgroundColor] 非空时自动压暗）。
  final int? darkBackgroundColor;

  /// 切换此色卡时的推荐不透明度（可选，如 WakeUp 为 50）。
  final int? defaultCellOpacity;

  /// 是否使用 WakeUp 渲染方案（真半透明叠加、白字、半透明白描边及日期胶囊标头）。
  final bool useWakeupStyle;

  int get length => colors.length;

  /// 按槽位安全取浅色底色 ARGB。
  int argbAt(int index) {
    if (colors.isEmpty) return kSoftPaletteColors[0];
    final safe = index < 0 ? 0 : index % colors.length;
    return colors[safe] | 0xFF000000;
  }

  CoursePaletteDefinition copyWith({
    String? id,
    String? name,
    List<int>? colors,
    bool? isBuiltin,
    String? description,
    int? backgroundColor,
    bool clearBackgroundColor = false,
    int? backgroundGradientEndColor,
    int? darkBackgroundColor,
    int? defaultCellOpacity,
    bool? useWakeupStyle,
  }) => CoursePaletteDefinition(
    id: id ?? this.id,
    name: name ?? this.name,
    colors: colors ?? this.colors,
    isBuiltin: isBuiltin ?? this.isBuiltin,
    description: description ?? this.description,
    backgroundColor: clearBackgroundColor
        ? null
        : (backgroundColor ?? this.backgroundColor),
    backgroundGradientEndColor: clearBackgroundColor
        ? null
        : (backgroundGradientEndColor ?? this.backgroundGradientEndColor),
    darkBackgroundColor: clearBackgroundColor
        ? null
        : (darkBackgroundColor ?? this.darkBackgroundColor),
    defaultCellOpacity: defaultCellOpacity ?? this.defaultCellOpacity,
    useWakeupStyle: useWakeupStyle ?? this.useWakeupStyle,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'colors': [
      for (final c in colors)
        '#${(c & 0xFFFFFF).toRadixString(16).toUpperCase().padLeft(6, '0')}',
    ],
    if (backgroundColor != null)
      'backgroundColor':
          '#${(backgroundColor! & 0xFFFFFF).toRadixString(16).toUpperCase().padLeft(6, '0')}',
    if (backgroundGradientEndColor != null)
      'backgroundGradientEndColor':
          '#${(backgroundGradientEndColor! & 0xFFFFFF).toRadixString(16).toUpperCase().padLeft(6, '0')}',
    if (darkBackgroundColor != null)
      'darkBackgroundColor':
          '#${(darkBackgroundColor! & 0xFFFFFF).toRadixString(16).toUpperCase().padLeft(6, '0')}',
  };

  static CoursePaletteDefinition? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString().trim() ?? '';
    final name = raw['name']?.toString().trim() ?? '';
    final rawColors = raw['colors'];
    if (id.isEmpty || name.isEmpty || rawColors is! List) return null;
    final parsed = <int>[];
    for (final item in rawColors) {
      final argb = _parseSingleColorValue(item);
      if (argb != null) parsed.add(argb);
    }
    if (parsed.length < kMinCustomPaletteSize ||
        parsed.length > kMaxCustomPaletteSize) {
      return null;
    }
    return CoursePaletteDefinition(
      id: id,
      name: name,
      colors: List.unmodifiable(parsed),
      isBuiltin: false,
      backgroundColor: _parseSingleColorValue(raw['backgroundColor']),
      backgroundGradientEndColor: _parseSingleColorValue(
        raw['backgroundGradientEndColor'],
      ),
      darkBackgroundColor: _parseSingleColorValue(raw['darkBackgroundColor']),
    );
  }
}

/// 内置色卡预设清单（按设置页展示顺序排列）。
const List<CoursePaletteDefinition> kBuiltinCoursePalettes = [
  CoursePaletteDefinition(
    id: kDefaultCoursePaletteId,
    name: '晴空清透',
    colors: kSoftPaletteColors,
    isBuiltin: true,
    description: '默认 16 色 · 柔和浅底配同色系深字',
  ),
  CoursePaletteDefinition(
    id: kWakeupCoursePaletteId,
    name: 'WakeUp 经典',
    colors: kWakeupPaletteColors,
    isBuiltin: true,
    description: '9 色 · 浅蓝灰渐变底与半透明白边玻璃格',
    backgroundColor: kWakeupLightBgTopColor,
    backgroundGradientEndColor: kWakeupLightBgBottomColor,
    darkBackgroundColor: kWakeupDarkBgColor,
    defaultCellOpacity: kWakeupDefaultCellOpacity,
    useWakeupStyle: true,
  ),
  CoursePaletteDefinition(
    id: kMinimalCoursePaletteId,
    name: '极简微色',
    colors: kMinimalPaletteColors,
    isBuiltin: true,
    description: '12 色 · 低饱和微着色，适合长时间浏览',
  ),
  CoursePaletteDefinition(
    id: kCvdCoursePaletteId,
    name: '色觉友好',
    colors: kCvdPaletteColors,
    isBuiltin: true,
    description: '12 色 · 兼顾色相与明度，红绿色觉友好',
  ),
];

/// 默认内置色卡定义（晴空清透）。
CoursePaletteDefinition get kDefaultCoursePalette =>
    kBuiltinCoursePalettes.first;

/// WakeUp 风格内置色卡定义（导出至 WakeUp 固定使用）。
CoursePaletteDefinition get kWakeupCoursePalette => kBuiltinCoursePalettes[1];

/// 判断 [id] 是否为内置色卡 ID。
bool isBuiltinCoursePaletteId(String? id) {
  if (id == null) return false;
  for (final p in kBuiltinCoursePalettes) {
    if (p.id == id) return true;
  }
  return false;
}

/// 判断 [id] 是否为合法的色卡 ID（内置 ID 或 `custom:` 前缀）。
bool isValidCoursePaletteId(String? id) {
  if (id == null || id.isEmpty) return false;
  if (isBuiltinCoursePaletteId(id)) return true;
  return id.startsWith(kCustomPaletteIdPrefix) &&
      id.length > kCustomPaletteIdPrefix.length;
}

/// 按 ID 解析色卡：优先内置，其次 [customPalettes]，找不到则回退默认晴空清透。
CoursePaletteDefinition resolveCoursePalette(
  String? id, [
  List<CoursePaletteDefinition> customPalettes = const [],
]) {
  if (id != null && id.isNotEmpty) {
    for (final p in kBuiltinCoursePalettes) {
      if (p.id == id) return p;
    }
    for (final p in customPalettes) {
      if (p.id == id) return p;
    }
  }
  return kDefaultCoursePalette;
}

/// 设置里存的方案 ID → 内置方案枚举；已移除的 'B'/'C' 及未知值一律按默认 soft。
CoursePaletteScheme coursePaletteSchemeOf(String? key) => switch (key) {
  kWakeupCoursePaletteId || 'wakeup' => CoursePaletteScheme.wakeup,
  kMinimalCoursePaletteId || 'minimal' => CoursePaletteScheme.minimal,
  kCvdCoursePaletteId || 'cvd' => CoursePaletteScheme.cvd,
  _ => CoursePaletteScheme.soft,
};

/// 内置方案枚举 → 设置里存的方案 ID。
String coursePaletteSchemeKey(CoursePaletteScheme s) => switch (s) {
  CoursePaletteScheme.soft => kDefaultCoursePaletteId,
  CoursePaletteScheme.wakeup => kWakeupCoursePaletteId,
  CoursePaletteScheme.minimal => kMinimalCoursePaletteId,
  CoursePaletteScheme.cvd => kCvdCoursePaletteId,
};

/// 设置页显示名。
String coursePaletteSchemeLabel(CoursePaletteScheme s) => switch (s) {
  CoursePaletteScheme.soft => '晴空清透',
  CoursePaletteScheme.wakeup => 'WakeUp 经典',
  CoursePaletteScheme.minimal => '极简微色',
  CoursePaletteScheme.cvd => '色觉友好',
};

const CoursePaletteScheme kDefaultCoursePaletteScheme =
    CoursePaletteScheme.soft;

/// 各内置方案的浅色底色 ARGB，供纯 Dart 层将用户自选色映射到最近似色号。
const Map<CoursePaletteScheme, List<int>> kPaletteLightBgArgb = {
  CoursePaletteScheme.soft: kSoftPaletteColors,
  CoursePaletteScheme.wakeup: kWakeupPaletteColors,
  CoursePaletteScheme.minimal: kMinimalPaletteColors,
  CoursePaletteScheme.cvd: kCvdPaletteColors,
};

/// 将任意 ARGB 颜色映射到目标色卡下视觉最接近的 0-based 色号（加权 sRGB 距离）。
int nearestPaletteIndexForArgb(
  int argb, {
  CoursePaletteScheme scheme = kDefaultCoursePaletteScheme,
  List<int>? paletteColors,
}) {
  final list = (paletteColors != null && paletteColors.isNotEmpty)
      ? paletteColors
      : (kPaletteLightBgArgb[scheme] ?? kSoftPaletteColors);
  final r1 = (argb >> 16) & 0xFF;
  final g1 = (argb >> 8) & 0xFF;
  final b1 = argb & 0xFF;
  var best = 0;
  var bestDist = 1 << 30;
  for (var i = 0; i < list.length; i++) {
    final c = list[i];
    final dr = r1 - ((c >> 16) & 0xFF);
    final dg = g1 - ((c >> 8) & 0xFF);
    final db = b1 - (c & 0xFF);
    final dist = 2 * dr * dr + 4 * dg * dg + 3 * db * db;
    if (dist < bestDist) {
      bestDist = dist;
      best = i;
    }
  }
  return best;
}

/// 将导入课表的任意 ARGB 原色自动适配到目标色卡下最接近的 0-based 配色色号。
///
/// 若原色已是相近底色则优先按加权 sRGB 距离精确命中；
/// 对高饱和或深色原色（如 WakeUp 默认色板）按 HSL 色相与饱和度匹配同色系。
int adaptedPaletteIndexForArgb(
  int argb, {
  CoursePaletteScheme scheme = kDefaultCoursePaletteScheme,
  List<int>? paletteColors,
}) {
  final list = (paletteColors != null && paletteColors.isNotEmpty)
      ? paletteColors
      : (kPaletteLightBgArgb[scheme] ?? kSoftPaletteColors);
  final r1 = (argb >> 16) & 0xFF;
  final g1 = (argb >> 8) & 0xFF;
  final b1 = argb & 0xFF;

  var bestRgb = 0;
  var bestRgbDist = 1 << 30;
  for (var i = 0; i < list.length; i++) {
    final c = list[i];
    final dr = r1 - ((c >> 16) & 0xFF);
    final dg = g1 - ((c >> 8) & 0xFF);
    final db = b1 - (c & 0xFF);
    final dist = 2 * dr * dr + 4 * dg * dg + 3 * db * db;
    if (dist < bestRgbDist) {
      bestRgbDist = dist;
      bestRgb = i;
    }
  }
  if (bestRgbDist <= 4000) return bestRgb;

  final (h1, s1, l1) = _rgbToHsl(r1, g1, b1);
  if (s1 < 0.12) return bestRgb;

  var bestIdx = bestRgb;
  var bestScore = double.infinity;
  for (var i = 0; i < list.length; i++) {
    final c = list[i];
    final (h2, s2, l2) = _rgbToHsl((c >> 16) & 0xFF, (c >> 8) & 0xFF, c & 0xFF);
    final rawDiff = (h1 - h2).abs();
    final hueDiff = math.min(rawDiff, 360.0 - rawDiff);
    final satDiff = (s1 - s2).abs();
    final lightDiff = (l1 - l2).abs();
    final score = hueDiff * 1.5 + satDiff * 18.0 + lightDiff * 10.0;
    if (score < bestScore) {
      bestScore = score;
      bestIdx = i;
    }
  }
  return bestIdx;
}

(double, double, double) _rgbToHsl(int rInt, int gInt, int bInt) {
  final r = rInt / 255.0;
  final g = gInt / 255.0;
  final b = bInt / 255.0;
  final maxC = math.max(r, math.max(g, b));
  final minC = math.min(r, math.min(g, b));
  final l = (maxC + minC) / 2.0;
  final d = maxC - minC;
  if (d == 0) return (0.0, 0.0, l);
  final s = l > 0.5 ? d / (2.0 - maxC - minC) : d / (maxC + minC);
  double h;
  if (maxC == r) {
    h = (g - b) / d + (g < b ? 6.0 : 0.0);
  } else if (maxC == g) {
    h = (b - r) / d + 2.0;
  } else {
    h = (r - g) / d + 4.0;
  }
  return (h * 60.0, s, l);
}

int _hslToArgb(double hDeg, double s, double l) {
  final h = ((hDeg % 360.0) + 360.0) % 360.0;
  final sat = s.clamp(0.0, 1.0);
  final light = l.clamp(0.0, 1.0);
  final c = (1.0 - (2.0 * light - 1.0).abs()) * sat;
  final x = c * (1.0 - ((h / 60.0) % 2.0 - 1.0).abs());
  final m = light - c / 2.0;
  double r1, g1, b1;
  if (h < 60) {
    (r1, g1, b1) = (c, x, 0.0);
  } else if (h < 120) {
    (r1, g1, b1) = (x, c, 0.0);
  } else if (h < 180) {
    (r1, g1, b1) = (0.0, c, x);
  } else if (h < 240) {
    (r1, g1, b1) = (0.0, x, c);
  } else if (h < 300) {
    (r1, g1, b1) = (x, 0.0, c);
  } else {
    (r1, g1, b1) = (c, 0.0, x);
  }
  final r = ((r1 + m) * 255.0).round().clamp(0, 255);
  final g = ((g1 + m) * 255.0).round().clamp(0, 255);
  final b = ((b1 + m) * 255.0).round().clamp(0, 255);
  return 0xFF000000 | (r << 16) | (g << 8) | b;
}

/// 晴空清透 16 色近似色对（0-based 色号，按 CIE Lab 色相角相差 ≤ 23° 预计算）。
const List<(int, int)> _kSoftNearColorPairs = [
  (4, 15),
  (3, 8),
  (4, 9),
  (3, 11),
  (1, 9),
  (1, 12),
  (0, 8),
  (7, 13),
  (9, 15),
  (2, 10),
  (0, 14),
];

/// 按任意色卡动态计算近似色对（HSL 色相角差 ≤ 23° 且明度差较小；晴空清透直接复用预计算表）。
List<(int, int)> nearColorPairsForColors(List<int> colors) {
  if (identical(colors, kSoftPaletteColors)) return _kSoftNearColorPairs;
  final hsl = [
    for (final c in colors)
      _rgbToHsl((c >> 16) & 0xFF, (c >> 8) & 0xFF, c & 0xFF),
  ];
  final pairs = <(int, int)>[];
  for (var i = 0; i < hsl.length; i++) {
    for (var j = i + 1; j < hsl.length; j++) {
      final (h1, s1, l1) = hsl[i];
      final (h2, s2, l2) = hsl[j];
      final lightDiff = (l1 - l2).abs();
      if (s1 < 0.08 && s2 < 0.08) {
        if (lightDiff < 0.14) pairs.add((i, j));
        continue;
      }
      if (s1 < 0.08 || s2 < 0.08) continue;
      final rawDiff = (h1 - h2).abs();
      final hueDiff = math.min(rawDiff, 360.0 - rawDiff);
      if (hueDiff <= 23.0 && lightDiff < 0.25) {
        pairs.add((i, j));
      }
    }
  }
  return pairs;
}

/// 各内置方案的近似色对映射（供外部查询与测试使用）。
final Map<CoursePaletteScheme, List<(int, int)>> kNearColorPairs = {
  CoursePaletteScheme.soft: _kSoftNearColorPairs,
  CoursePaletteScheme.wakeup: nearColorPairsForColors(kWakeupPaletteColors),
  CoursePaletteScheme.minimal: nearColorPairsForColors(kMinimalPaletteColors),
  CoursePaletteScheme.cvd: nearColorPairsForColors(kCvdPaletteColors),
};

/// 两个 0-based 色号是否属于近似对（对称；同色号不算近似）。
bool colorsNear(
  int a,
  int b, {
  CoursePaletteScheme scheme = kDefaultCoursePaletteScheme,
  List<(int, int)>? nearPairs,
}) {
  if (a == b) return false;
  final pairs = nearPairs ?? kNearColorPairs[scheme] ?? const <(int, int)>[];
  for (final (x, y) in pairs) {
    if ((x == a && y == b) || (x == b && y == a)) return true;
  }
  return false;
}

/// 两个 0-based 色号是否“撞色”：相等，或在近似对表中。
bool colorsClash(
  int a,
  int b, {
  CoursePaletteScheme scheme = kDefaultCoursePaletteScheme,
  List<(int, int)>? nearPairs,
}) => a == b || colorsNear(a, b, scheme: scheme, nearPairs: nearPairs);

/// 两个周次位串是否有交集（等价于周掩码按位与非空）。
bool weeksIntersect(String a, String b) {
  final n = a.length < b.length ? a.length : b.length;
  for (var i = 0; i < n; i++) {
    if (a.codeUnitAt(i) == 0x31 && b.codeUnitAt(i) == 0x31) return true;
  }
  return false;
}

/// 两个时段是否“相邻”：同一天节次相接/重叠，或左右相邻两天节次有交集；
/// 且周次有交集。
bool slotsAdjacent(CourseSlot a, CourseSlot b) {
  if (!a.hasFixedTime || !b.hasFixedTime) return false;
  var spatial = false;
  if (a.day == b.day) {
    spatial = a.startNode <= b.endNode + 1 && b.startNode <= a.endNode + 1;
  } else if ((a.day - b.day).abs() == 1) {
    spatial = a.startNode <= b.endNode && b.startNode <= a.endNode;
  }
  return spatial && weeksIntersect(a.weeks, b.weeks);
}

/// 两个时段是否冲突：同星期 + 节次重叠 + 周次相交。
bool slotsConflict(CourseSlot a, CourseSlot b) =>
    a.hasFixedTime &&
    b.hasFixedTime &&
    a.day == b.day &&
    a.startNode <= b.endNode &&
    b.startNode <= a.endNode &&
    weeksIntersect(a.weeks, b.weeks);

/// 学期级冲突：[courses] 中与 [candidate] 任一时段冲突的课程（保持输入顺序）。
/// 跳过隐藏课程与 id 在 [excludeId] / [excludeIds] 中的课程（编辑自身时传入）。
List<Course> courseConflicts(
  Iterable<Course> courses,
  CourseSlot candidate, {
  String? excludeId,
  Set<String>? excludeIds,
}) => [
  for (final c in courses)
    if (!c.hidden &&
        (excludeId == null || c.id != excludeId) &&
        (excludeIds == null || !excludeIds.contains(c.id)) &&
        c.slots.any((s) => slotsConflict(s, candidate)))
      c,
];

int _gcd(int a, int b) {
  var x = a.abs();
  var y = b.abs();
  while (y != 0) {
    final t = x % y;
    x = y;
    y = t;
  }
  return x;
}

int _coprimeStep(int n) {
  if (n <= 2) return 1;
  for (final candidate in const [5, 7, 3, 2, 1]) {
    if (candidate < n && _gcd(candidate, n) == 1) return candidate;
  }
  return 1;
}

/// 全学期配色：key 为 [normalizeCourseName] 后的课名，value 为 0-based 色号。
///
/// 分配优先级（从高到低，保证所有可见课程尽量不同色且不撞近似色）：
/// 1. 相邻课程（[slotsAdjacent]）不同色号；
/// 2. 同周显示的课程（周次有交集）不同色号；
/// 3. 全学期所有可见课程尽量不重复使用同一色号（≤ 色卡数全员唯一）；
/// 4. 相邻课程尽量不为近似对；
/// 5. 同周课程尽量不为近似对（课程较少时拉开色相差距）。
///
/// [paletteColors] 非空时按该自定义色卡长度（4..24）分配，否则按 [scheme] 取内置色卡。
Map<String, int> assignCourseColors(
  List<Course> courses, {
  CoursePaletteScheme scheme = kDefaultCoursePaletteScheme,
  List<int>? paletteColors,
  Map<String, int> userColors = const {},
  List<Course> userOccupiedCourses = const [],
}) {
  final colors = (paletteColors != null && paletteColors.isNotEmpty)
      ? paletteColors
      : (kPaletteLightBgArgb[scheme] ?? kSoftPaletteColors);
  final paletteSize = colors.length;
  final nearPairs = paletteColors != null
      ? nearColorPairsForColors(colors)
      : (kNearColorPairs[scheme] ?? nearColorPairsForColors(colors));

  final visibleSlots = <String, List<CourseSlot>>{};
  final hiddenSlots = <String, List<CourseSlot>>{};
  final fixed = <String, int>{};

  for (final c in courses) {
    final key = normalizeCourseName(c.name);
    if (c.hidden) {
      (hiddenSlots[key] ??= []).addAll(c.slots);
    } else {
      (visibleSlots[key] ??= []).addAll(c.slots);
    }
    final ci = c.colorIndex;
    if (ci != null && ci >= 0) {
      fixed.putIfAbsent(key, () => ci % paletteSize);
    }
  }

  // 用户自选色课程：按最接近的色板槽位登记占用，不写入返回的 result。
  final occupiedSlots = <String, List<CourseSlot>>{};
  final occupiedColor = <String, int>{};
  void addOccupied(Course c, int argb) {
    if (c.hidden) return;
    final key = 'user:${normalizeCourseName(c.name)}#${c.id}';
    (occupiedSlots[key] ??= []).addAll(c.slots);
    occupiedColor[key] = nearestPaletteIndexForArgb(
      argb,
      scheme: scheme,
      paletteColors: colors,
    );
  }

  for (final c in userOccupiedCourses) {
    final argb = userColors[c.id];
    if (argb != null) addOccupied(c, argb);
  }
  for (final c in courses) {
    final argb = userColors[c.id];
    if (argb != null) addOccupied(c, argb);
  }

  final visibleNames = visibleSlots.keys.toList()..sort();
  final hiddenOnlyNames = [
    for (final k in hiddenSlots.keys)
      if (!visibleSlots.containsKey(k)) k,
  ]..sort();

  // 合并所有参与图关系判断的节点（可见课 + 仅隐藏课 + 用户自选色占位）。
  final allSlots = <String, List<CourseSlot>>{
    for (final n in hiddenOnlyNames) n: hiddenSlots[n]!,
    ...visibleSlots,
    ...occupiedSlots,
  };
  final allNodes = allSlots.keys.toList();

  final neighbours = <String, Set<String>>{for (final n in allNodes) n: {}};
  final sameWeekPeers = <String, Set<String>>{for (final n in allNodes) n: {}};

  for (var i = 0; i < allNodes.length; i++) {
    for (var j = i + 1; j < allNodes.length; j++) {
      final a = allNodes[i], b = allNodes[j];
      final saList = allSlots[a]!;
      final sbList = allSlots[b]!;
      var adj = false;
      var sameWeek = false;
      for (final sa in saList) {
        for (final sb in sbList) {
          if (!sameWeek && weeksIntersect(sa.weeks, sb.weeks)) {
            sameWeek = true;
          }
          if (!adj && slotsAdjacent(sa, sb)) {
            adj = true;
          }
          if (adj && sameWeek) break;
        }
        if (adj && sameWeek) break;
      }
      if (adj) {
        neighbours[a]!.add(b);
        neighbours[b]!.add(a);
      }
      if (sameWeek) {
        sameWeekPeers[a]!.add(b);
        sameWeekPeers[b]!.add(a);
      }
    }
  }

  final result = <String, int>{...fixed};
  final globalCounts = List<int>.filled(paletteSize, 0);
  for (final color in fixed.values) {
    globalCounts[color % paletteSize]++;
  }
  for (final color in occupiedColor.values) {
    globalCounts[color % paletteSize]++;
  }

  final step = _coprimeStep(paletteSize);
  int? colorOfNode(String node) => result[node] ?? occupiedColor[node];

  int pickColor(String name, {required bool countGlobal}) {
    final adjColors = [for (final n in neighbours[name]!) ?colorOfNode(n)];
    final weekColors = [for (final n in sameWeekPeers[name]!) ?colorOfNode(n)];

    (int, int, int, int, int) score(int c) {
      var adjSame = 0;
      var adjNear = 0;
      for (final u in adjColors) {
        if (u == c) {
          adjSame++;
        } else if (colorsNear(c, u, nearPairs: nearPairs)) {
          adjNear++;
        }
      }
      var weekSame = 0;
      var weekNear = 0;
      for (final u in weekColors) {
        if (u == c) {
          weekSame++;
        } else if (colorsNear(c, u, nearPairs: nearPairs)) {
          weekNear++;
        }
      }
      final global = countGlobal ? globalCounts[c] : 0;
      return (adjSame, weekSame, global, adjNear, weekNear);
    }

    bool better((int, int, int, int, int) a, (int, int, int, int, int) b) {
      if (a.$1 != b.$1) return a.$1 < b.$1;
      if (a.$2 != b.$2) return a.$2 < b.$2;
      if (a.$3 != b.$3) return a.$3 < b.$3;
      if (a.$4 != b.$4) return a.$4 < b.$4;
      return a.$5 < b.$5;
    }

    final start = courseColorIndexForName(name) % paletteSize;
    var best = start;
    var bestScore = score(start);
    for (var k = 1; k < paletteSize; k++) {
      final candidate = (start + k * step) % paletteSize;
      final s = score(candidate);
      if (better(s, bestScore)) {
        best = candidate;
        bestScore = s;
      }
    }
    return best;
  }

  for (final name in visibleNames) {
    if (result.containsKey(name)) continue;
    final chosen = pickColor(name, countGlobal: true);
    result[name] = chosen;
    globalCounts[chosen]++;
  }

  for (final name in hiddenOnlyNames) {
    if (result.containsKey(name)) continue;
    result[name] = pickColor(name, countGlobal: true);
  }

  return result;
}

// ---- 自定义色卡导入 / 导出编解码 ----

/// 自定义色卡文本/文件解析结果。
class PaletteImportResult {
  const PaletteImportResult({
    required this.colors,
    required this.source,
    this.name,
    this.backgroundColor,
  });

  final List<int> colors;

  /// 解析来源标识：`share_code` / `json` / `coolors` / `colorhunt` / `hex_text`。
  final String source;
  final String? name;

  /// 可选随色卡打包的浅色课表背景（ARGB）。
  final int? backgroundColor;
}

/// 自定义色卡编解码工具：支持分享口令、JSON、Coolors/ColorHunt 链接与纯 Hex 文本。
abstract final class CoursePaletteCodec {
  /// 编码为离线分享口令（`NUIST-PALETTE:v1:<base64url>`）。
  static String encodeShareCode(CoursePaletteDefinition palette) {
    final payload = <String, Object?>{
      'n': palette.name,
      'c': [
        for (final c in palette.colors)
          (c & 0xFFFFFF).toRadixString(16).toUpperCase().padLeft(6, '0'),
      ],
      if (palette.backgroundColor != null)
        'bg': (palette.backgroundColor! & 0xFFFFFF)
            .toRadixString(16)
            .toUpperCase()
            .padLeft(6, '0'),
    };
    final encoded = base64Url.encode(utf8.encode(jsonEncode(payload)));
    return '$kPaletteSharePrefix$encoded';
  }

  /// 编码为可读 JSON 文本（用于文件导出或剪贴板备份）。
  static String encodeJson(CoursePaletteDefinition palette) {
    final payload = <String, Object?>{
      'schemaVersion': 1,
      'name': palette.name,
      'colors': [
        for (final c in palette.colors)
          '#${(c & 0xFFFFFF).toRadixString(16).toUpperCase().padLeft(6, '0')}',
      ],
      if (palette.backgroundColor != null)
        'backgroundColor':
            '#${(palette.backgroundColor! & 0xFFFFFF).toRadixString(16).toUpperCase().padLeft(6, '0')}',
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  /// 解析用户粘贴或导入的文件文本；格式不合法或有效颜色不足 [kMinCustomPaletteSize] 时抛出 [FormatException]。
  static PaletteImportResult parseInput(String rawInput) {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('请输入色卡口令、JSON、配色链接或 Hex 色值列表');
    }

    // 1. 离线分享口令
    final prefixIdx = trimmed.indexOf(kPaletteSharePrefix);
    if (prefixIdx >= 0) {
      final token = trimmed
          .substring(prefixIdx + kPaletteSharePrefix.length)
          .split(RegExp(r'\s+'))
          .first;
      try {
        final padded = base64Url.normalize(token);
        final decoded = jsonDecode(utf8.decode(base64Url.decode(padded)));
        if (decoded is Map) {
          final name = decoded['n']?.toString().trim();
          final colors = _extractColorList(decoded['c']);
          if (colors.length >= kMinCustomPaletteSize) {
            return PaletteImportResult(
              name: (name != null && name.isNotEmpty) ? name : null,
              colors: _clampPaletteColors(colors),
              source: 'share_code',
              backgroundColor: _parseSingleColorValue(decoded['bg']),
            );
          }
        }
      } catch (_) {
        throw const FormatException('分享口令格式无效或已损坏');
      }
      throw const FormatException('分享口令中的有效颜色不足 4 个');
    }

    // 2. JSON 对象或数组
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is Map) {
          final name = decoded['name']?.toString().trim();
          final colors = _extractColorList(decoded['colors']);
          if (colors.length >= kMinCustomPaletteSize) {
            return PaletteImportResult(
              name: (name != null && name.isNotEmpty) ? name : null,
              colors: _clampPaletteColors(colors),
              source: 'json',
              backgroundColor: _parseSingleColorValue(
                decoded['backgroundColor'] ?? decoded['bg'],
              ),
            );
          }
          throw const FormatException('JSON 中的有效颜色不足 4 个');
        }
        if (decoded is List) {
          final colors = _extractColorList(decoded);
          if (colors.length >= kMinCustomPaletteSize) {
            return PaletteImportResult(
              colors: _clampPaletteColors(colors),
              source: 'json',
            );
          }
          throw const FormatException('JSON 列表中的有效颜色不足 4 个');
        }
      } on FormatException {
        rethrow;
      } catch (_) {
        // 继续尝试链接或纯文本 Hex 提取
      }
    }

    // 3. Coolors 链接：coolors.co/palette/ff4444-ffae4d-... 或 coolors.co/ff4444-...
    final coolorsMatch = RegExp(
      r'coolors\.co/(?:palette/)?([0-9a-fA-F]{6}(?:-[0-9a-fA-F]{6})+)',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (coolorsMatch != null) {
      final parts = coolorsMatch.group(1)!.split('-');
      final colors = _dedupeColors([
        for (final p in parts) ?_parseHexString(p),
      ]);
      if (colors.length >= kMinCustomPaletteSize) {
        return PaletteImportResult(
          name: 'Coolors 色卡',
          colors: _clampPaletteColors(colors),
          source: 'coolors',
        );
      }
    }

    // 4. ColorHunt 链接：colorhunt.co/palette/<24+位连续Hex>
    final huntMatch = RegExp(
      r'colorhunt\.co/palette/([0-9a-fA-F]{24,})',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (huntMatch != null) {
      final hex = huntMatch.group(1)!;
      final colors = <int>[];
      for (var i = 0; i + 6 <= hex.length; i += 6) {
        final c = _parseHexString(hex.substring(i, i + 6));
        if (c != null) colors.add(c);
      }
      final unique = _dedupeColors(colors);
      if (unique.length >= kMinCustomPaletteSize) {
        return PaletteImportResult(
          name: 'ColorHunt 色卡',
          colors: _clampPaletteColors(unique),
          source: 'colorhunt',
        );
      }
    }

    // 5. 纯 Hex 文本容错提取（支持 #RRGGBB、#AARRGGBB、0xFFRRGGBB、独立 6 位 Hex 与 #RGB）
    final matches = RegExp(
      r'(?:0x[0-9a-fA-F]{8}|#[0-9a-fA-F]{8}|#[0-9a-fA-F]{6}|#[0-9a-fA-F]{3}|\b[0-9a-fA-F]{6}\b)',
    ).allMatches(trimmed);
    final extracted = _dedupeColors([
      for (final m in matches) ?_parseHexString(m.group(0)!),
    ]);
    if (extracted.length < kMinCustomPaletteSize) {
      throw const FormatException('至少需要 4 个有效的十六进制颜色（如 #DCEBFF）');
    }
    return PaletteImportResult(
      colors: _clampPaletteColors(extracted),
      source: 'hex_text',
    );
  }

  /// 将较短的种子色卡（如 Coolors/ColorHunt 的 4–5 色）沿同一饱和度与明度带补齐至 [targetCount] 色。
  static List<int> expandPaletteColors(
    List<int> seedColors, {
    int targetCount = 12,
  }) {
    final target = targetCount.clamp(
      kMinCustomPaletteSize,
      kMaxCustomPaletteSize,
    );
    final unique = _dedupeColors(seedColors);
    if (unique.isEmpty) return List.of(kSoftPaletteColors.take(target));
    if (unique.length >= target) return unique.sublist(0, target);

    final out = List<int>.of(unique);
    final seedHsl = [
      for (final c in unique)
        _rgbToHsl((c >> 16) & 0xFF, (c >> 8) & 0xFF, c & 0xFF),
    ];
    final avgS =
        seedHsl.fold<double>(0, (sum, e) => sum + e.$2) / seedHsl.length;
    final avgL =
        seedHsl.fold<double>(0, (sum, e) => sum + e.$3) / seedHsl.length;
    final baseS = avgS.clamp(0.22, 0.85);
    final baseL = avgL.clamp(0.32, 0.91);

    // 黄金角步进在色相环上找与已有色相间隔最大的空位，保持与原色卡相近的明暗与饱和度风格。
    final existingHues = [for (final e in seedHsl) e.$1];
    var seedIdx = 0;
    var guard = 0;
    while (out.length < target && guard < 120) {
      guard++;
      final baseHue = existingHues[seedIdx % existingHues.length];
      final candidateHue = (baseHue + 137.508 * (guard)) % 360.0;
      final minHueDist = existingHues.fold<double>(360.0, (best, h) {
        final d = (h - candidateHue).abs();
        final circ = math.min(d, 360.0 - d);
        return math.min(best, circ);
      });
      if (minHueDist < 18.0 && guard < 60) {
        seedIdx++;
        continue;
      }
      final lightJitter = ((guard % 3) - 1) * 0.03;
      final argb = _hslToArgb(
        candidateHue,
        baseS,
        (baseL + lightJitter).clamp(0.28, 0.92),
      );
      if (!out.contains(argb)) {
        out.add(argb);
        existingHues.add(candidateHue);
      }
      seedIdx++;
    }
    return out;
  }

  static List<int> _extractColorList(Object? raw) {
    if (raw is! List) return const [];
    return _dedupeColors([
      for (final item in raw) ?_parseSingleColorValue(item),
    ]);
  }

  static List<int> _dedupeColors(List<int> input) {
    final seen = <int>{};
    final out = <int>[];
    for (final c in input) {
      final opaque = c | 0xFF000000;
      if (seen.add(opaque)) out.add(opaque);
    }
    return out;
  }

  static List<int> _clampPaletteColors(List<int> input) =>
      input.length > kMaxCustomPaletteSize
      ? List.unmodifiable(input.sublist(0, kMaxCustomPaletteSize))
      : List.unmodifiable(input);
}

int? _parseSingleColorValue(Object? item) {
  if (item is int) return item | 0xFF000000;
  if (item is num) return item.toInt() | 0xFF000000;
  if (item is String) return _parseHexString(item);
  return null;
}

int? _parseHexString(String raw) {
  var s = raw.trim();
  if (s.startsWith('#')) {
    s = s.substring(1);
  } else if (s.startsWith('0x') || s.startsWith('0X')) {
    s = s.substring(2);
  }
  if (s.length == 3) {
    s = '${s[0]}${s[0]}${s[1]}${s[1]}${s[2]}${s[2]}';
  }
  if (s.length == 6) {
    final v = int.tryParse(s, radix: 16);
    return v == null ? null : (0xFF000000 | v);
  }
  if (s.length == 8) {
    final v = int.tryParse(s, radix: 16);
    return v == null ? null : (v | 0xFF000000);
  }
  return null;
}
