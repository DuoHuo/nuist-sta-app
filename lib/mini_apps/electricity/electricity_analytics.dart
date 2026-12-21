import 'dart:math' as math;

import 'electricity_models.dart';

/// 电量变化判定容差：小于该值视为无明显波动，避免浮点噪声产生伪耗电/伪充值。
const double kElecDeltaEpsilon = 0.005;

/// 计算日均耗电所需的最小有效观测跨度。
const Duration kElecMinEffectiveSpan = Duration(hours: 6);

/// 计算预计可用天数所需的最小日均耗电（度/天）。
const double kElecMinAvgUsageForEstimate = 0.05;

/// 历史电量展示时间范围。
enum ElecHistoryRange {
  /// 近 7 天（支持按 7 天翻页）。
  days7,

  /// 近 30 天（支持按 30 天翻页）。
  days30,

  /// 全部已记录历史（不翻页）。
  all;

  /// 固定窗口天数；[all] 返回 `null`。
  int? get windowDays => switch (this) {
    ElecHistoryRange.days7 => 7,
    ElecHistoryRange.days30 => 30,
    ElecHistoryRange.all => null,
  };

  /// 分段选择器展示文案。
  String get label => switch (this) {
    ElecHistoryRange.days7 => '7天',
    ElecHistoryRange.days30 => '30天',
    ElecHistoryRange.all => '全部',
  };
}

/// 历史图表展示模式。
enum ElecChartMode {
  /// 剩余电量余额走势折线图。
  balance,

  /// 每日耗电柱状图。
  dailyUsage;

  /// 模式切换按钮文案。
  String get label => switch (this) {
    ElecChartMode.balance => '余额',
    ElecChartMode.dailyUsage => '日耗电',
  };
}

/// 余额折线相邻点连线的语义类型。
enum ElecSegmentKind {
  /// 相邻自然日连续耗电 / 平稳段。
  normal,

  /// 跨缺失日的连接段（`spanDays > 1`）。
  gap,

  /// 含充值的跳变段。
  recharge,
}

/// 历史明细表排序方式。
enum ElecTableSort {
  /// 日期降序（最新在前）。
  dateDesc,

  /// 日期升序（最早在前）。
  dateAsc,

  /// 日均耗电降序（耗电最多在前）。
  usageDesc,
}

/// 单条电量读数及其相对全量历史前一条读数的变化。
class ElecReadingEntry {
  const ElecReadingEntry({
    required this.reading,
    required this.previous,
    required this.delta,
    required this.elapsed,
  });

  /// 当前原始读数。
  final ElecReading reading;

  /// 全量历史按时间升序排列后的前一条读数；首条记录为 `null`。
  final ElecReading? previous;

  /// 相对前一条读数的余额差值（`curr - prev`）；首条记录为 `null`。
  final double? delta;

  /// 相对前一条读数的时间跨度；首条记录为 `null`。
  final Duration? elapsed;

  /// 本步是否为充值净增段。
  bool get isRecharge => delta != null && delta! > kElecDeltaEpsilon;

  /// 本步是否为有效耗电段。
  bool get isConsumption => delta != null && delta! < -kElecDeltaEpsilon;

  /// 本步耗电量（非负）。
  double get consumedKwh => isConsumption ? -delta! : 0.0;

  /// 本步充值净增量（非负）。
  double get rechargeKwh => isRecharge ? delta! : 0.0;
}

/// 按自然日汇总的历史明细行。
class ElecDailyRow {
  const ElecDailyRow({
    required this.date,
    required this.endKwh,
    required this.lastTime,
    required this.delta,
    required this.consumedKwh,
    required this.rechargeKwh,
    required this.spanDays,
    required this.hasPreviousDay,
    required this.readings,
  });

  /// 归属自然日（当地零点）。
  final DateTime date;

  /// 当日最后一条读数的剩余电量。
  final double endKwh;

  /// 当日最后一条读数的记录时刻。
  final DateTime lastTime;

