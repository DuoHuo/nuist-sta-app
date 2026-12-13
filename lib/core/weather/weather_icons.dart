import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 彩云天气现象代码对应的中文名称。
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
        _drawMoon(canvas, size, paint);
      case 'PARTLY_CLOUDY_DAY':
        _drawSun(
          canvas,
          size,
          paint,
          center: Offset(size.width * 0.36, size.height * 0.34),
          radius: size.width * 0.14,
          rayLength: size.width * 0.07,
        );
        _drawCloud(
          canvas,
          size,
          paint,
          yOffset: size.height * 0.14,
          scale: 0.82,
          xOffset: size.width * 0.08,
        );
      case 'PARTLY_CLOUDY_NIGHT':
        _drawSmallMoon(canvas, size, paint);
        _drawCloud(
          canvas,
          size,
          paint,
          yOffset: size.height * 0.14,
          scale: 0.82,
          xOffset: size.width * 0.08,
        );
      case 'CLOUDY':
        _drawCloud(
          canvas,
          size,
          paint,
          yOffset: size.height * 0.08,
          scale: 0.96,
        );
      case 'LIGHT_RAIN':
        _drawCloud(
          canvas,
          size,
          paint,
          yOffset: -size.height * 0.06,
          scale: 0.86,
        );
        _drawRainDrops(canvas, size, paint, count: 2, heavy: false);
      case 'MODERATE_RAIN':
        _drawCloud(
          canvas,
          size,
          paint,
          yOffset: -size.height * 0.06,
          scale: 0.86,
        );
        _drawRainDrops(canvas, size, paint, count: 3, heavy: false);
      case 'HEAVY_RAIN':
      case 'STORM_RAIN':
        _drawCloud(
          canvas,
          size,
          paint,
          yOffset: -size.height * 0.08,
          scale: 0.86,
        );
        _drawRainDrops(canvas, size, paint, count: 3, heavy: true);
      case 'LIGHT_SNOW':
      case 'MODERATE_SNOW':
      case 'HEAVY_SNOW':
      case 'STORM_SNOW':
        _drawSnowflake(canvas, size, paint);
      case 'FOG':
      case 'LIGHT_HAZE':
      case 'MODERATE_HAZE':
      case 'HEAVY_HAZE':
      case 'DUST':
      case 'SAND':
        _drawFogLines(canvas, size, paint);
      case 'WIND':
        _drawWind(canvas, size, paint);
      default:
        _drawCloud(
          canvas,
          size,
          paint,
          yOffset: size.height * 0.08,
          scale: 0.92,
        );
    }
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

  void _drawMoon(Canvas canvas, Size size, Paint paint) {
    final w = size.width;
    final h = size.height;
    final path = Path()
      ..moveTo(w * 0.58, h * 0.18)
      ..arcToPoint(
        Offset(w * 0.82, h * 0.62),
        radius: Radius.circular(w * 0.33),
        largeArc: true,
        clockwise: false,
      )
      ..arcToPoint(
        Offset(w * 0.58, h * 0.18),
        radius: Radius.circular(w * 0.25),
        largeArc: false,
        clockwise: true,
      );
    canvas.drawPath(path, paint);
  }

  void _drawSmallMoon(Canvas canvas, Size size, Paint paint) {
    final w = size.width;
    final h = size.height;
    final path = Path()
      ..moveTo(w * 0.34, h * 0.18)
      ..arcToPoint(
        Offset(w * 0.52, h * 0.42),
        radius: Radius.circular(w * 0.18),
        largeArc: true,
        clockwise: false,
      )
      ..arcToPoint(
        Offset(w * 0.34, h * 0.18),
        radius: Radius.circular(w * 0.14),
        largeArc: false,
        clockwise: true,
      );
    canvas.drawPath(path, paint);
  }

  void _drawCloud(
    Canvas canvas,
    Size size,
    Paint paint, {
    double xOffset = 0,
    double yOffset = 0,
    double scale = 1.0,
  }) {
    final w = size.width * scale;
    final h = size.height * scale;
    final ox = (size.width - w) / 2 + xOffset;
    final oy = (size.height - h) / 2 + yOffset;
    final path = Path()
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
      );
    canvas.drawPath(path, paint);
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
    final xs = count == 2
        ? [w * 0.40, w * 0.62]
        : [w * 0.32, w * 0.50, w * 0.68];
    final yStart = h * 0.72;
    final yEnd = heavy ? h * 0.90 : h * 0.85;
    final slant = w * 0.06;
    for (final x in xs) {
      canvas.drawLine(Offset(x, yStart), Offset(x - slant, yEnd), paint);
    }
  }

  void _drawSnowflake(Canvas canvas, Size size, Paint paint) {
    final center = Offset(size.width * 0.5, size.height * 0.5);
    final r = math.min(size.width, size.height) * 0.36;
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

  void _drawFogLines(Canvas canvas, Size size, Paint paint) {
    final w = size.width;
    final h = size.height;
    canvas.drawLine(
      Offset(w * 0.18, h * 0.34),
      Offset(w * 0.82, h * 0.34),
      paint,
    );
    canvas.drawLine(
      Offset(w * 0.24, h * 0.52),
      Offset(w * 0.76, h * 0.52),
      paint,
    );
    canvas.drawLine(
      Offset(w * 0.18, h * 0.70),
      Offset(w * 0.66, h * 0.70),
      paint,
    );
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
