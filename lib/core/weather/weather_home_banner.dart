import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../colors.dart';
import '../radii.dart';
import 'weather_controller.dart';
import 'weather_icons.dart';
import 'weather_setting.dart';
import 'weather_sheet.dart';

/// 首页天气实况 Banner：展示天气图标、当前温度、今日温差与 `keypoint`。
///
/// - 受 [AppHomeWeatherBanner] 独立开关控制；
/// - 缓存超过 24 小时或无实况数据时自动隐藏，不展示过期温度，也不占留白；
/// - 点击弹出统一天气半屏并默认定位到今天。
class WeatherHomeBanner extends StatefulWidget {
  const WeatherHomeBanner({
    super.key,
    this.controller,
    this.enabledListenable,
    this.bottomSpacing = 8,
    this.showPlaceholderWhenEmpty = false,
    this.compact = false,
  });

  /// 为空时使用 [WeatherController.instance]。
  final WeatherController? controller;

  /// 为空时使用 [AppHomeWeatherBanner.instance]。
  final ValueListenable<bool>? enabledListenable;

  /// 展示时底部预留间距；隐藏时不占位。
  final double bottomSpacing;

  /// 无实时数据时是否展示占位态（供首页编辑态拖拽/删除使用）。
  final bool showPlaceholderWhenEmpty;

  /// 桌面概览标题行只展示实况摘要。
  final bool compact;

  @override
  State<WeatherHomeBanner> createState() => _WeatherHomeBannerState();
}

class _WeatherHomeBannerState extends State<WeatherHomeBanner> {
  WeatherController get _controller =>
      widget.controller ?? WeatherController.instance;

  ValueListenable<bool> get _enabledListenable =>
      widget.enabledListenable ?? AppHomeWeatherBanner.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_controller.ensureStarted());
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_controller, _enabledListenable]),
      builder: (context, _) {
        if (!_enabledListenable.value) {
          return const SizedBox.shrink();
        }
        if (!_controller.isRealtimeFresh) {
          if (!widget.showPlaceholderWhenEmpty) {
            return const SizedBox.shrink();
          }
          final palette = AppPalette.of(context);
          return Padding(
            padding: EdgeInsets.only(bottom: widget.bottomSpacing),
            child: Material(
              key: const Key('weather_home_banner'),
              color: palette.surface,
              borderRadius: BorderRadius.circular(AppRadii.of(context).card),
              clipBehavior: Clip.antiAlias,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 14,
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.wb_sunny_outlined,
                      size: 24,
                      color: palette.accent,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '校园天气',
                            style: TextStyle(
                              color: palette.titleText,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '暂无实时天气数据',
                            style: TextStyle(color: palette.hint, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }
        final data = _controller.data!;
        final realtime = data.realtime!;
        final today = _controller.todayDay;
        final palette = AppPalette.of(context);
        final skyconLabel = weatherSkyconLabel(realtime.skycon);
        if (widget.compact) {
          return TextButton.icon(
            onPressed: () => showWeatherSheet(context, controller: _controller),
            icon: WeatherIcon(
              skycon: realtime.skycon,
              color: palette.accent,
              size: 22,
            ),
            label: Text(
              [
                if (data.campus.isNotEmpty) data.campus,
                skyconLabel,
                '${realtime.temp.round()}°C',
              ].join('  '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, color: palette.labelText),
            ),
          );
        }
        final rangeText = (today?.tempMin != null && today?.tempMax != null)
            ? '${today!.tempMin!.round()}°~${today.tempMax!.round()}°'
            : null;
        final subtitle = realtime.keypoint.isNotEmpty
            ? realtime.keypoint
            : (data.campus.isNotEmpty ? data.campus : skyconLabel);

        return Padding(
          padding: EdgeInsets.only(bottom: widget.bottomSpacing),
          child: Material(
            key: const Key('weather_home_banner'),
            color: palette.surface,
            borderRadius: BorderRadius.circular(AppRadii.of(context).card),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => showWeatherSheet(context, controller: _controller),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    WeatherIcon(
                      skycon: realtime.skycon,
                      color: palette.accent,
                      size: 26,
                    ),
                    const SizedBox(width: 10),
                    Text(
                      '${realtime.temp.round()}°',
                      style: TextStyle(
                        color: palette.titleText,
                        fontSize: 22,
                        fontWeight: FontWeight.w600,
                        height: 1.05,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  skyconLabel,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: palette.titleText,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                              if (rangeText != null) ...[
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    rangeText,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: palette.hint,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: palette.labelText,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: palette.chevron,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