  /// 较前一个有记录日的净变化；若为全量首日且当日多条记录，则为当日首尾差；首日单条为 `null`。
  final double? delta;

  /// 归属到当日的负向耗电累计（度，非负）。
  final double consumedKwh;

  /// 归属到当日的充值净增累计（度，非负）。
  final double rechargeKwh;

  /// 距离上一个有记录自然日的天数；全量首日为 `1`。
  final int spanDays;

  /// 是否存在更早的有记录自然日。
  final bool hasPreviousDay;

  /// 当日全部读数及逐笔变化（按时间升序）。
  final List<ElecReadingEntry> readings;

  /// 当日是否包含充值跳变。
  bool get hasRecharge => rechargeKwh > kElecDeltaEpsilon;

  /// 当日是否存在多条读数记录。
  bool get hasMultiple => readings.length > 1;

  /// 是否跨过缺失日（距上一有记录日超过 1 天）。
  bool get isMultiDaySpan => hasPreviousDay && spanDays > 1;

  /// 跨缺失日的首段是否实际为耗电段（用于区分跨天日均耗电与跨天充值后当日单日耗电）。
  bool get isMultiDayUsageSpan =>
      isMultiDaySpan && readings.isNotEmpty && readings.first.isConsumption;

  /// 柱状图展示用的日耗电值：
  /// - 跨缺失日首段为耗电时按 `consumedKwh / spanDays` 计算跨天日均；
  /// - 连续单日或跨天充值后的同日耗电直接取当日实际耗电 `consumedKwh`；
  /// - 纯充值日且无观测耗电时返回 `null`（由图表标注「含充值」）；
  /// - 首条孤立读数无法对比时返回 `null`。
  double? get dailyBarUsage {
    if (!hasPreviousDay && readings.length <= 1) return null;
    if (consumedKwh > kElecDeltaEpsilon) {
      return isMultiDayUsageSpan
          ? consumedKwh / math.max(1, spanDays)
          : consumedKwh;
    }
    if (hasRecharge) return null;
    return 0.0;
  }
}

/// 余额折线图的一段连线。
class ElecLineSegment {
  const ElecLineSegment({required this.kind, required this.points});

  /// 该段连线的语义类型。
  final ElecSegmentKind kind;

  /// 构成该段的按日节点（升序）。
  final List<ElecDailyRow> points;
}

/// 当前统计周期的 KPI 汇总指标。
class ElecPeriodSummary {
  const ElecPeriodSummary({
    required this.avgDailyUsage,
    required this.estimatedDaysLeft,
    required this.totalConsumed,
    required this.effectiveDays,
    required this.totalRecharged,
    required this.rechargeCount,
    required this.peakDailyUsage,
    required this.peakDate,
    required this.recordedDays,
    required this.hasAnyRechargeInWindow,
    required this.hasEarlierHistory,
    required this.hasNewerHistory,
    required this.latestKwh,
    required this.totalHistoryCount,
  });

  /// 周期日均耗电（度/天）；有效跨度不足 6 小时或无负向耗电时为 `null`。
  final double? avgDailyUsage;

  /// 预计可用天数；最新余额 `<= 0` 或无法估算日均耗电时为 `null`。
  final double? estimatedDaysLeft;

  /// 周期内有效耗电总和（度）。
  final double totalConsumed;

  /// 参与日均耗电计算的有效覆盖天数（已剔除充值跳变段）。
  final double effectiveDays;

  /// 周期内充值净增总量（度）。
  final double totalRecharged;

  /// 周期内检测到的充值次数。
  final int rechargeCount;

  /// 周期内连续单日最高耗电（度）；跨多日缺失段不计入单日峰值。
  final double? peakDailyUsage;

  /// 连续单日最高耗电对应的日期。
  final DateTime? peakDate;

  /// 周期内有记录的自然日数量。
  final int recordedDays;

