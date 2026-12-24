import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/app_snack_bar.dart';
import '../../core/colors.dart';
import 'sunshine_run_models.dart';

/// 从应用色板派生阳光跑模块的操作色、柔和底色与双环渐变，跟随明暗主题。
class SunshineRunColors {
  SunshineRunColors(this.palette);

  /// 当前主题色板。
  final AppPalette palette;

  /// 主操作强调色。
  Color get action => appSnackBarActionColor(palette);

  /// 辅助说明文字色（浅深色均保证在卡片表面对比度 ≥ 4.5:1）。
  Color get hint => Color.lerp(
    palette.hint,
    palette.labelText,
    palette.isDark ? 0.38 : 0.54,
  )!;

  /// 橙色状态前景（浅色适当加深以确保柔和底色上对比度 ≥ 4.5:1）。
  Color get sun => Color.lerp(
    palette.warning,
    palette.titleText,
    palette.isDark ? 0.18 : 0.38,
  )!;

  /// 绿色状态前景。
  Color get success => Color.lerp(
    palette.success,
    palette.titleText,
    palette.isDark ? 0.3 : 0.36,
  )!;

  /// 警告/危险状态前景。
  Color get danger => Color.lerp(
    palette.danger,
    palette.titleText,
    palette.isDark ? 0.15 : 0.2,
  )!;

  /// 蓝色柔和底色。
  Color get accentSoft => Color.alphaBlend(
    palette.accent.withValues(alpha: palette.isDark ? 0.14 : 0.09),
    palette.surface,
  );

  /// 橙色柔和底色。
  Color get sunSoft => Color.alphaBlend(
    palette.warning.withValues(alpha: palette.isDark ? 0.14 : 0.1),
    palette.surface,
  );

  /// 绿色柔和底色。
  Color get successSoft => Color.alphaBlend(
    palette.success.withValues(alpha: palette.isDark ? 0.12 : 0.08),
    palette.surface,
  );

  /// 危险柔和底色。
  Color get dangerSoft => Color.alphaBlend(
    palette.danger.withValues(alpha: palette.isDark ? 0.14 : 0.08),
    palette.surface,
  );

  /// 渐变按钮上的高对比文字色。
  Color get onGradient => palette.isDark ? palette.pageBg : palette.surface;

  Color _ringTint(Color base, int red, int green, int blue) => Color.from(
    alpha: base.a,
    red: (base.r + red / 255).clamp(0.0, 1.0),
    green: (base.g + green / 255).clamp(0.0, 1.0),
    blue: (base.b + blue / 255).clamp(0.0, 1.0),
    colorSpace: base.colorSpace,
  );

  /// 蓝色双环起止渐变色。
  (Color, Color) get ringBlue => palette.isDark
      ? (
          _ringTint(palette.accent, 22, 25, 10),
          _ringTint(palette.accent, 10, -7, 10),
        )
      : (
          Color.lerp(
            _ringTint(palette.accent, 46, 46, 5),
            palette.surface,
            0.4,
          )!,
          Color.lerp(
            _ringTint(palette.accent, 59, 20, -6),
            palette.surface,
            0.2,
          )!,
        );

  /// 橙色双环起止渐变色。
  (Color, Color) get ringSun => palette.isDark
      ? (
          _ringTint(palette.warning, 0, 48, 83),
          _ringTint(palette.warning, 0, 8, 47),
        )
      : (
          Color.lerp(
            _ringTint(palette.warning, -24, 56, 115),
            palette.surface,
            0.25,
          )!,
          Color.lerp(
            _ringTint(palette.warning, -29, 23, 74),
            palette.surface,
            0.12,
          )!,
        );

  /// 绿色双环起止渐变色。
  (Color, Color) get ringGreen => palette.isDark
      ? (
          _ringTint(palette.success, 113, 50, 117),
          _ringTint(palette.success, 39, 26, 80),
        )
      : (
          _ringTint(palette.success, 83, 41, 107),
          _ringTint(palette.success, 27, 8, 70),
        );

  /// 双环与线性进度条轨道底色。
  Color get ringTrack => Color.alphaBlend(
    palette.accent.withValues(alpha: palette.isDark ? 0.04 : 0.065),
    Color.lerp(palette.pageBg, palette.surface, palette.isDark ? 0.7 : 0.3)!,
  );
}

