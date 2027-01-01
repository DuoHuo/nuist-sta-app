import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/colors.dart';
import '../../core/radii.dart';
import 'electricity_analytics.dart';
import 'electricity_controller.dart';
import 'electricity_format.dart';

/// 周期统计 2×2 KPI 卡片 + 历史明细表格。
class ElectricityStatsSection extends StatefulWidget {
  const ElectricityStatsSection({
    super.key,
    required this.analysis,
    required this.selectedDate,
    required this.onSelectDate,
  });

  /// 当前周期的完整分析结果。
  final ElecHistoryAnalysis analysis;

  /// 当前选中的自然日（与上方图表双向高亮联动）。
  final DateTime? selectedDate;

  /// 点击明细行选中某天时的回调。
  final ValueChanged<DateTime> onSelectDate;

  @override
  State<ElectricityStatsSection> createState() =>
      _ElectricityStatsSectionState();
}

class _ElectricityStatsSectionState extends State<ElectricityStatsSection> {
  static const int _initialVisibleRows = 7;
  static const int _loadMoreStep = 15;

  ElecTableSort _sort = ElecTableSort.dateDesc;
  int _visibleCount = _initialVisibleRows;
  final Set<DateTime> _expandedDates = <DateTime>{};

  @override
  void didUpdateWidget(covariant ElectricityStatsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldA = oldWidget.analysis;
    final newA = widget.analysis;
    if (oldA.range != newA.range ||
        oldA.periodOffset != newA.periodOffset ||
        oldA.windowStart != newA.windowStart ||
        oldA.windowEnd != newA.windowEnd) {
      _visibleCount = _initialVisibleRows;
      _expandedDates.clear();
    }
  }

  void _toggleDateSort() {
    setState(() {
      _sort = _sort == ElecTableSort.dateDesc
          ? ElecTableSort.dateAsc
          : ElecTableSort.dateDesc;
    });
  }

  void _toggleUsageSort() {
    setState(() {
      _sort = _sort == ElecTableSort.usageDesc
          ? ElecTableSort.dateDesc
          : ElecTableSort.usageDesc;
    });
  }

