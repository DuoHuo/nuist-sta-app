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

  final String skycon;
  final Color color;
  final double size;

  /// 线宽；为空时按 [size] 等比计算。
  final double? strokeWidth;

  @override
  Widget build(BuildContext context) {
    final normalized = skycon.trim().toUpperCase();
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _WeatherIconPainter(
          skycon: normalized,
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

    switch (skycon) {
      case 'CLEAR_DAY':
        _drawSun(
          canvas,
          size,
          paint,
          center: Offset(size.width * 0.5, size.height * 0.5),
          radius: size.width * 0.22,
        );
      case 'CLEAR_NIGHT':
        canvas.drawPath(_buildMoonPath(size), paint);
      case 'PARTLY_CLOUDY_DAY':
        final cloudPath = _buildCloudPath(
          size,
          xOffset: size.width * 0.08,
          yOffset: size.height * 0.14,
          scale: 0.82,
        );
        // 裁去云朵内部区域，避免太阳圆弧与射线穿过无填充描边云朵内部。
        _paintClippedOutside(canvas, size, cloudPath, () {
          _drawSun(
            canvas,
            size,
            paint,
            center: Offset(size.width * 0.35, size.height * 0.33),
            radius: size.width * 0.14,
            rayLength: size.width * 0.07,
          );
        });
        canvas.drawPath(cloudPath, paint);
      case 'PARTLY_CLOUDY_NIGHT':
        final cloudPath = _buildCloudPath(
          size,
          xOffset: size.width * 0.08,
          yOffset: size.height * 0.14,
          scale: 0.82,
        );
        _paintClippedOutside(canvas, size, cloudPath, () {
          canvas.drawPath(_buildSmallMoonPath(size), paint);
        });
        canvas.drawPath(cloudPath, paint);
      case 'CLOUDY':
        canvas.drawPath(
          _buildCloudPath(size, yOffset: size.height * 0.08, scale: 0.96),
          paint,
        );
      case 'LIGHT_RAIN':
        canvas.drawPath(
          _buildCloudPath(size, yOffset: -size.height * 0.06, scale: 0.86),
          paint,
        );
        _drawRainDrops(canvas, size, paint, count: 2, heavy: false);
      case 'MODERATE_RAIN':
        canvas.drawPath(
          _buildCloudPath(size, yOffset: -size.height * 0.06, scale: 0.86),
          paint,
        );
        _drawRainDrops(canvas, size, paint, count: 3, heavy: false);
      case 'HEAVY_RAIN':
        canvas.drawPath(
          _buildCloudPath(size, yOffset: -size.height * 0.08, scale: 0.86),
          paint,
        );
        _drawRainDrops(canvas, size, paint, count: 4, heavy: true);
      case 'STORM_RAIN':
        canvas.drawPath(
          _buildCloudPath(size, yOffset: -size.height * 0.09, scale: 0.86),
          paint,
        );
        _drawStormRain(canvas, size, paint);
      case 'SLEET':
        canvas.drawPath(
          _buildCloudPath(size, yOffset: -size.height * 0.07, scale: 0.86),
          paint,
        );
        _drawSleet(canvas, size, paint);
      case 'LIGHT_SNOW':
        canvas.drawPath(
          _buildCloudPath(size, yOffset: -size.height * 0.07, scale: 0.86),
          paint,
        );
        _drawMiniSnowAsterisk(
          canvas,
          Offset(size.width * 0.39, size.height * 0.80),
          size.width * 0.08,
          paint,
        );
        _drawMiniSnowAsterisk(
          canvas,
          Offset(size.width * 0.62, size.height * 0.82),
          size.width * 0.08,
          paint,
        );
      case 'MODERATE_SNOW':
        canvas.drawPath(
          _buildCloudPath(size, yOffset: -size.height * 0.08, scale: 0.86),
          paint,
        );
        _drawMiniSnowAsterisk(
          canvas,
          Offset(size.width * 0.30, size.height * 0.78),
          size.width * 0.08,
          paint,
        );
        _drawMiniSnowAsterisk(
          canvas,
          Offset(size.width * 0.50, size.height * 0.85),
          size.width * 0.08,
          paint,
        );
        _drawMiniSnowAsterisk(
          canvas,
          Offset(size.width * 0.70, size.height * 0.78),
          size.width * 0.08,
          paint,
        );
      case 'HEAVY_SNOW':
        _drawSnowflake(canvas, size, paint, radiusFactor: 0.36);
      case 'STORM_SNOW':
        _drawSnowflake(canvas, size, paint, radiusFactor: 0.30);
        _drawDots(canvas, size, dotPaint, const [
          Offset(0.17, 0.22),
          Offset(0.83, 0.22),
          Offset(0.17, 0.78),
          Offset(0.83, 0.78),
        ]);
      case 'FOG':
        _drawFogWaves(canvas, size, paint);
      case 'LIGHT_HAZE':
        _drawHaze(canvas, size, paint, dotPaint, level: 1);
      case 'MODERATE_HAZE':
        _drawHaze(canvas, size, paint, dotPaint, level: 2);
      case 'HEAVY_HAZE':
        _drawHaze(canvas, size, paint, dotPaint, level: 3);
      case 'DUST':
        _drawDust(canvas, size, paint, dotPaint);
      case 'SAND':
        _drawSand(canvas, size, paint, dotPaint);
      case 'WIND':
        _drawWind(canvas, size, paint);
      default:
        canvas.drawPath(
          _buildCloudPath(size, yOffset: size.height * 0.08, scale: 0.92),
          paint,
        );
    }
  }

  void _paintClippedOutside(
    Canvas canvas,
    Size size,
    Path maskPath,
    VoidCallback draw,
  ) {
    final outerClip = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & size)
      ..addPath(maskPath, Offset.zero);
    canvas.save();
    canvas.clipPath(outerClip);
    draw();
    canvas.restore();
  }

  void _drawSun(
    Canvas canvas,
    Size size,
    Paint paint, {
    required Offset center,
    required double radius,
    double? rayLength,
  }) {
    canvas.drawCircle(center, radius, paint);
    final gap = radius * 0.42;
    final len = rayLength ?? radius * 0.48;
    for (var i = 0; i < 8; i++) {
      final angle = i * math.pi / 4;
      final start = Offset(
        center.dx + math.cos(angle) * (radius + gap),
        center.dy + math.sin(angle) * (radius + gap),
      );
      final end = Offset(
        center.dx + math.cos(angle) * (radius + gap + len),
        center.dy + math.sin(angle) * (radius + gap + len),
      );
      canvas.drawLine(start, end, paint);
    }
  }

  Path _buildMoonPath(Size size) {
    final w = size.width;
    final h = size.height;
    return Path()
      ..moveTo(w * 0.58, h * 0.18)
      ..arcToPoint(
        Offset(w * 0.82, h * 0.62),
        radius: Radius.circular(w * 0.33),
        largeArc: true,
        clockwise: false,
      )
      ..arcToPoint(
        Offset(w * 0.58, h * 0.18),
        radius: Radius.circular(w * 0.26),
        largeArc: false,
        clockwise: true,
      )
      ..close();
  }

  Path _buildSmallMoonPath(Size size) {
    final w = size.width;
    final h = size.height;
    return Path()
      ..moveTo(w * 0.34, h * 0.18)
      ..arcToPoint(
        Offset(w * 0.52, h * 0.42),
        radius: Radius.circular(w * 0.18),
        largeArc: true,
        clockwise: false,
      )
      ..arcToPoint(
        Offset(w * 0.34, h * 0.18),
        radius: Radius.circular(w * 0.16),
        largeArc: false,
        clockwise: true,
      )
      ..close();
  }

  Path _buildCloudPath(
    Size size, {
    double xOffset = 0,
    double yOffset = 0,
    double scale = 1.0,
  }) {
    final w = size.width * scale;
    final h = size.height * scale;
    final ox = (size.width - w) / 2 + xOffset;
    final oy = (size.height - h) / 2 + yOffset;
    return Path()
      ..moveTo(ox + w * 0.28, oy + h * 0.70)
      ..lineTo(ox + w * 0.74, oy + h * 0.70)
      ..arcToPoint(
        Offset(ox + w * 0.72, oy + h * 0.42),
        radius: Radius.circular(w * 0.14),
        clockwise: false,
      )
      ..arcToPoint(
        Offset(ox + w * 0.34, oy + h * 0.40),
        radius: Radius.circular(w * 0.21),
        clockwise: false,
      )
      ..arcToPoint(
        Offset(ox + w * 0.28, oy + h * 0.70),
        radius: Radius.circular(w * 0.15),
        clockwise: false,
      )
      ..close();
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
    final yStart = heavy ? h * 0.70 : h * 0.72;
    final yEnd = heavy ? h * 0.90 : h * 0.85;
    final slant = w * 0.06;
    for (final x in xs) {
      canvas.drawLine(Offset(x, yStart), Offset(x - slant, yEnd), paint);
    }
  }

  void _drawStormRain(Canvas canvas, Size size, Paint paint) {
    final w = size.width;
    final h = size.height;
    final slant = w * 0.05;
    canvas.drawLine(
      Offset(w * 0.29, h * 0.70),
      Offset(w * 0.29 - slant, h * 0.86),
      paint,
    );
    canvas.drawLine(
      Offset(w * 0.73, h * 0.70),
      Offset(w * 0.73 - slant, h * 0.86),
      paint,
    );
    final bolt = Path()
      ..moveTo(w * 0.54, h * 0.66)
      ..lineTo(w * 0.45, h * 0.79)
      ..lineTo(w * 0.55, h * 0.79)
      ..lineTo(w * 0.46, h * 0.92);
    canvas.drawPath(bolt, paint);
  }

  void _drawSleet(Canvas canvas, Size size, Paint paint) {
    final w = size.width;
    final h = size.height;
    canvas.drawLine(
      Offset(w * 0.38, h * 0.71),
      Offset(w * 0.32, h * 0.86),
      paint,
    );
    _drawMiniSnowAsterisk(canvas, Offset(w * 0.63, h * 0.80), w * 0.09, paint);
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

  void _drawSnowflake(
    Canvas canvas,
    Size size,
    Paint paint, {
    required double radiusFactor,
  }) {
    final center = Offset(size.width * 0.5, size.height * 0.5);
    final r = math.min(size.width, size.height) * radiusFactor;
    final branchOrigin = r * 0.60;
    final branchLen = r * 0.24;
    for (var i = 0; i < 6; i++) {
      final angle = i * math.pi / 3 - math.pi / 2;
      final tip = Offset(
        center.dx + math.cos(angle) * r,
        center.dy + math.sin(angle) * r,
      );
      canvas.drawLine(center, tip, paint);

      final joint = Offset(
        center.dx + math.cos(angle) * branchOrigin,
        center.dy + math.sin(angle) * branchOrigin,
      );
      for (final delta in const [-math.pi / 4, math.pi / 4]) {
        final branchEnd = Offset(
          joint.dx + math.cos(angle + delta) * branchLen,
          joint.dy + math.sin(angle + delta) * branchLen,
        );
        canvas.drawLine(joint, branchEnd, paint);
      }
    }
  }

  void _drawFogWaves(Canvas canvas, Size size, Paint paint) {
    final w = size.width;
    final h = size.height;
    final amp = h * 0.045;
    for (final y in [h * 0.34, h * 0.52, h * 0.70]) {
      final path = Path()
        ..moveTo(w * 0.16, y)
        ..quadraticBezierTo(w * 0.33, y - amp, w * 0.50, y)
        ..quadraticBezierTo(w * 0.67, y + amp, w * 0.84, y);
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
      canvas.drawLine(
        Offset(w * 0.20, h * 0.42),
        Offset(w * 0.64, h * 0.42),
        paint,
      );
      canvas.drawLine(
        Offset(w * 0.36, h * 0.62),
        Offset(w * 0.80, h * 0.62),
        paint,
      );
      _drawDots(canvas, size, dotPaint, const [
        Offset(0.77, 0.42),
        Offset(0.23, 0.62),
      ]);
      return;
    }
    if (level == 2) {
      canvas.drawLine(
        Offset(w * 0.18, h * 0.34),
        Offset(w * 0.68, h * 0.34),
        paint,
      );
      canvas.drawLine(
        Offset(w * 0.24, h * 0.52),
        Offset(w * 0.80, h * 0.52),
        paint,
      );
      canvas.drawLine(
        Offset(w * 0.18, h * 0.70),
        Offset(w * 0.64, h * 0.70),
        paint,
      );
      _drawDots(canvas, size, dotPaint, const [
        Offset(0.80, 0.34),
        Offset(0.76, 0.70),
      ]);
      return;
    }
    canvas.drawLine(
      Offset(w * 0.16, h * 0.30),
      Offset(w * 0.84, h * 0.30),
      paint,
    );
    canvas.drawLine(
      Offset(w * 0.16, h * 0.50),
      Offset(w * 0.84, h * 0.50),
      paint,
    );
    canvas.drawLine(
      Offset(w * 0.16, h * 0.70),
      Offset(w * 0.84, h * 0.70),
      paint,
    );
    _drawDots(canvas, size, dotPaint, const [
      Offset(0.24, 0.40),
      Offset(0.76, 0.40),
      Offset(0.32, 0.60),
      Offset(0.68, 0.60),
    ]);
  }

  void _drawDust(Canvas canvas, Size size, Paint paint, Paint dotPaint) {
    final w = size.width;
    final h = size.height;
    canvas.drawLine(
      Offset(w * 0.18, h * 0.42),
      Offset(w * 0.66, h * 0.42),
      paint,
    );
    canvas.drawLine(
      Offset(w * 0.32, h * 0.62),
      Offset(w * 0.82, h * 0.62),
      paint,
    );
    _drawDots(canvas, size, dotPaint, const [
      Offset(0.26, 0.28),
      Offset(0.78, 0.42),
      Offset(0.50, 0.76),
    ]);
  }

  void _drawSand(Canvas canvas, Size size, Paint paint, Paint dotPaint) {
    final w = size.width;
    final h = size.height;
    final gust = Path()
      ..moveTo(w * 0.16, h * 0.48)
      ..lineTo(w * 0.70, h * 0.48)
      ..arcToPoint(
        Offset(w * 0.70, h * 0.30),
        radius: Radius.circular(w * 0.09),
        clockwise: false,
      );
    canvas.drawPath(gust, paint);
    _drawDots(canvas, size, dotPaint, const [
      Offset(0.22, 0.30),
      Offset(0.46, 0.28),
      Offset(0.24, 0.66),
      Offset(0.52, 0.72),
      Offset(0.78, 0.66),
    ]);
  }

  void _drawDots(
    Canvas canvas,
    Size size,
    Paint dotPaint,
    List<Offset> normalizedPoints,
  ) {
    final radius = math.max(strokeWidth * 0.58, size.width * 0.036);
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
      ..moveTo(w * 0.16, h * 0.40)
      ..lineTo(w * 0.68, h * 0.40)
      ..arcToPoint(
        Offset(w * 0.68, h * 0.22),
        radius: Radius.circular(w * 0.09),
        clockwise: false,
      );
    final p2 = Path()
      ..moveTo(w * 0.16, h * 0.58)
      ..lineTo(w * 0.78, h * 0.58)
      ..arcToPoint(
        Offset(w * 0.78, h * 0.76),
        radius: Radius.circular(w * 0.09),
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
