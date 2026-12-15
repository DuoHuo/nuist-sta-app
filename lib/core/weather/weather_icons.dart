import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 彩云天气现象代码对应的中文名称（并兼容常见 `SLEET` 雨夹雪编码）。
String weatherSkyconLabel(String? skycon) {
  switch (skycon?.trim().toUpperCase()) {
    case 'CLEAR_DAY':
    case 'CLEAR_NIGHT':
      return '晴';
    case 'PARTLY_CLOUDY_DAY':
    case 'PARTLY_CLOUDY_NIGHT':
      return '多云';
    case 'CLOUDY':
      return '阴';
    case 'LIGHT_HAZE':
      return '轻度雾霾';
    case 'MODERATE_HAZE':
      return '中度雾霾';
    case 'HEAVY_HAZE':
      return '重度雾霾';
    case 'LIGHT_RAIN':
      return '小雨';
    case 'MODERATE_RAIN':
      return '中雨';
    case 'HEAVY_RAIN':
      return '大雨';
    case 'STORM_RAIN':
      return '暴雨';
    case 'SLEET':
      return '雨夹雪';
    case 'FOG':
      return '雾';
    case 'LIGHT_SNOW':
      return '小雪';
    case 'MODERATE_SNOW':
      return '中雪';
    case 'HEAVY_SNOW':
      return '大雪';
    case 'STORM_SNOW':
      return '暴雪';
    case 'DUST':
      return '浮尘';
    case 'SAND':
      return '沙尘';
    case 'WIND':
      return '大风';
    default:
      return '未知';
  }
}

/// 仅合并外观相同的雪花图案，预报文字仍使用原始天气代码。
String weatherIconKey(String skycon) => switch (skycon.trim().toUpperCase()) {
  'LIGHT_SNOW' || 'MODERATE_SNOW' => 'SNOW_SINGLE',
  'HEAVY_SNOW' || 'STORM_SNOW' => 'SNOW_DOUBLE',
  final code => code,
};

/// 极简线性天气图标：用于首页天气卡片、天气详情半屏与课表日期低透明度底纹。
///
/// 全程纯矢量细线绘制，自动适配任意 [color] 与透明度，不依赖额外字体或位图资源。
class WeatherIcon extends StatelessWidget {
  const WeatherIcon({
    super.key,
    required this.skycon,
    required this.color,
    this.size = 24,
    this.strokeWidth,
  });

  /// 图案每侧的留白占图标边长的比例，供布局对齐图案边缘。
  static const double insetFraction = 0.1;

  final String skycon;
  final Color color;
  final double size;

  /// 线宽；为空时按 [size] 等比计算。
  final double? strokeWidth;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _WeatherIconPainter(
          skycon: weatherIconKey(skycon),
          color: color,
          strokeWidth: strokeWidth ?? math.max(1.2, size * 0.075),
        ),
      ),
    );
  }
}

class _WeatherIconPainter extends CustomPainter {
  const _WeatherIconPainter({
    required this.skycon,
    required this.color,
    required this.strokeWidth,
  });