/// 阳光跑成绩状态对应的文案与双环配色，供详情页与首页卡片共用。
class SunshineRunStatusStyle {
  const SunshineRunStatusStyle({
    required this.statusText,
    required this.badgeColor,
    required this.badgeBg,
    required this.labelColor,
    required this.totalColors,
    required this.morningColors,
  });

  /// 状态胶囊文案（如「进行中」「未达标」「已达标」「已满分」「已全免」）。
  final String statusText;

  /// 状态胶囊前景文字色。
  final Color badgeColor;

  /// 状态胶囊背景色。
  final Color badgeBg;

  /// 中心百分比主强调色。
  final Color labelColor;

  /// 外环（总次数）起止渐变色。
  final (Color, Color) totalColors;

  /// 内环（晨跑）起止渐变色。
  final (Color, Color) morningColors;
}

/// 根据计算结果与当前主题派生统一的状态文案及双环配色。
SunshineRunStatusStyle resolveSunshineRunStatusStyle(
  SunshineRunResult result,
  SunshineRunColors colors,
) {
  final totalColors = result.status == SunshineRunStatus.passed
      ? colors.ringGreen
      : colors.ringBlue;
  final morningColors = result.status == SunshineRunStatus.exempt
      ? colors.ringBlue
      : result.remainingMorning == 0
      ? colors.ringGreen
      : colors.ringSun;
  final (statusText, statusColor, statusBg) = switch (result.status) {
    SunshineRunStatus.incomplete => (
      result.percentage == 100 ? '未达标' : '进行中',
      colors.sun,
      colors.sunSoft,
    ),
    SunshineRunStatus.passed => ('已达标', colors.success, colors.successSoft),
    SunshineRunStatus.full => ('已满分', colors.action, colors.accentSoft),
    SunshineRunStatus.exempt => ('已全免', colors.action, colors.accentSoft),
  };
  final labelColor = result.status == SunshineRunStatus.passed
      ? colors.success
      : colors.action;
  return SunshineRunStatusStyle(
    statusText: statusText,
    badgeColor: statusColor,
    badgeBg: statusBg,
    labelColor: labelColor,
    totalColors: totalColors,
    morningColors: morningColors,
  );
}

/// 生成详情页与 4×2 首页卡片共用的完整状态诊断文案。
String sunshineRunStatusDetail(SunshineRunResult result) {
  switch (result.status) {
    case SunshineRunStatus.exempt:
      return '无需跑步，已录入的记录继续保留';
    case SunshineRunStatus.full:
      final extra = result.total - result.fullTotal;
      return extra > 0 ? '总次数与晨跑均已满足满分（超出 $extra 次）' : '总次数与晨跑均已满足满分要求';
    case SunshineRunStatus.passed:
      return '距满分还差 ${result.remainingFullTotal} 次总次数';
    case SunshineRunStatus.incomplete:
      if (result.total >= result.fullTotal) {
        return '总次数已满，还差 ${result.remainingMorning} 次晨跑即可满分';
      }
      final gaps = [
        if (result.remainingPassingTotal > 0)
          '总次数 ${result.remainingPassingTotal} 次',
        if (result.remainingMorning > 0) '晨跑 ${result.remainingMorning} 次',
      ];
      return '距达标还差 ${gaps.join('、')}';
  }
}

/// 生成 2×2 紧凑卡片底部使用的单行缺口摘要。
String sunshineRunCompactGap(SunshineRunResult result) {
  switch (result.status) {
    case SunshineRunStatus.exempt:
      return '无需跑步 · 保留记录';
    case SunshineRunStatus.full:
      final extra = result.total - result.fullTotal;
      return extra > 0 ? '已满分 · 超出 $extra 次' : '已满足满分要求';
    case SunshineRunStatus.passed:
      return '距满分差 ${result.remainingFullTotal} 次';
    case SunshineRunStatus.incomplete:
      if (result.total >= result.fullTotal) {
        return '还差 ${result.remainingMorning} 次晨跑';
      }
      if (result.remainingPassingTotal > 0 && result.remainingMorning > 0) {
        return '差总 ${result.remainingPassingTotal} · 晨 ${result.remainingMorning}';
      }
      if (result.remainingMorning > 0) {
        return '距达标差 ${result.remainingMorning} 次晨跑';
      }
      return '距达标差 ${result.remainingPassingTotal} 次';
  }
}

/// 返回年级显示名称（1 为大一，2 为大二）。
String sunshineRunGradeLabel(int grade) => grade == 1 ? '大一' : '大二';

