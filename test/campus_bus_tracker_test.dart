import 'dart:async';

// ignore: depend_on_referenced_packages
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nuist_sta_app/mini_apps/campus_bus/campus_bus_api.dart';
import 'package:nuist_sta_app/mini_apps/campus_bus/campus_bus_controller.dart';
import 'package:nuist_sta_app/mini_apps/campus_bus/campus_bus_fonts.dart';
import 'package:nuist_sta_app/mini_apps/campus_bus/campus_bus_models.dart';
import 'package:nuist_sta_app/mini_apps/campus_bus/campus_bus_route_data.dart';
import 'package:nuist_sta_app/mini_apps/campus_bus/campus_bus_tracker.dart';
import 'package:nuist_sta_app/mini_apps/campus_bus/campus_bus_tracker_models.dart';

void main() {
  group('CampusBusTracker 核心追踪与预测', () {
    test('环路几何投影、离线/越界与非法坐标过滤', () {
      final tracker = CampusBusTracker();
      expect(tracker.loopTotalMeters, inInclusiveRange(3400.0, 4400.0));

      for (var i = 0; i < campusBusRegularTopologyStations.length; i++) {
        final p = tracker.project(stationPoint(i));
        expect(p.crossTrackMeters, lessThan(1));
        expect(p.segmentIndex, i);
        expect(p.segmentFraction, closeTo(0, 1e-9));
      }

      final mid = tracker.project(pointOnSegment(3, 0.5));
      expect(mid.segmentIndex, 3);
      expect(mid.segmentFraction, closeTo(0.5, 1e-9));

      final base = pointOnSegment(2, 0.45);
      final nearEdge = offsetSouth(base, 140);
      final far = offsetSouth(base, 230);
      final invalid = const CampusBusGeoPoint(
        longitude: double.nan,
        latitude: 0,
      );

      final tracked = tracker.update([
        makeVehicle('offline', base, online: false),
        makeVehicle('far', far),
        makeVehicle('invalid', invalid),
        makeVehicle('edge', nearEdge),
        makeVehicle('online', base),
      ], now: timeAt(0));

      expect(tracked.map((v) => v.id).toList(), ['edge', 'online']);
      expect(tracker.project(invalid).isOnLoop, isFalse);
    });

    test('首帧航向、连续位移及跨接缝方向判定', () {
      final pt = pointOnSegment(4, 0.4);
      final tangent = CampusBusTracker().project(pt).clockwiseTangentDeg;
      final inner = CampusBusTracker().update([
        makeVehicle('inner', pt, heading: tangent),
      ], now: timeAt(0)).single;
      final outer = CampusBusTracker().update([
        makeVehicle('outer', pt, heading: tangent + 180),
      ], now: timeAt(0)).single;
      final unknown = CampusBusTracker().update([
        makeVehicle('unknown', pt, heading: tangent + 90),
      ], now: timeAt(0)).single;

      expect(inner.direction, CampusBusLoopDirection.inner);
      expect(outer.direction, CampusBusLoopDirection.outer);
      expect(unknown.direction, CampusBusLoopDirection.unknown);
      expect(unknown.upcomingStations, isEmpty);

      // 跨 13 -> 0 环路接缝连续顺/逆时针位移
      final cwTracker = CampusBusTracker();
      TrackedCampusBus? cw;
      for (final (i, p) in [
        pointOnSegment(13, 0.8),
        pointOnSegment(13, 0.98),
        pointOnSegment(0, 0.16),
      ].indexed) {
        cw = cwTracker.update([
          makeVehicle('cw', p, heading: 90, speedKmh: 18),
        ], now: timeAt(i * 3)).single;
      }

      final ccwTracker = CampusBusTracker();
      TrackedCampusBus? ccw;
      for (final (i, p) in [
        pointOnSegment(0, 0.2),
        pointOnSegment(0, 0.02),
        pointOnSegment(13, 0.82),
      ].indexed) {
        ccw = ccwTracker.update([
          makeVehicle('ccw', p, heading: 270, speedKmh: 18),
        ], now: timeAt(i * 3)).single;
      }

      expect(cw?.direction, CampusBusLoopDirection.inner);
      expect(ccw?.direction, CampusBusLoopDirection.outer);
    });

    test('停站航向抖动锁定、单次反向毛刺拦截与持续反向翻转', () {
      final tracker = CampusBusTracker();
      final start = pointOnSegment(3, 0.5);
      final tangent = tracker.project(start).clockwiseTangentDeg;

      tracker.update([
        makeVehicle('bus', start, heading: tangent, speedKmh: 18),
      ], now: timeAt(0));
      // 停站 GPS 反向毛刺不翻转
      final parkedJitter = tracker.update([
        makeVehicle('bus', start, heading: tangent + 180, speedKmh: 0),
      ], now: timeAt(3)).single;
      expect(parkedJitter.direction, CampusBusLoopDirection.inner);

      // 行驶中单次反向航向不翻转
      final singleSpike = tracker.update([
        makeVehicle(
          'bus',
          pointOnSegment(3, 0.51),
          heading: tangent + 180,
          speedKmh: 18,
        ),
      ], now: timeAt(6)).single;
      expect(singleSpike.direction, CampusBusLoopDirection.inner);

      // 连续反向移动 >= 25m 后确认翻转
      tracker.update([
        makeVehicle(
          'bus',
          pointOnSegment(3, 0.44),
          heading: tangent + 180,
          speedKmh: 18,
        ),
      ], now: timeAt(9));
      final flipped = tracker.update([
        makeVehicle(
          'bus',
          pointOnSegment(3, 0.30),
          heading: tangent + 180,
          speedKmh: 18,
        ),
      ], now: timeAt(12)).single;
      expect(flipped.direction, CampusBusLoopDirection.outer);
    });

    test('车速优先接口值、GPS 估算抗跳变与高峰线巡航越站推断', () {
      final api = CampusBusTracker().update([
        makeVehicle('api', pointOnSegment(4, 0.3), speedKmh: 21.5),
      ], now: timeAt(0)).single;
      expect(api.speedKmh, 21.5);
      expect(api.speedEstimated, isFalse);

      final estTracker = CampusBusTracker();
      estTracker.update([
        makeVehicle('est', pointOnSegment(3, 0.2)),
      ], now: timeAt(0));
      final est = estTracker.update([
        makeVehicle('est', pointOnSegment(3, 0.32)),
      ], now: timeAt(6)).single;
      expect(est.speedEstimated, isTrue);
      expect(est.speedKmh, inExclusiveRange(0, 60));

      final jumpTracker = CampusBusTracker();
      jumpTracker.update([
        makeVehicle('jump', pointOnSegment(4, 0.1)),
      ], now: timeAt(0));
      final jumped = jumpTracker.update([
        makeVehicle('jump', pointOnSegment(4, 0.8)),
      ], now: timeAt(2)).single;
      expect(jumped.speedKmh, 0);

      // 高峰窗口内高速直过非高峰小站（气象谷）推断为疑似高峰线
      final peakTracker = CampusBusTracker();
      final smallStop = stationPoint(2);
      peakTracker.update([
        makeVehicle(
          'peak',
          smallStop,
          heading: peakTracker.project(smallStop).clockwiseTangentDeg,
          speedKmh: 18,
        ),
      ], now: DateTime(2026, 6, 1, 7, 30));
      peakTracker.update([
        makeVehicle('peak', pointOnSegment(2, 0.12), speedKmh: 18),
      ], now: DateTime(2026, 6, 1, 7, 30, 4));
      final passed = peakTracker.update([
        makeVehicle('peak', pointOnSegment(2, 0.25), speedKmh: 18),
      ], now: DateTime(2026, 6, 1, 7, 30, 8)).single;
      expect(passed.lineKind, CampusBusLineKind.suspectedPeak);
    });

    test('到站 ETA、不对称站点捕获释放与分方向到站汇总排序', () {
      final tracker = CampusBusTracker();
      final p0 = pointOnSegment(0, 0.5);
      final enRoute = tracker.update([
        makeVehicle(
          'eta',
          p0,
          heading: tracker.project(p0).clockwiseTangentDeg,
          speedKmh: 12,
        ),
      ], now: timeAt(0)).single;
      expect(enRoute.currentSegmentLengthMeters, inInclusiveRange(150, 200));
      final target = enRoute.upcomingStations.singleWhere(
        (e) => e.station.id == campusBusTopologyStations[2].id,
      );
      expect(target.intermediateStops, 1);
      expect(
        target.eta.inSeconds,
        (target.distanceMeters / (13.8 / 3.6)).round() +
            kCampusBusStopDwellSeconds,
      );

      final stopPt = stationPoint(1);
      final stopDeg = CampusBusTracker().project(stopPt).clockwiseTangentDeg;
      final docked = CampusBusTracker().update([
        makeVehicle('docked', stopPt, heading: stopDeg, speedKmh: 0),
      ], now: timeAt(0)).single;
      expect(docked.isArrivingAtStation, isTrue);
      expect(docked.dockedStationId, campusBusTopologyStations[1].id);
      expect(docked.nextStation?.eta, Duration.zero);

      // 不对称捕获：站前 ~16m 低速进站锁定、高速直过不锁；站后 ~18m 或加速离站立即释放
      final approach16m = pointOnSegment(0, 0.91);
      final approachDeg = CampusBusTracker()
          .project(approach16m)
          .clockwiseTangentDeg;
      final slowApproach = CampusBusTracker().update([
        makeVehicle('slow', approach16m, heading: approachDeg, speedKmh: 9),
      ], now: timeAt(0)).single;
      expect(slowApproach.dockedStationId, campusBusTopologyStations[1].id);

      final fastPass = CampusBusTracker().update([
        makeVehicle('fast', approach16m, heading: approachDeg, speedKmh: 18),
      ], now: timeAt(0)).single;
      expect(fastPass.dockedStationId, isNull);

      final departed18m = pointOnSegment(1, 0.05);
      final departedDeg = CampusBusTracker()
          .project(departed18m)
          .clockwiseTangentDeg;
      final releasedByDist = CampusBusTracker().update([
        makeVehicle('dep1', departed18m, heading: departedDeg, speedKmh: 6),
      ], now: timeAt(0)).single;
      expect(releasedByDist.dockedStationId, isNull);

      final departed9m = pointOnSegment(1, 0.025);
      final releasedBySpeed = CampusBusTracker().update([
        makeVehicle('dep2', departed9m, heading: departedDeg, speedKmh: 14),
      ], now: timeAt(0)).single;
      expect(releasedBySpeed.dockedStationId, isNull);

      TrackedCampusBus trackOne(String id, int seg, double frac, bool inner) {
        final t = CampusBusTracker();
        final pt = pointOnSegment(seg, frac);
        final deg = t.project(pt).clockwiseTangentDeg + (inner ? 0 : 180);
        return t.update([
          makeVehicle(id, pt, heading: deg),
        ], now: timeAt(0)).single;
      }

      final fleet = [
        trackOne('inner-far', 13, 0.3, true),
        trackOne('inner-near', 13, 0.7, true),
        trackOne('outer-far', 0, 0.7, false),
        trackOne('outer-near', 0, 0.25, false),
      ];
      final summary = CampusBusTracker().arrivalsForStation(
        campusBusTopologyStations[0].id,
        fleet,
      );
      expect(summary.innerArrivals.map((i) => i.shuttle.id), [
        'inner-near',
        'inner-far',
      ]);
      expect(summary.outerArrivals.map((i) => i.shuttle.id), [
        'outer-near',
        'outer-far',
      ]);

      final nonPeakFiltered = CampusBusTracker().arrivalsForStation(
        campusBusTopologyStations[2].id,
        fleet,
        filter: CampusBusLineFilter.peak,
      );
      expect(nonPeakFiltered.innerArrivals, isEmpty);
      expect(nonPeakFiltered.outerArrivals, isEmpty);
    });

    test('高峰线风云剧场联络桥追踪、官方高峰窗口及离线清理', () {
      expect(isCampusBusPeakWindow(DateTime(2026, 6, 1, 7, 20)), isTrue);
      expect(isCampusBusPeakWindow(DateTime(2026, 6, 1, 18, 45)), isTrue);
      expect(isCampusBusPeakWindow(DateTime(2026, 6, 1, 8, 30)), isFalse);

      final tracker = CampusBusTracker();
      final fengyun = campusBusFengyunTopologyStation.station.unifiedPoint();
      final peakBus = tracker.update([
        makeVehicle('NXD06', fengyun, heading: 215, speedKmh: 16),
      ], now: DateTime(2026, 6, 1, 7, 40)).single;

      expect(peakBus.isOnPeakTrack, isTrue);
      expect(peakBus.lineKind, CampusBusLineKind.suspectedPeak);
      expect(peakBus.peakTopologyPosition, closeTo(5.0, 0.25));
      expect(peakBus.dockedStationId, kFengyunTheaterStationId);

      final fySummary = tracker.arrivalsForStation(kFengyunTheaterStationId, [
        peakBus,
      ]);
      expect(fySummary.nextInnerStation.zhName, '中苑老食堂');
      expect(fySummary.nextOuterStation.zhName, '明德楼');
      expect(fySummary.innerArrivals.single.shuttle.id, 'NXD06');

      final regularOnly = tracker.arrivalsForStation(kFengyunTheaterStationId, [
        peakBus,
      ], filter: CampusBusLineFilter.regular);
      expect(regularOnly.innerArrivals, isEmpty);

      // 消失与 reset 清理历史状态
      expect(tracker.update(const [], now: timeAt(10)), isEmpty);
      tracker.reset();
    });

    test('CampusBusVehicle.parse 解析坐标逆变换、在线态、车速与定位时间', () {
      final parsed = CampusBusVehicle.parse({
        'vid': ' NXD08 ',
        'mlng': 118.7242,
        'mlat': 32.2036,
        'hx': '95.5',
        'ol': 1,
        'sp': 185,
        'gt': '2026-06-01 08:05:12',
      });
      expect(parsed, isNotNull);
      expect(parsed!.id, 'NXD08');
      expect(parsed.online, isTrue);
      expect(parsed.heading, closeTo(95.5, 1e-6));
      expect(parsed.speedKmh, closeTo(18.5, 1e-6));
      expect(parsed.gpsTime, DateTime(2026, 6, 1, 8, 5, 12));
      expect(parsed.point.isValid, isTrue);
      expect(parsed.point.longitude, closeTo(118.719, 0.002));
      expect(parsed.point.latitude, closeTo(32.205, 0.002));

      // 超界车速置 null、非法坐标过滤
      final overSpeed = CampusBusVehicle.parse({
        'vid': 'NXD09',
        'mlng': 118.7242,
        'mlat': 32.2036,
        'hx': 0,
        'ol': 0,
        'sp': 9999,
      });
      expect(overSpeed!.online, isFalse);
      expect(overSpeed.speedKmh, isNull);
      expect(
        CampusBusVehicle.parse({
          'vid': 'NXD09',
          'mlng': 0,
          'mlat': 32.2,
          'hx': 0,
          'ol': 1,
        }),
        isNull,
      );
    });

    test('CampusBusController 独立轮询按 3s->10s->30s 退避并在有车/重开时恢复，快照未变不重复通知', () {
      fakeAsync((async) {
        final source = _FakeBusSource();
        var now = timeAt(0);
        var notifications = 0;
        var firstFailures = 0;
        final controller = CampusBusController(
          source: source,
          clock: () => now,
        );
        controller.onFirstFailure = () => firstFailures++;
        controller.addListener(() => notifications++);

        // 首次失败仅触发一次提示
        controller.setActive(true);
        source.pending.removeLast().completeError(StateError('offline'));
        async.flushMicrotasks();
        expect(firstFailures, 1);
        expect(controller.hasError, isTrue);

        // 连续 3 次无在线车辆：3s -> 10s -> 30s
        async.elapse(const Duration(seconds: 3));
        source.pending.removeLast().complete(const []);
        async.flushMicrotasks();
        expect(controller.hasLoaded, isTrue);
        expect(controller.hasError, isFalse);
        expect(controller.currentPollInterval, const Duration(seconds: 3));

        async.elapse(const Duration(seconds: 3));
        source.pending.removeLast().complete(const []);
        async.flushMicrotasks();
        expect(controller.currentPollInterval, const Duration(seconds: 10));

        async.elapse(const Duration(seconds: 10));
        source.pending.removeLast().complete(const []);
        async.flushMicrotasks();
        expect(controller.currentPollInterval, const Duration(seconds: 30));

        // 切后台再进前台立即重置回 3s 活跃轮询
        controller.setActive(false);
        expect(controller.isActive, isFalse);
        controller.setActive(true);
        expect(controller.currentPollInterval, const Duration(seconds: 3));

        // 返回在线车辆保持 3s，随后相同快照跳过重复通知
        final bus = makeVehicle('NXD01', stationPoint(0), heading: 180);
        source.pending.removeLast().complete([bus]);
        async.flushMicrotasks();
        final afterFirstVehicle = notifications;
        expect(controller.trackedVehicles, hasLength(1));
        expect(controller.currentPollInterval, const Duration(seconds: 3));

        now = timeAt(3);
        async.elapse(const Duration(seconds: 3));
        source.pending.removeLast().complete([bus]);
        async.flushMicrotasks();
        expect(notifications, afterFirstVehicle);

        controller.dispose();
        expect(source.closed, isTrue);
      });
    });

    test('CampusBusController 手动刷新态首尾成对通知且不因后台轮询或快照未变卡死', () {
      fakeAsync((async) {
        final source = _FakeBusSource();
        var notifications = 0;
        final controller = CampusBusController(
          source: source,
          clock: () => timeAt(0),
        );
        controller.addListener(() => notifications++);

        // 1. 后台首轮轮询在途时，isRefreshing 保持 false（不会误锁刷新按钮）
        controller.setActive(true);
        expect(controller.isRefreshing, isFalse);
        final bus = makeVehicle('NXD01', stationPoint(0), heading: 180);
        source.pending.removeLast().complete([bus]);
        async.flushMicrotasks();
        expect(controller.isRefreshing, isFalse);

        // 2. 空闲时手动 refreshNow()：先置 true 通知，数据完全未变时 finally 仍置 false 通知
        final beforeManual = notifications;
        unawaited(controller.refreshNow());
        expect(controller.isRefreshing, isTrue);
        expect(notifications, greaterThan(beforeManual));
        final whileRefreshing = notifications;
        source.pending.removeLast().complete([bus]);
        async.flushMicrotasks();
        expect(controller.isRefreshing, isFalse);
        expect(notifications, greaterThan(whileRefreshing));

        // 3. 后台轮询在途时点手动 refreshNow()，衔接新一轮完成后必定复位
        async.elapse(const Duration(seconds: 3));
        expect(source.pending, hasLength(1));
        expect(controller.isRefreshing, isFalse);
        unawaited(controller.refreshNow());
        expect(controller.isRefreshing, isTrue);
        // 旧后台请求返回后，衔接的新手动请求尚未结束，仍保持 true
        source.pending.removeAt(0).complete([bus]);
        async.flushMicrotasks();
        expect(controller.isRefreshing, isTrue);
        expect(source.pending, hasLength(1));
        // 新手动请求即便失败也必定复位为 false
        source.pending.removeAt(0).completeError(StateError('timeout'));
        async.flushMicrotasks();
        expect(controller.isRefreshing, isFalse);

        // 4. 手动刷新途中切后台，立即复位 isRefreshing
        unawaited(controller.refreshNow());
        expect(controller.isRefreshing, isTrue);
        controller.setActive(false);
        expect(controller.isRefreshing, isFalse);

        controller.dispose();
      });
    });

    test(
      'CampusBusFonts.ensureLicensesRegistered 幂等登记 Vegur 与 SIL OFL-1.1 完整声明',
      () async {
        CampusBusFonts.ensureLicensesRegistered();
        CampusBusFonts.ensureLicensesRegistered();
        final entries = await LicenseRegistry.licenses.toList();
        final mtrSerifEntries = entries
            .where(
              (e) => e.packages.contains('Noto Serif CJK SC Subset (MtrSerif)'),
            )
            .toList();
        final vegurEntries = entries
            .where((e) => e.packages.contains('Vegur (MtrSans)'))
            .toList();
        expect(vegurEntries, hasLength(1));
        expect(mtrSerifEntries, hasLength(1));
        final body = mtrSerifEntries.single.paragraphs
            .map((p) => p.text)
            .join('\n');
        expect(body, contains('Copyright © 2017-2023 Adobe'));
        expect(body, contains('SIL OPEN FONT LICENSE Version 1.1'));
      },
    );
  });
}