  final String skycon;
  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final dotPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    final side = size.shortestSide * (1 - 2 * WeatherIcon.insetFraction);
    final bounds = Size.square(side);
    canvas.save();
    canvas.translate((size.width - side) / 2, (size.height - side) / 2);
    switch (skycon) {
      case 'CLEAR_DAY':
        _drawSun(canvas, paint, bounds.center(Offset.zero), side / 2);
      case 'CLEAR_NIGHT':
        canvas.drawPath(_buildMoonPath(side), paint);
      case 'PARTLY_CLOUDY_DAY':
      case 'PARTLY_CLOUDY_NIGHT':
        final cloudPath = _buildCloudPath(
          side * 0.82,
          left: side * 0.18,
          bottom: side,
        );
        // 裁去云朵内部区域，避免日月轮廓穿过云朵。
        _paintClippedOutside(canvas, bounds, cloudPath, () {
          if (skycon == 'PARTLY_CLOUDY_DAY') {
            _drawSun(
              canvas,
              paint,
              Offset(side * 0.34, side * 0.34),
              side * 0.34,
            );
          } else {
            canvas.drawPath(_buildMoonPath(side * 0.68), paint);
          }
        });
        canvas.drawPath(cloudPath, paint);
      case 'LIGHT_RAIN':
      case 'MODERATE_RAIN':
      case 'HEAVY_RAIN':
      case 'STORM_RAIN':
      case 'SLEET':
        canvas.drawPath(_buildCloudPath(side, bottom: side * 0.58), paint);
        switch (skycon) {
          case 'LIGHT_RAIN':
            _drawRainDrops(canvas, bounds, paint, count: 2, heavy: false);
          case 'MODERATE_RAIN':
            _drawRainDrops(canvas, bounds, paint, count: 3, heavy: false);
          case 'HEAVY_RAIN':
            _drawRainDrops(canvas, bounds, paint, count: 4, heavy: true);
          case 'STORM_RAIN':
            _drawStormRain(canvas, bounds, paint);
          case 'SLEET':
            _drawSleet(canvas, bounds, paint);
        }
      case 'SNOW_SINGLE':
        _drawSnowflake(canvas, bounds, paint, doubleBranches: false);
      case 'SNOW_DOUBLE':
        _drawSnowflake(canvas, bounds, paint, doubleBranches: true);
      case 'FOG':
        _drawFogWaves(canvas, bounds, paint);
      case 'LIGHT_HAZE':
        _drawHaze(canvas, bounds, paint, dotPaint, level: 1);
      case 'MODERATE_HAZE':
        _drawHaze(canvas, bounds, paint, dotPaint, level: 2);
      case 'HEAVY_HAZE':
        _drawHaze(canvas, bounds, paint, dotPaint, level: 3);
      case 'DUST':
        _drawDust(canvas, bounds, paint, dotPaint);
      case 'SAND':
        _drawSand(canvas, bounds, paint, dotPaint);
      case 'WIND':
        _drawWind(canvas, bounds, paint);
      case 'CLOUDY':
      default:
        canvas.drawPath(_buildCloudPath(side, bottom: side * 0.79), paint);
    }
    canvas.restore();
  }

  void _paintClippedOutside(
    Canvas canvas,
    Size size,
    Path maskPath,
    VoidCallback draw,
  ) {
    final outerClip = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect((Offset.zero & size).inflate(strokeWidth))
      ..addPath(maskPath, Offset.zero);
    canvas.save();
    canvas.clipPath(outerClip);
    draw();
    canvas.restore();
  }

  void _drawSun(Canvas canvas, Paint paint, Offset center, double radius) {
    canvas.drawCircle(center, radius * 0.52, paint);
    for (var i = 0; i < 8; i++) {
      final ray = Offset.fromDirection(i * math.pi / 4, radius);
      canvas.drawLine(center + ray * 0.75, center + ray, paint);
    }
  }

  Path _buildMoonPath(double side) {
    final radius = side / 2;
    return Path()
      ..moveTo(radius, 0)
      ..arcToPoint(
        Offset(side, radius),
        radius: Radius.circular(radius),
        largeArc: true,
        clockwise: false,
      )
      ..arcToPoint(Offset(radius, 0), radius: Radius.circular(side * 0.38))
      ..close();
  }

  // 云朵宽度为 w，高度为 0.58w。阴天居中，降水图标将下方留给雨雪。
  Path _buildCloudPath(double w, {double left = 0, required double bottom}) {
    final top = bottom - 0.58 * w;
    return (Path()
          ..moveTo(w * 0.18, w * 0.58)
          ..lineTo(w * 0.82, w * 0.58)
          ..arcToPoint(
            Offset(w * 0.82, w * 0.22),
            radius: Radius.circular(w * 0.18),
            clockwise: false,
          )
          ..cubicTo(w * 0.79, w * 0.09, w * 0.67, 0, w * 0.53, 0)
          ..cubicTo(w * 0.39, 0, w * 0.27, w * 0.09, w * 0.24, w * 0.22)
          ..lineTo(w * 0.18, w * 0.22)
          ..arcToPoint(
            Offset(w * 0.18, w * 0.58),
            radius: Radius.circular(w * 0.18),
            clockwise: false,
          )
          ..close())
        .shift(Offset(left, top));
  }

  void _drawRainDrops(
    Canvas canvas,
    Size size,
    Paint paint, {
    required int count,
    required bool heavy,
  }) {
    final w = size.width;
    final h = size.height;
    final xs = switch (count) {
      2 => [w * 0.40, w * 0.62],
      3 => [w * 0.32, w * 0.50, w * 0.68],
      _ => [w * 0.26, w * 0.42, w * 0.58, w * 0.74],
    };
    final yStart = heavy ? h * 0.74 : h * 0.80;
    final slant = w * 0.06;
    for (final x in xs) {
      canvas.drawLine(Offset(x, yStart), Offset(x - slant, h), paint);
    }
  }

  void _drawStormRain(Canvas canvas, Size size, Paint paint) {
    final w = size.width;
    final h = size.height;
    final slant = w * 0.05;
    canvas.drawLine(
      Offset(w * 0.29, h * 0.76),
      Offset(w * 0.29 - slant, h * 0.96),
      paint,
    );
    canvas.drawLine(
      Offset(w * 0.73, h * 0.76),
      Offset(w * 0.73 - slant, h * 0.96),
      paint,
    );
    final bolt = Path()
      ..moveTo(w * 0.54, h * 0.71)
      ..lineTo(w * 0.43, h * 0.86)
      ..lineTo(w * 0.57, h * 0.86)
      ..lineTo(w * 0.46, h);
    canvas.drawPath(bolt, paint);
  }

  void _drawSleet(Canvas canvas, Size size, Paint paint) {
    final w = size.width;
    final h = size.height;
    canvas.drawLine(
      Offset(w * 0.38, h * 0.76),
      Offset(w * 0.32, h * 0.96),
      paint,
    );
    _drawMiniSnowAsterisk(canvas, Offset(w * 0.63, h * 0.88), w * 0.12, paint);
  }

  void _drawMiniSnowAsterisk(
    Canvas canvas,
    Offset center,
    double radius,
    Paint paint,
  ) {
    for (var i = 0; i < 3; i++) {
      final angle = i * math.pi / 3 - math.pi / 2;
      final dx = math.cos(angle) * radius;
      final dy = math.sin(angle) * radius;
      canvas.drawLine(
        Offset(center.dx - dx, center.dy - dy),
        Offset(center.dx + dx, center.dy + dy),
        paint,
      );
    }
  }

  // 六条主臂等长，小雪和中雪每臂一层分叉，大雪和暴雪每臂两层。
  void _drawSnowflake(
    Canvas canvas,
    Size size,
    Paint paint, {
    required bool doubleBranches,
  }) {
    final center = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    final path = Path();
    for (var i = 0; i < 6; i++) {
      final angle = i * math.pi / 3 - math.pi / 2;
      final arm = Offset.fromDirection(angle, r);
      final tip = center + arm;
      path
        ..moveTo(center.dx, center.dy)
        ..lineTo(tip.dx, tip.dy);

      void addBranches(double position, double length) {
        final joint = center + arm * position;
        for (final delta in const [-math.pi / 4, math.pi / 4]) {
          final end = joint + Offset.fromDirection(angle + delta, r * length);
          path
            ..moveTo(joint.dx, joint.dy)
            ..lineTo(end.dx, end.dy);
        }
      }

      if (doubleBranches) {
        addBranches(0.36, 0.25);
        addBranches(0.68, 0.32);
      } else {
        addBranches(0.55, 0.36);
      }
    }
    // 整颗一次描边，避免低透明度底纹在交点反复叠色。
    canvas.drawPath(path, paint);
  }

  void _drawFogWaves(Canvas canvas, Size size, Paint paint) {
    final w = size.width;
    final h = size.height;
    final amp = h * 0.07;
    for (final y in [h * 0.24, h * 0.50, h * 0.76]) {
      final path = Path()
        ..moveTo(0, y)
        ..quadraticBezierTo(w * 0.25, y - amp, w * 0.50, y)
        ..quadraticBezierTo(w * 0.75, y + amp, w, y);
      canvas.drawPath(path, paint);
    }
  }

  void _drawHaze(
    Canvas canvas,
    Size size,
    Paint paint,
    Paint dotPaint, {
    required int level,
  }) {
    final w = size.width;
    final h = size.height;
    if (level == 1) {
      canvas.drawLine(Offset(0, h * 0.35), Offset(w * 0.72, h * 0.35), paint);
      canvas.drawLine(Offset(w * 0.28, h * 0.65), Offset(w, h * 0.65), paint);
      _drawDots(canvas, size, dotPaint, const [
        Offset(0.96, 0.35),
        Offset(0.04, 0.65),
      ]);
      return;
    }
    if (level == 2) {
      canvas.drawLine(Offset(0, h * 0.24), Offset(w * 0.68, h * 0.24), paint);
      canvas.drawLine(Offset(w * 0.12, h * 0.50), Offset(w, h * 0.50), paint);
      canvas.drawLine(Offset(0, h * 0.76), Offset(w * 0.72, h * 0.76), paint);
      _drawDots(canvas, size, dotPaint, const [
        Offset(0.94, 0.24),
        Offset(0.94, 0.76),
      ]);
      return;
    }
    canvas.drawLine(Offset(0, h * 0.24), Offset(w, h * 0.24), paint);
    canvas.drawLine(Offset(0, h * 0.50), Offset(w, h * 0.50), paint);
    canvas.drawLine(Offset(0, h * 0.76), Offset(w, h * 0.76), paint);
    _drawDots(canvas, size, dotPaint, const [
      Offset(0.24, 0.37),
      Offset(0.76, 0.37),
      Offset(0.32, 0.63),
      Offset(0.68, 0.63),
    ]);
  }

  void _drawDust(Canvas canvas, Size size, Paint paint, Paint dotPaint) {
    final w = size.width;
    final h = size.height;
    canvas.drawLine(Offset(0, h * 0.35), Offset(w * 0.66, h * 0.35), paint);
    canvas.drawLine(Offset(w * 0.32, h * 0.65), Offset(w, h * 0.65), paint);
    _drawDots(canvas, size, dotPaint, const [
      Offset(0.14, 0.14),
      Offset(0.90, 0.35),
      Offset(0.50, 0.86),
    ]);
  }

  void _drawSand(Canvas canvas, Size size, Paint paint, Paint dotPaint) {
    final w = size.width;
    final h = size.height;
    final gust = Path()
      ..moveTo(0, h * 0.48)
      ..lineTo(w * 0.88, h * 0.48)
      ..arcToPoint(
        Offset(w * 0.88, h * 0.24),
        radius: Radius.circular(w * 0.12),
        clockwise: false,
      );
    canvas.drawPath(gust, paint);
    _drawDots(canvas, size, dotPaint, const [
      Offset(0.12, 0.24),
      Offset(0.46, 0.21),
      Offset(0.14, 0.73),
      Offset(0.52, 0.79),
      Offset(0.89, 0.73),
    ]);
  }

  void _drawDots(
    Canvas canvas,
    Size size,
    Paint dotPaint,
    List<Offset> normalizedPoints,
  ) {
    final radius = math.max(strokeWidth * 0.58, size.width * 0.045);
    for (final p in normalizedPoints) {
      canvas.drawCircle(
        Offset(size.width * p.dx, size.height * p.dy),
        radius,
        dotPaint,
      );
    }
  }

  void _drawWind(Canvas canvas, Size size, Paint paint) {
    final w = size.width;
    final h = size.height;
    final p1 = Path()
      ..moveTo(0, h * 0.37)
      ..lineTo(w * 0.68, h * 0.37)
      ..arcToPoint(
        Offset(w * 0.68, h * 0.13),
        radius: Radius.circular(w * 0.12),
        clockwise: false,
      );
    final p2 = Path()
      ..moveTo(0, h * 0.63)
      ..lineTo(w * 0.88, h * 0.63)
      ..arcToPoint(
        Offset(w * 0.88, h * 0.87),
        radius: Radius.circular(w * 0.12),
        clockwise: true,
      );
    canvas.drawPath(p1, paint);
    canvas.drawPath(p2, paint);
  }

  @override
  bool shouldRepaint(covariant _WeatherIconPainter oldDelegate) =>
      oldDelegate.skycon != skycon ||
      oldDelegate.color != color ||
      oldDelegate.strokeWidth != strokeWidth;
}
