import 'package:flutter_test/flutter_test.dart';
import 'package:nuist_sta_app/core/geo/geo_point.dart';
import 'package:nuist_sta_app/core/shuttle/shuttle_models.dart';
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
      final invalid = const GeoPoint(longitude: double.nan, latitude: 0);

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
  });
}

DateTime timeAt(int seconds) =>
    DateTime(2026, 6, 1).add(Duration(seconds: seconds));

ShuttleVehicle makeVehicle(
  String id,
  GeoPoint point, {
  double? heading,
  double? speedKmh,
  bool online = true,
}) => ShuttleVehicle(
  id: id,
  point: point,
  heading: heading ?? 0,
  online: online,
  speedKmh: speedKmh,
);

GeoPoint stationPoint(int index) =>
    campusBusRegularTopologyStations[index].station.unifiedPoint();

GeoPoint pointOnSegment(int index, double fraction) {
  final start = stationPoint(index);
  final end = stationPoint(
    (index + 1) % campusBusRegularTopologyStations.length,
  );
  return GeoPoint(
    longitude: start.longitude + (end.longitude - start.longitude) * fraction,
    latitude: start.latitude + (end.latitude - start.latitude) * fraction,
  );
}

GeoPoint offsetSouth(GeoPoint point, double meters) => GeoPoint(
  longitude: point.longitude,
  latitude: point.latitude - meters / 111320,
);