  /// 周期内是否发生过充值。
  final bool hasAnyRechargeInWindow;

  /// 当前窗口起点之前是否还有更早历史。
  final bool hasEarlierHistory;

  /// 当前窗口之后是否还有更新周期可翻回。
  final bool hasNewerHistory;

  /// 全量历史最新一条读数的剩余电量（度）。
  final double? latestKwh;

  /// 全量历史记录条数。
  final int totalHistoryCount;

  /// 最新余额是否已欠费（`< 0`），与控制器 `isOverdue` 保持一致。
  bool get isLatestOverdue => latestKwh != null && latestKwh! < 0;

  /// 最新余额是否已欠费或归零（`<= 0`）。
  bool get isLatestDepleted => latestKwh != null && latestKwh! <= 0;
}

/// 一次周期分析的完整输出，统一供给折线图、柱状图、KPI 与明细表。
class ElecHistoryAnalysis {
  const ElecHistoryAnalysis({
    required this.range,
    required this.periodOffset,
    required this.windowStart,
    required this.windowEnd,
    required this.chartStartDay,
    required this.chartEndDay,
    required this.dailyRows,
    required this.lineSegments,
    required this.summary,
  });

  /// 当前选择的范围。
  final ElecHistoryRange range;

  /// 周期翻页偏移（`0` 为最新周期，`1` 为上一周期）。
  final int periodOffset;

  /// 当前统计窗口起日（含）。
  final DateTime windowStart;

  /// 当前统计窗口止日（含）。
  final DateTime windowEnd;

  /// 图表 X 轴起日（含）；新用户数据少时自动收紧以避免大面积左侧留白。
  final DateTime chartStartDay;

  /// 图表 X 轴止日（含）。
  final DateTime chartEndDay;

  /// 当前窗口内按日汇总行（日期升序）。
  final List<ElecDailyRow> dailyRows;

  /// 余额走势折线分段。
  final List<ElecLineSegment> lineSegments;

  /// 周期统计 KPI。
  final ElecPeriodSummary summary;

  /// 图表 X 轴总天数（至少为 1）。
  int get chartDayCount =>
      math.max(1, elecCalendarDaysBetween(chartStartDay, chartEndDay) + 1);

  /// 窗口内默认选中的日行（最新一条有数据的自然日）。
  ElecDailyRow? get defaultSelectedRow =>
      dailyRows.isEmpty ? null : dailyRows.last;

  /// 按自然日查找窗口内对应的日行。
  ElecDailyRow? rowForDate(DateTime? date) {
    if (date == null) return null;
    final target = _dayOf(date);
    for (final row in dailyRows) {
      if (row.date == target) return row;
    }
    return null;
  }
}

/// 规整后的纵轴刻度结果。
class ElecYAxisScale {
  const ElecYAxisScale({
    required this.minY,
    required this.maxY,
    required this.interval,
    required this.ticks,
  });

  /// 纵轴下限。
  final double minY;

  /// 纵轴上限（保证严格大于 [minY]）。
  final double maxY;

  /// 规整步长（1 / 2 / 5 × 10^n，保证严格大于 0）。
  final double interval;

  /// 从 [minY] 到 [maxY] 的所有主刻度值。
  final List<double> ticks;
}