class _FakeBusSource implements CampusBusSource {
  final pending = <Completer<List<CampusBusVehicle>>>[];
  bool closed = false;

  @override
  Future<List<CampusBusVehicle>> load() {
    final completer = Completer<List<CampusBusVehicle>>();
    pending.add(completer);
    return completer.future;
  }

  @override
  void close() => closed = true;
}

DateTime timeAt(int seconds) =>
    DateTime(2026, 6, 1).add(Duration(seconds: seconds));

CampusBusVehicle makeVehicle(
  String id,
  CampusBusGeoPoint point, {
  double? heading,
  double? speedKmh,
  bool online = true,
}) => CampusBusVehicle(
  id: id,
  point: point,
  heading: heading ?? 0,
  online: online,
  speedKmh: speedKmh,
);

CampusBusGeoPoint stationPoint(int index) =>
    campusBusRegularTopologyStations[index].station.unifiedPoint();

CampusBusGeoPoint pointOnSegment(int index, double fraction) {
  final start = stationPoint(index);
  final end = stationPoint(
    (index + 1) % campusBusRegularTopologyStations.length,
  );
  return CampusBusGeoPoint(
    longitude: start.longitude + (end.longitude - start.longitude) * fraction,
    latitude: start.latitude + (end.latitude - start.latitude) * fraction,
  );
}

CampusBusGeoPoint offsetSouth(CampusBusGeoPoint point, double meters) =>
    CampusBusGeoPoint(
      longitude: point.longitude,
      latitude: point.latitude - meters / 111320,
    );
