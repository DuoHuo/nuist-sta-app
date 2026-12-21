import 'package:flutter/material.dart';

import '../../core/colors.dart';
import '../../core/layout/adaptive_card_grid.dart';
import 'pu_models.dart';

/// 学习卡片与明细页共用的学时指标。
class PuHoursMetrics extends StatelessWidget {
  const PuHoursMetrics({super.key, required this.hours});

  /// 当前 PU 学时汇总；尚未获取时显示占位。
  final PuHours? hours;

  @override
  Widget build(BuildContext context) => AdaptiveCardGrid(
    maxColumns: 3,
    minItemWidth: MediaQuery.textScalerOf(context).scale(68),
    children: [
      _metric(context, '总学时', hours?.total),
      _metric(context, '活动学时', hours?.activity),
      _metric(context, '实践学时', hours?.practice),
    ],
  );

  Widget _metric(BuildContext context, String label, num? value) {
    final palette = AppPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${value ?? "--"}',
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w600,
            color: palette.titleText,
            height: 1.1,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(height: 3),
        Text(label, style: TextStyle(fontSize: 11, color: palette.labelText)),
      ],
    );
  }
}