  void _handleRowTap(ElecDailyRow row) {
    widget.onSelectDate(row.date);
    if (row.hasMultiple) {
      setState(() {
        if (!_expandedDates.remove(row.date)) {
          _expandedDates.add(row.date);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final analysis = widget.analysis;
    if (analysis.summary.totalHistoryCount == 0) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _KpiGrid(summary: analysis.summary),
        if (analysis.dailyRows.isNotEmpty) ...[
          const SizedBox(height: 12),
          _HistoryTableCard(
            analysis: analysis,
            sort: _sort,
            visibleCount: _visibleCount,
            selectedDate: widget.selectedDate,
            expandedDates: _expandedDates,
            onToggleDateSort: _toggleDateSort,
            onToggleUsageSort: _toggleUsageSort,
            onRowTap: _handleRowTap,
            onExpandMore: () => setState(() {
              _visibleCount += _loadMoreStep;
            }),
            onCollapse: () => setState(() {
              _visibleCount = _initialVisibleRows;
            }),
          ),
        ],
      ],
    );
  }
}

// ==================== 周期统计 2×2 KPI ====================

class _KpiGrid extends StatelessWidget {
  const _KpiGrid({required this.summary});

  final ElecPeriodSummary summary;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final elec = ElecColors.of(palette);

    // 1. 日均耗电
    final avgValue = summary.avgDailyUsage != null
        ? formatKwh(summary.avgDailyUsage!)
        : '--';
    final avgUnit = summary.avgDailyUsage != null ? '度/天' : null;
    final avgSubtitle = summary.avgDailyUsage != null
        ? '有效 ${summary.effectiveDays.toStringAsFixed(1)} 天'
        : '有效记录不足';

    // 2. 预计可用
    final String estValue;
    final String? estUnit;
    final Color estColor;
    final String estSubtitle;
    if (summary.isLatestOverdue) {
      estValue = '已欠费';
      estUnit = null;
      estColor = elec.danger;
      estSubtitle = '请尽快充值';
    } else if (summary.isLatestDepleted) {
      estValue = '0';
      estUnit = '天';
      estColor = elec.warningText;
      estSubtitle = '电量已用尽';
    } else if (summary.estimatedDaysLeft != null) {
      final days = summary.estimatedDaysLeft!;
      estValue = days >= 100
          ? '99+'
          : days >= 10
          ? days.round().toString()
          : days.toStringAsFixed(1);
      estUnit = '天';
      estColor = days < 3 ? elec.warningText : palette.titleText;
      estSubtitle = '按当前周期估算';
    } else {
      estValue = '--';
      estUnit = null;
      estColor = palette.hint;
      estSubtitle = '暂无法估算';
    }

    // 3. 周期耗电
    final hasConsumed = summary.totalConsumed > kElecDeltaEpsilon;
    final consumedValue = hasConsumed ? formatKwh(summary.totalConsumed) : '--';
    final consumedUnit = hasConsumed ? '度' : null;
    final consumedSubtitle = summary.recordedDays > 0
        ? '已记录 ${summary.recordedDays} 天'
        : '当前区间无记录';

    // 4. 充值回升 / 单日最高 / 已记录天数
    final String fourthLabel;
    final String fourthValue;
    final String? fourthUnit;
    final Color fourthColor;
    final String fourthSubtitle;
    if (summary.hasAnyRechargeInWindow) {
      fourthLabel = '充值回升';
      fourthValue = '+${formatKwh(summary.totalRecharged)}';
      fourthUnit = '度';
      fourthColor = palette.success;
      fourthSubtitle = '共 ${summary.rechargeCount} 次充值';
    } else if (summary.peakDailyUsage != null && summary.peakDate != null) {
      fourthLabel = '单日最高';
      fourthValue = formatKwh(summary.peakDailyUsage!);
      fourthUnit = '度';
      fourthColor = palette.titleText;
      fourthSubtitle =
          '${formatMonthDay(summary.peakDate!)} ${formatWeekdayShort(summary.peakDate!)}';
    } else {
      fourthLabel = '已记录天数';
      fourthValue = '${summary.recordedDays}';
      fourthUnit = '天';
      fourthColor = palette.titleText;
      fourthSubtitle = '当前统计区间';
    }

    return Column(
      children: [
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _KpiTile(
                  label: '日均耗电',
                  value: avgValue,
                  unit: avgUnit,
                  valueColor: summary.avgDailyUsage != null
                      ? palette.titleText
                      : palette.hint,
                  subtitle: avgSubtitle,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _KpiTile(
                  label: '预计可用',
                  value: estValue,
                  unit: estUnit,
                  valueColor: estColor,
                  subtitle: estSubtitle,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _KpiTile(
                  label: '周期耗电',
                  value: consumedValue,
                  unit: consumedUnit,
                  valueColor: hasConsumed ? palette.titleText : palette.hint,
                  subtitle: consumedSubtitle,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _KpiTile(
                  label: fourthLabel,
                  value: fourthValue,
                  unit: fourthUnit,
                  valueColor: fourthColor,
                  subtitle: fourthSubtitle,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _KpiTile extends StatelessWidget {
  const _KpiTile({
    required this.label,
    required this.value,
    required this.valueColor,
    required this.subtitle,
    this.unit,
  });

  final String label;
  final String value;
  final String? unit;
  final Color valueColor;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppRadii.of(context).card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: palette.hint),
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 160),
              switchInCurve: Curves.easeOutCubic,
              // 仅渲染新数值，避免旧新数字在默认居中 Stack 里叠层产生残影与抖动。
              layoutBuilder: (currentChild, _) =>
                  currentChild ?? const SizedBox.shrink(),
              child: Text.rich(
                key: ValueKey('$value|${unit ?? ''}'),
                TextSpan(
                  children: [
                    TextSpan(
                      text: value,
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: valueColor,
                        height: 1.15,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    if (unit != null)
                      TextSpan(
                        text: ' $unit',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w400,
                          color: palette.labelText,
                        ),
                      ),
                  ],
                ),
                maxLines: 1,
                softWrap: false,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              color: palette.hint,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

// ==================== 历史明细表格 ====================

class _HistoryTableCard extends StatelessWidget {
  const _HistoryTableCard({
    required this.analysis,
    required this.sort,
    required this.visibleCount,
    required this.selectedDate,
    required this.expandedDates,
    required this.onToggleDateSort,
    required this.onToggleUsageSort,
    required this.onRowTap,
    required this.onExpandMore,
    required this.onCollapse,
  });

  final ElecHistoryAnalysis analysis;
  final ElecTableSort sort;
  final int visibleCount;
  final DateTime? selectedDate;
  final Set<DateTime> expandedDates;
  final VoidCallback onToggleDateSort;
  final VoidCallback onToggleUsageSort;
  final ValueChanged<ElecDailyRow> onRowTap;
  final VoidCallback onExpandMore;
  final VoidCallback onCollapse;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final sorted = sortDailyRows(analysis.dailyRows, sort);
    final shownCount = math.min(visibleCount, sorted.length);
    final shownRows = sorted.take(shownCount).toList(growable: false);
    final remaining = sorted.length - shownCount;
    final canCollapse =
        sorted.length > _ElectricityStatsSectionState._initialVisibleRows &&
        shownCount > _ElectricityStatsSectionState._initialVisibleRows;
    final crossesYear =
        analysis.dailyRows.first.date.year != analysis.dailyRows.last.date.year;

    final dateSortLabel = sort == ElecTableSort.dateAsc
        ? '日期 ↑'
        : sort == ElecTableSort.dateDesc
        ? '日期 ↓'
        : '日期';
    final usageSortLabel = sort == ElecTableSort.usageDesc ? '耗电 ↓' : '耗电';

    return Container(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppRadii.of(context).card),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '历史明细',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: palette.titleText,
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _SortButton(
                      label: dateSortLabel,
                      active:
                          sort == ElecTableSort.dateDesc ||
                          sort == ElecTableSort.dateAsc,
                      onTap: onToggleDateSort,
                    ),
                    const SizedBox(width: 6),
                    _SortButton(
                      label: usageSortLabel,
                      active: sort == ElecTableSort.usageDesc,
                      onTap: onToggleUsageSort,
                    ),
                  ],
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Row(
              children: [
                Expanded(
                  flex: 4,
                  child: Text(
                    '日期',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: palette.hint),
                  ),
                ),
                Expanded(
                  flex: 3,
                  child: Text(
                    '剩余',
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: palette.hint),
                  ),
                ),
                Expanded(
                  flex: 4,
                  child: Text(
                    '较前次',
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: palette.hint),
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: palette.rowDivider),
          for (var i = 0; i < shownRows.length; i++) ...[
            if (i > 0)
              Padding(
                padding: const EdgeInsets.only(left: 16),
                child: Divider(height: 1, color: palette.rowDivider),
              ),
            _DailyTableRow(
              row: shownRows[i],
              selected:
                  selectedDate != null &&
                  shownRows[i].date ==
                      DateTime(
                        selectedDate!.year,
                        selectedDate!.month,
                        selectedDate!.day,
                      ),
              expanded: expandedDates.contains(shownRows[i].date),
              crossesYear: crossesYear,
              onTap: () => onRowTap(shownRows[i]),
            ),
          ],
          if (remaining > 0 || canCollapse) ...[
            Divider(height: 1, color: palette.rowDivider),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                children: [
                  if (remaining > 0)
                    TextButton(
                      onPressed: onExpandMore,
                      child: Text('展开更多（剩余 $remaining 天）'),
                    ),
                  if (canCollapse)
                    TextButton(onPressed: onCollapse, child: const Text('收起')),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SortButton extends StatelessWidget {
  const _SortButton({
    required this.label,
    required this.active,
    required this.onTap,
  });

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Material(
      color: active ? palette.accent.withValues(alpha: 0.12) : palette.pageBg,
      borderRadius: BorderRadius.circular(6),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Text(
            label,
            softWrap: false,
            style: TextStyle(
              fontSize: 11,
              fontWeight: active ? FontWeight.w600 : FontWeight.w400,
              color: active ? palette.accent : palette.labelText,
            ),
          ),
        ),
      ),
    );
  }
}

class _DailyTableRow extends StatelessWidget {
  const _DailyTableRow({
    required this.row,
    required this.selected,
    required this.expanded,
    required this.crossesYear,
    required this.onTap,
  });

  final ElecDailyRow row;
  final bool selected;
  final bool expanded;
  final bool crossesYear;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final elec = ElecColors.of(palette);

    final balanceColor = row.endKwh < 0
        ? elec.danger
        : row.endKwh < ElectricityController.lowKwhThreshold
        ? elec.warningText
        : palette.titleText;

    final dateLabel = crossesYear
        ? '${(row.date.year % 100).toString().padLeft(2, '0')}-${formatMonthDay(row.date)}'
        : formatMonthDay(row.date);
    final weekday = formatWeekdayShort(row.date);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: selected
              ? palette.accent.withValues(alpha: 0.08)
              : Colors.transparent,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    flex: 4,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          dateLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: selected
                                ? FontWeight.w600
                                : FontWeight.w500,
                            color: palette.titleText,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(height: 2),
                        Wrap(
                          spacing: 4,
                          runSpacing: 2,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              weekday,
                              style: TextStyle(
                                fontSize: 11,
                                color: palette.hint,
                              ),
                            ),
                            if (row.hasMultiple)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: palette.pageBg,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  '×${row.readings.length} ${expanded ? '▴' : '▾'}',
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: palette.labelText,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    flex: 3,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Text(
                        '${formatKwh(row.endKwh)} 度',
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: balanceColor,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(flex: 4, child: _DeltaCell(row: row)),
                ],
              ),
            ),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: row.hasMultiple && expanded
              ? _IntradayDetailList(row: row)
              : const SizedBox.shrink(),
        ),
      ],
    );
  }
}

class _DeltaCell extends StatelessWidget {
  const _DeltaCell({required this.row});

  final ElecDailyRow row;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);

    if (row.hasRecharge) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: palette.success.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    '充值',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: palette.success,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Text(
                  '+${formatKwh(row.rechargeKwh)}',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: palette.success,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          if (row.consumedKwh > kElecDeltaEpsilon) ...[
            const SizedBox(height: 2),
            Text(
              '耗 ${formatKwh(row.consumedKwh)} 度',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10,
                color: palette.hint,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ] else if (row.isMultiDaySpan) ...[
            const SizedBox(height: 2),
            Text(
              '跨 ${row.spanDays} 天',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 10, color: palette.hint),
            ),
          ],
        ],
      );
    }

    if (row.delta == null) {
      return Text(
        '--',
        textAlign: TextAlign.right,
        style: TextStyle(fontSize: 12, color: palette.hint),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerRight,
          child: Text(
            '${formatSignedKwh(row.delta!)} 度',
            maxLines: 1,
            softWrap: false,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: palette.labelText,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
        if (row.isMultiDaySpan) ...[
          const SizedBox(height: 2),
          Text(
            '跨 ${row.spanDays} 天',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 10, color: palette.hint),
          ),
        ],
      ],
    );
  }
}

