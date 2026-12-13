import 'dart:async';

import 'package:flutter/material.dart';

import '../colors.dart';
import '../ui/notice_banner.dart';
import 'weather_controller.dart';
import 'weather_models.dart';
import 'weather_sheet.dart';

/// 根据预警等级返回当前主题下的语义色；`level == null` 时按低打扰中性/蓝色兜底。
Color weatherAlertColor(AppPalette palette, WeatherAlertLevel? level) {
  switch (level) {
    case WeatherAlertLevel.red:
      return palette.danger;
    case WeatherAlertLevel.orange:
      return palette.warning;
    case WeatherAlertLevel.yellow:
      return palette.isDark ? const Color(0xFFFFD666) : const Color(0xFFD48806);
    case WeatherAlertLevel.blue:
    case null:
      return palette.accent;
  }
}

/// 气象预警提示条（供首页与课表页顶部共用，共享同一已关闭状态）。
///
/// 复用通用 [AppNoticeBanner]；点击整条打开统一天气半屏查看全部生效预警，
/// 点击关闭按 `alert.id` 本地持久化去重，首页与课表同步收起。
class WeatherAlertBanner extends StatelessWidget {
  const WeatherAlertBanner({
    super.key,
    this.controller,
    this.padding = EdgeInsets.zero,
  });

  /// 为空时使用 [WeatherController.instance]。
  final WeatherController? controller;

  /// 有预警展示时包裹在提示条外层的留白；无预警时不占位。
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final c = controller ?? WeatherController.instance;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final alerts = c.bannerAlerts;
        if (alerts.isEmpty) return const SizedBox.shrink();
        final top = alerts.first;
        final palette = AppPalette.of(context);
        final tone = weatherAlertColor(palette, top.level);
        final title = top.title.isNotEmpty ? top.title : '气象预警';
        final text = alerts.length > 1
            ? '$title（共 ${alerts.length} 条预警）'
            : title;
        final isSevere =
            top.level == WeatherAlertLevel.red ||
            top.level == WeatherAlertLevel.orange;
        return Padding(
          padding: padding,
          child: AppNoticeBanner(
            key: const Key('weather_alert_banner'),
            icon: Icons.warning_amber_rounded,
            iconColor: tone,
            borderColor: isSevere ? tone.withValues(alpha: 0.35) : null,
            text: text,
            closeTooltip: '关闭预警提示',
            closeKey: const Key('weather_alert_banner_close'),
            onTap: () => showWeatherSheet(context, controller: c),
            onClose: () => unawaited(c.dismissAlert(top.id)),
          ),
        );
      },
    );
  }
}