/// 基于全量历史读数计算指定范围与偏移下的完整统计分析结果。
///
/// [now] 仅用于确定右边界基线（默认取 `DateTime.now()`），方便单测固定时钟。
ElecHistoryAnalysis analyzeElectricityHistory(
  List<ElecReading> readings, {
  ElecHistoryRange range = ElecHistoryRange.days7,
  int periodOffset = 0,
  DateTime? now,
}) {
  final today = _dayOf(now ?? DateTime.now());
  final effectiveOffset = range == ElecHistoryRange.all
      ? 0
      : math.max(0, periodOffset);

  if (readings.isEmpty) {
    final windowDays = range.windowDays;
    final windowStart = windowDays == null
        ? today
        : elecAddCalendarDays(today, -(windowDays - 1));
    return ElecHistoryAnalysis(
      range: range,
      periodOffset: effectiveOffset,
      windowStart: windowStart,
      windowEnd: today,
      chartStartDay: windowStart,
      chartEndDay: today,
      dailyRows: const [],
      lineSegments: const [],
      summary: const ElecPeriodSummary(
        avgDailyUsage: null,
        estimatedDaysLeft: null,
        totalConsumed: 0,
        effectiveDays: 0,
        totalRecharged: 0,
        rechargeCount: 0,
        peakDailyUsage: null,
        peakDate: null,
        recordedDays: 0,
        hasAnyRechargeInWindow: false,
        hasEarlierHistory: false,
        hasNewerHistory: false,
        latestKwh: null,
        totalHistoryCount: 0,
      ),
    );
  }

  // 稳定按时间升序排列：同一分钟内的多条记录保持原有顺序。
  final indexed = List<({int index, ElecReading reading})>.generate(
    readings.length,
    (i) => (index: i, reading: readings[i]),
  );
  indexed.sort((a, b) {
    final cmp = a.reading.time.compareTo(b.reading.time);
    return cmp != 0 ? cmp : a.index.compareTo(b.index);
  });
  final sorted = [for (final item in indexed) item.reading];

  final firstDay = _dayOf(sorted.first.time);
  final lastDay = _dayOf(sorted.last.time);
  // 右边界取 max(today, lastReadingDay)，防止未来时间戳或时钟回拨导致最新记录被裁切。
  final anchorEnd = lastDay.isAfter(today) ? lastDay : today;

  final DateTime windowStart;
  final DateTime windowEnd;
  final bool hasEarlierHistory;
  final bool hasNewerHistory;
  final windowDays = range.windowDays;
  if (windowDays == null) {
    windowStart = firstDay;
    windowEnd = anchorEnd;
    hasEarlierHistory = false;
    hasNewerHistory = false;
  } else {
    windowEnd = elecAddCalendarDays(anchorEnd, -(effectiveOffset * windowDays));
    windowStart = elecAddCalendarDays(windowEnd, -(windowDays - 1));
    hasEarlierHistory = firstDay.isBefore(windowStart);
    hasNewerHistory = effectiveOffset > 0;
  }

  // 第一遍：基于全量升序历史生成逐条变化记录，再按自然日分组汇总，保留真实跨天前驱。
  final allEntries = <ElecReadingEntry>[];
  ElecReading? prevReading;
  for (final r in sorted) {
    final double? delta = prevReading == null ? null : r.kwh - prevReading.kwh;
    final Duration? elapsed = prevReading == null
        ? null
        : r.time.difference(prevReading.time);
    allEntries.add(
      ElecReadingEntry(
        reading: r,
        previous: prevReading,
        delta: delta,
        elapsed: elapsed,
      ),
    );
    prevReading = r;
  }

  final groupedByDay = <DateTime, List<ElecReadingEntry>>{};
  final orderedDays = <DateTime>[];
  for (final entry in allEntries) {
    final day = _dayOf(entry.reading.time);
    final list = groupedByDay[day];
    if (list == null) {
      orderedDays.add(day);
      groupedByDay[day] = [entry];
    } else {
      list.add(entry);
    }
  }

  final allDailyRows = <ElecDailyRow>[];
  DateTime? prevDay;
  double? prevDayEndKwh;
  for (final day in orderedDays) {
    final dayEntries = groupedByDay[day]!;
    final last = dayEntries.last.reading;
    double consumed = 0.0;
    double recharged = 0.0;
    for (final entry in dayEntries) {
      consumed += entry.consumedKwh;
      recharged += entry.rechargeKwh;
    }
    final hasPrev = prevDay != null;
    final spanDays = hasPrev
        ? math.max(1, elecCalendarDaysBetween(prevDay, day))
        : 1;
    final double? dayDelta;
    if (prevDayEndKwh != null) {
      dayDelta = last.kwh - prevDayEndKwh;
    } else if (dayEntries.length > 1) {
      dayDelta = last.kwh - dayEntries.first.reading.kwh;
    } else {
      dayDelta = null;
    }
    allDailyRows.add(
      ElecDailyRow(
        date: day,
        endKwh: last.kwh,
        lastTime: last.time,
        delta: dayDelta,
        consumedKwh: consumed,
        rechargeKwh: recharged,
        spanDays: spanDays,
        hasPreviousDay: hasPrev,
        readings: List.unmodifiable(dayEntries),
      ),
    );
    prevDay = day;
    prevDayEndKwh = last.kwh;
  }

  // 过滤当前窗口内的自然日。
  final windowRows = [
    for (final row in allDailyRows)
      if (!row.date.isBefore(windowStart) && !row.date.isAfter(windowEnd)) row,
  ];

  // 窗口 KPI 汇总：允许前驱落在窗口前一日（正常衔接窗口首日），但排除跨越更早长缺失段的窗口外前驱，
  // 防止几十天前的跨度污染近 7/30 天周期耗电与日均耗电。
  final boundaryPrevCutoff = elecAddCalendarDays(windowStart, -1);
  double totalConsumed = 0.0;
  Duration effectiveDuration = Duration.zero;
  double totalRecharged = 0.0;
  int rechargeCount = 0;

  for (final row in windowRows) {
    for (final entry in row.readings) {
      final prev = entry.previous;
      final elapsed = entry.elapsed;
      if (prev == null || elapsed == null) continue;
      final prevEntryDay = _dayOf(prev.time);
      if (range != ElecHistoryRange.all &&
          prevEntryDay.isBefore(boundaryPrevCutoff)) {
        continue;
      }
      if (entry.isRecharge) {
        totalRecharged += entry.rechargeKwh;
        rechargeCount += 1;
        continue;
      }
      if (!elapsed.isNegative) {
        effectiveDuration += elapsed;
      }
      if (entry.isConsumption) {
        totalConsumed += entry.consumedKwh;
      }
    }
  }

  final effectiveDays = effectiveDuration.inSeconds / Duration.secondsPerDay;
  final double? avgDailyUsage =
      effectiveDuration >= kElecMinEffectiveSpan &&
          totalConsumed > kElecDeltaEpsilon &&
          effectiveDays > 0
      ? totalConsumed / effectiveDays
      : null;

  final latestKwh = sorted.last.kwh;
  final double? estimatedDaysLeft =
      latestKwh > 0 &&
          avgDailyUsage != null &&
          avgDailyUsage > kElecMinAvgUsageForEstimate
      ? latestKwh / avgDailyUsage
      : null;

  // 单日峰值仅统计连续单日（spanDays == 1），绝不把跨多日缺失段误当单日最高耗电。
  double? peakDailyUsage;
  DateTime? peakDate;
  for (final row in windowRows) {
    if (row.isMultiDaySpan) continue;
    if (row.consumedKwh <= kElecDeltaEpsilon) continue;
    if (peakDailyUsage == null || row.consumedKwh >= peakDailyUsage) {
      peakDailyUsage = row.consumedKwh;
      peakDate = row.date;
    }
  }

  // 确定图表 X 轴显示范围。
  final DateTime chartStartDay;
  final DateTime chartEndDay;
  if (windowRows.isEmpty) {
    chartStartDay = windowStart;
    chartEndDay = windowEnd;
  } else if (range == ElecHistoryRange.all) {
    chartStartDay = windowRows.first.date;
    chartEndDay = windowRows.last.date;
  } else if (!hasEarlierHistory && windowRows.first.date.isAfter(windowStart)) {
    chartStartDay = windowRows.first.date;
    chartEndDay = windowRows.length == 1 && !hasNewerHistory
        ? windowRows.single.date
        : (windowEnd.isBefore(windowRows.last.date)
              ? windowRows.last.date
              : windowEnd);
  } else {
    chartStartDay = windowStart;
    chartEndDay = windowEnd;
  }

  final segments = _buildLineSegments(windowRows);

  return ElecHistoryAnalysis(
    range: range,
    periodOffset: effectiveOffset,
    windowStart: windowStart,
    windowEnd: windowEnd,
    chartStartDay: chartStartDay,
    chartEndDay: chartEndDay,
    dailyRows: List.unmodifiable(windowRows),
    lineSegments: List.unmodifiable(segments),
    summary: ElecPeriodSummary(
      avgDailyUsage: avgDailyUsage,
      estimatedDaysLeft: estimatedDaysLeft,
      totalConsumed: totalConsumed,
      effectiveDays: effectiveDays,
      totalRecharged: totalRecharged,
      rechargeCount: rechargeCount,
      peakDailyUsage: peakDailyUsage,
      peakDate: peakDate,
      recordedDays: windowRows.length,
      hasAnyRechargeInWindow: rechargeCount > 0,
      hasEarlierHistory: hasEarlierHistory,
      hasNewerHistory: hasNewerHistory,
      latestKwh: latestKwh,
      totalHistoryCount: sorted.length,
    ),
  );
}