class _IntradayDetailList extends StatelessWidget {
  const _IntradayDetailList({required this.row});

  final ElecDailyRow row;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      color: palette.pageBg,
      padding: const EdgeInsets.fromLTRB(24, 6, 16, 8),
      child: Column(
        children: [
          for (var i = 0; i < row.readings.length; i++) ...[
            if (i > 0) Divider(height: 10, color: palette.rowDivider),
            _IntradaySubRow(entry: row.readings[i]),
          ],
        ],
      ),
    );
  }
}

class _IntradaySubRow extends StatelessWidget {
  const _IntradaySubRow({required this.entry});

  final ElecReadingEntry entry;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final String deltaText;
    final Color deltaColor;
    if (entry.delta == null) {
      deltaText = '首条';
      deltaColor = palette.hint;
    } else if (entry.isRecharge) {
      deltaText = '充值 +${formatKwh(entry.rechargeKwh)}';
      deltaColor = palette.success;
    } else {
      deltaText = '${formatSignedKwh(entry.delta!)} 度';
      deltaColor = palette.labelText;
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: Text(
              formatTimeHm(entry.reading.time),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                color: palette.hint,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          Expanded(
            flex: 4,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(
                '${formatKwh(entry.reading.kwh)} 度',
                maxLines: 1,
                softWrap: false,
                style: TextStyle(
                  fontSize: 11,
                  color: palette.titleText,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            flex: 4,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(
                deltaText,
                maxLines: 1,
                softWrap: false,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: entry.isRecharge
                      ? FontWeight.w600
                      : FontWeight.w400,
                  color: deltaColor,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
