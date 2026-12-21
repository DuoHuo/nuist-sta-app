import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:nuist_sta_app/mini_apps/electricity/electricity_analytics.dart';
import 'package:nuist_sta_app/mini_apps/electricity/electricity_format.dart';
import 'package:nuist_sta_app/mini_apps/electricity/electricity_models.dart';

bool _isNiceStep(double step) {
  if (!step.isFinite || step <= 0) return false;
  final exp = (math.log(step) / math.ln10).floor();
  final base = step / math.pow(10, exp);
  const allowed = [1.0, 2.0, 5.0, 10.0];
  return allowed.any((m) => (base - m).abs() < 1e-6);
}

void main() {
  group('analyzeElectricityHistory 基础与边界', () {
    test('空历史返回空行与空指标', () {
      final res = analyzeElectricityHistory(
        const [],
        range: ElecHistoryRange.days7,
        now: DateTime(2026, 9, 20, 12, 0),
      );
      expect(res.dailyRows, isEmpty);
      expect(res.lineSegments, isEmpty);
      expect(res.defaultSelectedRow, isNull);
      expect(res.summary.totalHistoryCount, 0);
      expect(res.summary.recordedDays, 0);
      expect(res.summary.avgDailyUsage, isNull);
      expect(res.summary.estimatedDaysLeft, isNull);
      expect(res.summary.hasEarlierHistory, isFalse);
      expect(res.summary.hasNewerHistory, isFalse);
    });

    test('单条记录居中展示且不产生虚假耗电与预计天数', () {
      final t = DateTime(2026, 9, 20, 14, 30);
      final res = analyzeElectricityHistory(
        [ElecReading(time: t, kwh: 28.5)],
        range: ElecHistoryRange.days7,
        now: DateTime(2026, 9, 20, 18, 0),
      );
      expect(res.dailyRows, hasLength(1));
      final row = res.dailyRows.single;
      expect(row.endKwh, 28.5);
      expect(row.delta, isNull);
      expect(row.dailyBarUsage, isNull);
      expect(row.hasMultiple, isFalse);
      expect(res.chartDayCount, 1);
      expect(res.summary.recordedDays, 1);
      expect(res.summary.avgDailyUsage, isNull);
      expect(res.summary.estimatedDaysLeft, isNull);
      expect(res.summary.peakDailyUsage, isNull);
    });

    test('乱序输入按时间升序归并，同分钟多条不除零也不产生 NaN', () {
      final readings = [
        ElecReading(time: DateTime(2026, 9, 20, 10, 0), kwh: 46.0),
        ElecReading(time: DateTime(2026, 9, 20, 10, 0), kwh: 45.0),
        ElecReading(time: DateTime(2026, 9, 19, 10, 0), kwh: 50.0),
      ];
      final res = analyzeElectricityHistory(
        readings,
        range: ElecHistoryRange.days7,
        now: DateTime(2026, 9, 20, 12, 0),
      );
      expect(res.dailyRows, hasLength(2));
      final day2 = res.dailyRows.last;
      expect(day2.hasMultiple, isTrue);
      expect(day2.readings.first.reading.kwh, 46.0);
      expect(day2.readings.last.reading.kwh, 45.0);
      expect(day2.readings.last.elapsed, Duration.zero);
      expect(day2.consumedKwh, closeTo(5.0, 1e-6));
      expect(res.summary.avgDailyUsage, isNotNull);
      expect(res.summary.avgDailyUsage!.isFinite, isTrue);
      expect(res.summary.avgDailyUsage!, closeTo(5.0, 1e-6));
    });

    test('有效跨度不足 6 小时或无负向耗电时日均耗电为 null', () {
      final shortSpan = analyzeElectricityHistory([
        ElecReading(time: DateTime(2026, 9, 20, 10, 0), kwh: 30.0),
        ElecReading(time: DateTime(2026, 9, 20, 14, 0), kwh: 28.0),
      ], now: DateTime(2026, 9, 20, 18, 0));
      expect(shortSpan.summary.avgDailyUsage, isNull);
      expect(shortSpan.summary.estimatedDaysLeft, isNull);

      final flatSpan = analyzeElectricityHistory([
        ElecReading(time: DateTime(2026, 9, 19, 10, 0), kwh: 30.0),
        ElecReading(time: DateTime(2026, 9, 20, 10, 0), kwh: 30.0),
      ], now: DateTime(2026, 9, 20, 18, 0));
      expect(flatSpan.summary.avgDailyUsage, isNull);
      expect(flatSpan.dailyRows.last.dailyBarUsage, 0.0);
    });
  });

  group('耗电、充值、同日多次与跨缺失日算法', () {
    test('连续多天耗电正确汇总 KPI、单日最高与连续折线段', () {
      final readings = [
        ElecReading(time: DateTime(2026, 9, 17, 20, 0), kwh: 60.0),
        ElecReading(time: DateTime(2026, 9, 18, 20, 0), kwh: 56.0), // -4
        ElecReading(time: DateTime(2026, 9, 19, 20, 0), kwh: 48.0), // -8 (peak)
        ElecReading(time: DateTime(2026, 9, 20, 20, 0), kwh: 42.0), // -6
      ];
      final res = analyzeElectricityHistory(
        readings,
        range: ElecHistoryRange.days7,
        now: DateTime(2026, 9, 20, 21, 0),
      );
      expect(res.dailyRows, hasLength(4));
      expect(res.lineSegments, hasLength(1));
      expect(res.lineSegments.single.kind, ElecSegmentKind.normal);
      expect(res.lineSegments.single.points, hasLength(4));

      final s = res.summary;
      expect(s.totalConsumed, closeTo(18.0, 1e-6));
      expect(s.effectiveDays, closeTo(3.0, 1e-6));
      expect(s.avgDailyUsage, closeTo(6.0, 1e-6));
      expect(s.estimatedDaysLeft, closeTo(42.0 / 6.0, 1e-6));
      expect(s.peakDailyUsage, closeTo(8.0, 1e-6));
      expect(s.peakDate, DateTime(2026, 9, 19));
      expect(s.hasAnyRechargeInWindow, isFalse);
    });

    test('同日先耗电、后充值、再耗电：逐段汇总且日均剔除充值跳变段', () {
      final readings = [
        ElecReading(time: DateTime(2026, 9, 19, 20, 0), kwh: 46.0),
        ElecReading(time: DateTime(2026, 9, 20, 8, 0), kwh: 43.0), // -3 (12h)
        ElecReading(
          time: DateTime(2026, 9, 20, 12, 0),
          kwh: 143.0,
        ), // +100 (4h, skipped)
        ElecReading(time: DateTime(2026, 9, 20, 20, 0), kwh: 140.0), // -3 (8h)
      ];
      final res = analyzeElectricityHistory(
        readings,
        range: ElecHistoryRange.days7,
        now: DateTime(2026, 9, 20, 21, 0),
      );
      final day2 = res.dailyRows.last;
      expect(day2.hasMultiple, isTrue);
      expect(day2.hasRecharge, isTrue);
      expect(day2.readings, hasLength(3));
      expect(day2.readings[0].delta, closeTo(-3.0, 1e-6));
      expect(day2.readings[1].delta, closeTo(100.0, 1e-6));
      expect(day2.readings[1].isRecharge, isTrue);
      expect(day2.readings[2].delta, closeTo(-3.0, 1e-6));
      expect(day2.consumedKwh, closeTo(6.0, 1e-6));
      expect(day2.rechargeKwh, closeTo(100.0, 1e-6));
      expect(day2.delta, closeTo(94.0, 1e-6));
      expect(day2.dailyBarUsage, closeTo(6.0, 1e-6));

      final s = res.summary;
      expect(s.totalConsumed, closeTo(6.0, 1e-6));
      // 有效跨度为 12h + 8h = 20h，剔除了 4h 的充值跳变段。
      expect(s.effectiveDays, closeTo(20.0 / 24.0, 1e-6));
      expect(s.avgDailyUsage, closeTo(6.0 / (20.0 / 24.0), 1e-6));
      expect(s.totalRecharged, closeTo(100.0, 1e-6));
      expect(s.rechargeCount, 1);
      expect(s.hasAnyRechargeInWindow, isTrue);
      expect(res.lineSegments.single.kind, ElecSegmentKind.recharge);
    });

    test('纯充值日无观测耗电时 dailyBarUsage 为 null', () {
      final readings = [
        ElecReading(time: DateTime(2026, 9, 19, 12, 0), kwh: 12.0),
        ElecReading(time: DateTime(2026, 9, 20, 12, 0), kwh: 112.0),
      ];
      final res = analyzeElectricityHistory(
        readings,
        now: DateTime(2026, 9, 20, 18, 0),
      );
      expect(res.dailyRows.last.hasRecharge, isTrue);
      expect(res.dailyRows.last.dailyBarUsage, isNull);
    });

    test('欠费与跨零充值不做零值截断，最新余额 <= 0 时不估算可用天数', () {
      final overdue = analyzeElectricityHistory([
        ElecReading(time: DateTime(2026, 9, 19, 12, 0), kwh: 1.5),
        ElecReading(time: DateTime(2026, 9, 20, 12, 0), kwh: -2.5),
      ], now: DateTime(2026, 9, 20, 15, 0));
      expect(overdue.dailyRows.last.endKwh, -2.5);
      expect(overdue.dailyRows.last.delta, closeTo(-4.0, 1e-6));
      expect(overdue.dailyRows.last.consumedKwh, closeTo(4.0, 1e-6));
      expect(overdue.summary.avgDailyUsage, closeTo(4.0, 1e-6));
      expect(overdue.summary.isLatestDepleted, isTrue);
      expect(overdue.summary.estimatedDaysLeft, isNull);

      final crossZeroRecharge = analyzeElectricityHistory([
        ElecReading(time: DateTime(2026, 9, 19, 12, 0), kwh: -2.5),
        ElecReading(time: DateTime(2026, 9, 20, 12, 0), kwh: 97.5),
      ], now: DateTime(2026, 9, 20, 15, 0));
      expect(
        crossZeroRecharge.dailyRows.last.rechargeKwh,
        closeTo(100.0, 1e-6),
      );
      expect(crossZeroRecharge.summary.totalRecharged, closeTo(100.0, 1e-6));
      expect(crossZeroRecharge.summary.isLatestDepleted, isFalse);
    });

    test('跨缺失日保留真实 spanDays，不误算作单日峰值，折线标为 gap 段', () {
      final readings = [
        ElecReading(time: DateTime(2026, 9, 15, 12, 0), kwh: 80.0),
        ElecReading(time: DateTime(2026, 9, 18, 12, 0), kwh: 68.0), // 3天 -12
        ElecReading(time: DateTime(2026, 9, 19, 12, 0), kwh: 63.0), // 1天 -5
        ElecReading(time: DateTime(2026, 9, 20, 12, 0), kwh: 60.0), // 1天 -3
      ];
      final res = analyzeElectricityHistory(
        readings,
        range: ElecHistoryRange.days7,
        now: DateTime(2026, 9, 20, 18, 0),
      );
      final gapRow = res.dailyRows[1];
      expect(gapRow.spanDays, 3);
      expect(gapRow.isMultiDaySpan, isTrue);
      expect(gapRow.consumedKwh, closeTo(12.0, 1e-6));
      expect(gapRow.dailyBarUsage, closeTo(4.0, 1e-6));

      // 单日峰值应是 9-19 的 5 度，而不是 9-18 跨 3 天的 12 度。
      expect(res.summary.peakDailyUsage, closeTo(5.0, 1e-6));
      expect(res.summary.peakDate, DateTime(2026, 9, 19));

      // 有效跨度为 5 天，总耗电 20 度，日均 4 度。
      expect(res.summary.effectiveDays, closeTo(5.0, 1e-6));
      expect(res.summary.avgDailyUsage, closeTo(4.0, 1e-6));

      expect(res.lineSegments.map((s) => s.kind).toList(), [
        ElecSegmentKind.gap,
        ElecSegmentKind.normal,
      ]);
    });

    test('窗口前驱回溯：超长历史跨度不污染近 7 天日均与单日峰值', () {
      final readings = [
        ElecReading(time: DateTime(2026, 8, 1, 12, 0), kwh: 150.0),
        ElecReading(time: DateTime(2026, 9, 18, 12, 0), kwh: 30.0), // 距前驱 48 天
        ElecReading(time: DateTime(2026, 9, 19, 12, 0), kwh: 26.0), // -4
        ElecReading(time: DateTime(2026, 9, 20, 12, 0), kwh: 22.0), // -4
      ];
      final res = analyzeElectricityHistory(
        readings,
        range: ElecHistoryRange.days7,
        now: DateTime(2026, 9, 20, 18, 0),
      );
      expect(res.summary.hasEarlierHistory, isTrue);
      expect(res.dailyRows.first.spanDays, 48);
      expect(res.dailyRows.first.dailyBarUsage, closeTo(120.0 / 48.0, 1e-6));
      // 近 7 天 KPI 只计窗口内真实耗电，不被 48 天前的 120 度拉偏。
      expect(res.summary.totalConsumed, closeTo(8.0, 1e-6));
      expect(res.summary.avgDailyUsage, closeTo(4.0, 1e-6));
      expect(res.summary.peakDailyUsage, closeTo(4.0, 1e-6));
    });

    test('窗口前一日连续前驱正常衔接窗口首日耗电', () {
      final readings = [
        ElecReading(
          time: DateTime(2026, 9, 13, 12, 0),
          kwh: 50.0,
        ), // windowStart 前一日
        ElecReading(
          time: DateTime(2026, 9, 14, 12, 0),
          kwh: 46.0,
        ), // windowStart 当日
        ElecReading(time: DateTime(2026, 9, 20, 12, 0), kwh: 22.0),
      ];
      final res = analyzeElectricityHistory(
        readings,
        range: ElecHistoryRange.days7,
        now: DateTime(2026, 9, 20, 18, 0),
      );
      expect(res.windowStart, DateTime(2026, 9, 14));
      expect(res.dailyRows.first.spanDays, 1);
      expect(res.dailyRows.first.consumedKwh, closeTo(4.0, 1e-6));
      expect(res.summary.totalConsumed, closeTo(28.0, 1e-6));
      expect(res.summary.avgDailyUsage, closeTo(4.0, 1e-6));
    });
  });

  group('窗口翻页、未来时间戳与空窗', () {
    test('7 天翻页无重叠无遗漏，全部模式忽略翻页偏移', () {
      final readings = [
        ElecReading(time: DateTime(2026, 9, 1, 12, 0), kwh: 90.0),
        ElecReading(time: DateTime(2026, 9, 10, 12, 0), kwh: 60.0),
        ElecReading(time: DateTime(2026, 9, 20, 12, 0), kwh: 30.0),
      ];
      final p0 = analyzeElectricityHistory(
        readings,
        range: ElecHistoryRange.days7,
        periodOffset: 0,
        now: DateTime(2026, 9, 20, 15, 0),
      );
      expect(p0.windowStart, DateTime(2026, 9, 14));
      expect(p0.windowEnd, DateTime(2026, 9, 20));
      expect(p0.summary.hasEarlierHistory, isTrue);
      expect(p0.summary.hasNewerHistory, isFalse);

      final p1 = analyzeElectricityHistory(
        readings,
        range: ElecHistoryRange.days7,
        periodOffset: 1,
        now: DateTime(2026, 9, 20, 15, 0),
      );
      expect(p1.windowStart, DateTime(2026, 9, 7));
      expect(p1.windowEnd, DateTime(2026, 9, 13));
      expect(p1.dailyRows.single.date, DateTime(2026, 9, 10));
      expect(p1.summary.hasEarlierHistory, isTrue);
      expect(p1.summary.hasNewerHistory, isTrue);

      final all = analyzeElectricityHistory(
        readings,
        range: ElecHistoryRange.all,
        periodOffset: 3,
        now: DateTime(2026, 9, 20, 15, 0),
      );
      expect(all.periodOffset, 0);
      expect(all.dailyRows, hasLength(3));
      expect(all.summary.hasEarlierHistory, isFalse);
      expect(all.summary.hasNewerHistory, isFalse);
    });

    test('未来时间戳不被裁切，当前窗口无记录时保留 hasEarlierHistory', () {
      final future = analyzeElectricityHistory(
        [ElecReading(time: DateTime(2026, 9, 25, 12, 0), kwh: 40.0)],
        range: ElecHistoryRange.days7,
        now: DateTime(2026, 9, 20, 12, 0),
      );
      expect(future.windowEnd, DateTime(2026, 9, 25));
      expect(future.dailyRows, hasLength(1));

      final stale = analyzeElectricityHistory(
        [ElecReading(time: DateTime(2026, 9, 1, 12, 0), kwh: 40.0)],
        range: ElecHistoryRange.days7,
        now: DateTime(2026, 9, 20, 12, 0),
      );
      expect(stale.dailyRows, isEmpty);
      expect(stale.summary.totalHistoryCount, 1);
      expect(stale.summary.hasEarlierHistory, isTrue);
    });
  });

  group('computeNiceYAxis 与排序格式化', () {
    test('常规、负值、单值、全零与极大值均生成规整刻度', () {
      final cases = [
        (min: 12.0, max: 48.0, clamp: false),
        (min: -8.5, max: 14.2, clamp: false),
        (min: 25.0, max: 25.0, clamp: false),
        (min: 10.0, max: 10.0000001, clamp: false),
        (min: 0.0, max: 0.0, clamp: false),
        (min: 0.0, max: 0.0, clamp: true),
        (min: 0.0, max: 6.3, clamp: true),
        (min: 980.0, max: 1420.0, clamp: false),
        (min: 0.12, max: 0.48, clamp: true),
      ];
      for (final c in cases) {
        final scale = computeNiceYAxis(c.min, c.max, clampMinToZero: c.clamp);
        expect(scale.interval, greaterThan(0));
        expect(scale.maxY, greaterThan(scale.minY));
        expect(_isNiceStep(scale.interval), isTrue);
        expect(scale.minY, lessThanOrEqualTo(c.min + 1e-9));
        expect(scale.maxY, greaterThanOrEqualTo(c.max - 1e-9));
        if (c.clamp) expect(scale.minY, greaterThanOrEqualTo(0));
        expect(scale.ticks.length, greaterThanOrEqualTo(2));
      }

      final invalid = computeNiceYAxis(double.nan, double.infinity);
      expect(invalid.interval, greaterThan(0));
      expect(_isNiceStep(invalid.interval), isTrue);
      expect(invalid.maxY, greaterThan(invalid.minY));
    });

    test('跨缺失日首段充值后同日耗电不按缺失天数分摊，且 0.0 度不误判为欠费', () {
      final res = analyzeElectricityHistory(
        [
          ElecReading(time: DateTime(2026, 9, 10, 20, 0), kwh: 50.0),
          ElecReading(time: DateTime(2026, 9, 14, 8, 0), kwh: 150.0),
          ElecReading(time: DateTime(2026, 9, 14, 20, 0), kwh: 144.0),
        ],
        range: ElecHistoryRange.all,
        now: DateTime(2026, 9, 14, 21, 0),
      );
      final day14 = res.rowForDate(DateTime(2026, 9, 14))!;
      expect(day14.spanDays, 4);
      expect(day14.isMultiDaySpan, isTrue);
      expect(day14.isMultiDayUsageSpan, isFalse);
      expect(day14.dailyBarUsage, closeTo(6.0, 1e-6));

      final zeroRes = analyzeElectricityHistory([
        ElecReading(time: DateTime(2026, 9, 13, 20, 0), kwh: 4.0),
        ElecReading(time: DateTime(2026, 9, 14, 20, 0), kwh: 0.0),
      ], now: DateTime(2026, 9, 14, 21, 0));
      expect(zeroRes.summary.isLatestDepleted, isTrue);
      expect(zeroRes.summary.isLatestOverdue, isFalse);
      expect(zeroRes.summary.estimatedDaysLeft, isNull);
    });

    test('sortDailyRows 支持日期升降序与耗电降序', () {
      final res = analyzeElectricityHistory([
        ElecReading(time: DateTime(2026, 9, 17, 12, 0), kwh: 50.0),
        ElecReading(time: DateTime(2026, 9, 18, 12, 0), kwh: 47.0), // -3
        ElecReading(time: DateTime(2026, 9, 19, 12, 0), kwh: 39.0), // -8
        ElecReading(time: DateTime(2026, 9, 20, 12, 0), kwh: 35.0), // -4
      ], now: DateTime(2026, 9, 20, 15, 0));
      final desc = sortDailyRows(res.dailyRows, ElecTableSort.dateDesc);
      expect(desc.first.date, DateTime(2026, 9, 20));
      final asc = sortDailyRows(res.dailyRows, ElecTableSort.dateAsc);
      expect(asc.first.date, DateTime(2026, 9, 17));
      final byUsage = sortDailyRows(res.dailyRows, ElecTableSort.usageDesc);
      expect(byUsage.first.date, DateTime(2026, 9, 19));
      expect(byUsage.last.date, DateTime(2026, 9, 17));
    });

    test('格式化辅助函数正确处理正负零与星期', () {
      expect(formatKwh(23.40), '23.4');
      expect(formatKwh(-0.001), '0');
      expect(formatSignedKwh(100.0), '+100');
      expect(formatSignedKwh(-4.25), '-4.25');
      expect(formatSignedKwh(0.002), '0');
      expect(formatWeekdayShort(DateTime(2026, 9, 14)), '周一');
      expect(formatWeekdayShort(DateTime(2026, 9, 20)), '周日');
      expect(formatTimeHm(DateTime(2026, 9, 20, 9, 5)), '09:05');
    });
  });
}