List<ElecLineSegment> _buildLineSegments(List<ElecDailyRow> rows) {
  if (rows.isEmpty) return const [];
  if (rows.length == 1) {
    final only = rows.single;
    return [
      ElecLineSegment(
        kind: only.hasRecharge
            ? ElecSegmentKind.recharge
            : ElecSegmentKind.normal,
        points: [only],
      ),
    ];
  }

  final segments = <ElecLineSegment>[];
  List<ElecDailyRow>? normalRun;

  void flushNormal() {
    if (normalRun != null && normalRun!.length >= 2) {
      segments.add(
        ElecLineSegment(
          kind: ElecSegmentKind.normal,
          points: List.unmodifiable(normalRun!),
        ),
      );
    }
    normalRun = null;
  }

  for (var i = 1; i < rows.length; i++) {
    final prev = rows[i - 1];
    final curr = rows[i];
    final dayGap = elecCalendarDaysBetween(prev.date, curr.date);
    final ElecSegmentKind kind;
    if (curr.hasRecharge || curr.endKwh - prev.endKwh > kElecDeltaEpsilon) {
      kind = ElecSegmentKind.recharge;
    } else if (dayGap > 1) {
      kind = ElecSegmentKind.gap;
    } else {
      kind = ElecSegmentKind.normal;
    }

    if (kind == ElecSegmentKind.normal) {
      if (normalRun == null) {
        normalRun = [prev, curr];
      } else {
        normalRun!.add(curr);
      }
    } else {
      flushNormal();
      segments.add(ElecLineSegment(kind: kind, points: [prev, curr]));
    }
  }
  flushNormal();
  return segments;
}