/// 返回比赛减免显示名称。
String sunshineRunExemptionLabel(SunshineRunExemption exemption) =>
    switch (exemption) {
      SunshineRunExemption.none => '无减免',
      SunshineRunExemption.half => '半免',
      SunshineRunExemption.full => '全免',
    };

/// 绘制外环（总次数）与内环（晨跑）相接的双环进度，端点淡入淡出。
class SunshineRunRingPainter extends CustomPainter {
  const SunshineRunRingPainter({
    required this.totalProgress,
    required this.morningProgress,
    required this.totalColor,
    required this.totalEndColor,
    required this.morningColor,
    required this.morningEndColor,
    required this.trackColor,
  });

  /// 外环（总次数）进度，范围 `0.0..1.0`。
  final double totalProgress;

  /// 内环（晨跑）进度，范围 `0.0..1.0`。
  final double morningProgress;

  /// 外环渐变起始色。
  final Color totalColor;

  /// 外环渐变结束色。
  final Color totalEndColor;

  /// 内环渐变起始色。
  final Color morningColor;

  /// 内环渐变结束色。
  final Color morningEndColor;

  /// 环形轨道底色。
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final scale = size.shortestSide / 128;
    final track = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 21 * scale;
    canvas.drawCircle(center, 53.5 * scale, track);

    void ring(
      double radius,
      double width,
      double progress,
      List<Color> colors,
    ) {
      if (progress <= 0) return;
      final rect = Rect.fromCircle(center: center, radius: radius);
      final arc = Paint()
        ..shader = _fadedGradient(progress, colors).createShader(rect)
        ..style = PaintingStyle.stroke
        ..strokeWidth = width;
      canvas.drawCircle(center, radius, arc);
    }

    // 对应 128px 双环遮罩，两条环带在半径 53px 处相接。
    ring(58.5 * scale, 11 * scale, totalProgress, [totalColor, totalEndColor]);
    ring(48 * scale, 10 * scale, morningProgress, [
      morningColor,
      morningEndColor,
    ]);
  }

  SweepGradient _fadedGradient(double progress, List<Color> colors) {
    if (progress >= 1) {
      return SweepGradient(
        colors: [colors.first, colors.last, colors.first],
        stops: const [0, 0.5, 1],
        transform: const GradientRotation(-math.pi / 2),
      );
    }
    final degrees = math.max(4.0, progress * 360);
    double rounded(double value) => (value * 10).round() / 10;
    final startFade = rounded(math.min(18.0, degrees * 0.24));
    final endFade = rounded(
      math.max(startFade, degrees - math.min(26.0, degrees * 0.3)),
    );
    return SweepGradient(
      colors: [
        colors.first.withValues(alpha: 0),
        colors.first,
        colors.last,
        colors.last.withValues(alpha: 0),
        colors.last.withValues(alpha: 0),
      ],
      stops: [0, startFade / 360, endFade / 360, rounded(degrees) / 360, 1],
      transform: const GradientRotation(-math.pi / 2),
    );
  }

  @override
  bool shouldRepaint(SunshineRunRingPainter oldDelegate) =>
      totalProgress != oldDelegate.totalProgress ||
      morningProgress != oldDelegate.morningProgress ||
      totalColor != oldDelegate.totalColor ||
      totalEndColor != oldDelegate.totalEndColor ||
      morningColor != oldDelegate.morningColor ||
      morningEndColor != oldDelegate.morningEndColor ||
      trackColor != oldDelegate.trackColor;
}

/// 阳光跑状态胶囊标签，供详情页与首页卡片共用。
class SunshineRunStatusPill extends StatelessWidget {
  const SunshineRunStatusPill({
    super.key,
    required this.label,
    required this.color,
    required this.background,
    this.fontSize = 10,
    this.horizontalPadding = 8,
    this.verticalPadding = 4,
  });

  /// 胶囊文本。
  final String label;

  /// 前景文字色。
  final Color color;

  /// 背景色。
  final Color background;

  /// 字号。
  final double fontSize;

  /// 水平内边距。
  final double horizontalPadding;

  /// 垂直内边距。
  final double verticalPadding;

  @override
  Widget build(BuildContext context) => Container(
    padding: EdgeInsets.symmetric(
      horizontal: horizontalPadding,
      vertical: verticalPadding,
    ),
    decoration: BoxDecoration(
      color: background,
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      label,
      maxLines: 1,
      softWrap: false,
      style: TextStyle(
        fontSize: fontSize,
        height: 1.2,
        fontWeight: FontWeight.w600,
        color: color,
      ),
    ),
  );
}