/// 按指定排序方式返回日明细副本。
List<ElecDailyRow> sortDailyRows(List<ElecDailyRow> rows, ElecTableSort sort) {
  final copy = List<ElecDailyRow>.of(rows);
  switch (sort) {
    case ElecTableSort.dateDesc:
      copy.sort((a, b) => b.date.compareTo(a.date));
    case ElecTableSort.dateAsc:
      copy.sort((a, b) => a.date.compareTo(b.date));
    case ElecTableSort.usageDesc:
      copy.sort((a, b) {
        final ua = a.dailyBarUsage ?? -1.0;
        final ub = b.dailyBarUsage ?? -1.0;
        final cmp = ub.compareTo(ua);
        return cmp != 0 ? cmp : b.date.compareTo(a.date);
      });
  }
  return copy;
}

/// 计算规整的纵轴范围与刻度（步长落在 `1 / 2 / 5 × 10^n`），确保 `interval > 0` 且 `maxY > minY`。
///
/// 当 [clampMinToZero] 为 `true`（如柱状图）时，下限不会低于 `0`。
ElecYAxisScale computeNiceYAxis(
  double minVal,
  double maxVal, {
  int targetTicks = 4,
  bool clampMinToZero = false,
}) {
  if (!minVal.isFinite || !maxVal.isFinite) {
    return const ElecYAxisScale(
      minY: 0,
      maxY: 10,
      interval: 2,
      ticks: [0, 2, 4, 6, 8, 10],
    );
  }

  var lo = math.min(minVal, maxVal);
  var hi = math.max(minVal, maxVal);
  final desiredSteps = math.max(2, targetTicks);

  // 处理单值、全相等或差值极小的场景，避免步长舍入归零。
  if ((hi - lo).abs() < 1e-4) {
    if (clampMinToZero && hi <= 0) {
      return const ElecYAxisScale(
        minY: 0,
        maxY: 4,
        interval: 1,
        ticks: [0, 1, 2, 3, 4],
      );
    }
    if (hi == 0) {
      return const ElecYAxisScale(
        minY: -2,
        maxY: 2,
        interval: 1,
        ticks: [-2, -1, 0, 1, 2],
      );
    }
    final half = math.max(2.0, hi.abs() * 0.15);
    lo = hi - half;
    hi = hi + half;
    if (clampMinToZero && lo < 0) lo = 0;
  } else {
    final pad = (hi - lo) * 0.08;
    lo = clampMinToZero ? math.max(0.0, lo - pad) : lo - pad;
    hi = hi + pad;
  }

  final rawRange = math.max(1e-4, hi - lo);
  final rawStep = rawRange / desiredSteps;
  final exponent = (math.log(rawStep) / math.ln10).floor();
  final magnitude = math.pow(10, exponent).toDouble();
  final residual = rawStep / magnitude;

  final double niceMultiplier;
  if (residual <= 1.0) {
    niceMultiplier = 1.0;
  } else if (residual <= 2.0) {
    niceMultiplier = 2.0;
  } else if (residual <= 5.0) {
    niceMultiplier = 5.0;
  } else {
    niceMultiplier = 10.0;
  }

  final interval = math.max(1e-6, _cleanFloat(niceMultiplier * magnitude));
  var niceMin = _cleanFloat((lo / interval).floor() * interval);
  if (clampMinToZero && niceMin < 0) niceMin = 0.0;
  var niceMax = _cleanFloat((hi / interval).ceil() * interval);
  if (niceMax <= niceMin) {
    niceMax = _cleanFloat(niceMin + interval);
  }

  final ticks = <double>[];
  final maxTickCount = 32;
  for (var i = 0; i <= maxTickCount; i++) {
    final v = _cleanFloat(niceMin + i * interval);
    if (v > niceMax + interval * 1e-4) break;
    ticks.add(v);
  }
  if (ticks.length < 2) {
    ticks
      ..clear()
      ..add(niceMin)
      ..add(niceMax);
  }

  return ElecYAxisScale(
    minY: niceMin,
    maxY: niceMax,
    interval: interval,
    ticks: List.unmodifiable(ticks),
  );
}

/// 计算两个自然日之间的历法天数差（通过 UTC 零点避免夏令时偏移）。
int elecCalendarDaysBetween(DateTime from, DateTime to) => DateTime.utc(
  to.year,
  to.month,
  to.day,
).difference(DateTime.utc(from.year, from.month, from.day)).inDays;

/// 按历法自然日偏移指定天数（避免夏令时增减小时数导致偏离零点）。
DateTime elecAddCalendarDays(DateTime day, int days) =>
    DateTime(day.year, day.month, day.day + days);

DateTime _dayOf(DateTime t) => DateTime(t.year, t.month, t.day);

double _cleanFloat(double value) {
  if (value.abs() < 1e-10) return 0.0;
  return double.parse(value.toStringAsFixed(6));
}
