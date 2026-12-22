import 'dart:math' as math;

import 'campus_bus_models.dart';
import 'campus_bus_route_data.dart';
import 'campus_bus_tracker_models.dart';

/// 校园小公交双线（14 站普通闭环 + 11 站经风云剧场 S 形高峰线）追踪、方向判定与 ETA 引擎。
class CampusBusTracker {
  /// 构造追踪引擎；未传入站点时默认载入校园 14 站普通环线与 11 站高峰线。
  CampusBusTracker({
    List<CampusBusTopologyStation>? stations,
    List<CampusBusTopologyStation>? peakStations,
  }) : _stations = List.unmodifiable(_resolveRegularStations(stations)),
       _peakStations = List.unmodifiable(
         peakStations ??
             (stations == null ? campusBusPeakTopologyStations : const []),
       ) {
    if (_stations.length < 2) {
      throw ArgumentError.value(
        _stations.length,
        'stations.length',
        '环路至少需要两座站点',
      );
    }
    _initializeGeometry();
  }

  static List<CampusBusTopologyStation> _resolveRegularStations(
    List<CampusBusTopologyStation>? stations,
  ) {
    if (stations == null) return campusBusRegularTopologyStations;
    final regularOnly = stations.where((s) => s.isRegularStop).toList();
    return regularOnly.length >= 2 ? regularOnly : stations;
  }

  final List<CampusBusTopologyStation> _stations;
  final List<CampusBusTopologyStation> _peakStations;
  final Map<String, _VehicleHistory> _history = {};

  late final double _originLatitude;
  late final double _originLongitude;
  late final double _cosOriginLatitude;
  late final List<({double x, double y})> _vertices;
  late final List<_TrackSegment> _segments;
  late final List<double> _stationLoopMeters;
  late final double _loopTotalMeters;

  late final List<_TrackSegment> _peakSegments;
  late final List<double> _peakStationMeters;
  late final double _peakTotalMeters;
  late final Set<int> _peakBridgeSegmentIndices;

  /// 普通环线总周长（米）。
  double get loopTotalMeters => _loopTotalMeters;

  /// 高峰线单程折线总长（米）；未配置高峰线时为 0。
  double get peakTotalMeters => _peakTotalMeters;

  void _initializeGeometry() {
    var latitudeSum = 0.0;
    var longitudeSum = 0.0;
    for (final item in _stations) {
      final point = item.station.unifiedPoint();
      if (!point.isValid) {
        throw ArgumentError.value(point, 'stations', '站点必须具有有效的 WGS84 坐标');
      }
      latitudeSum += point.latitude;
      longitudeSum += point.longitude;
    }
    _originLatitude = latitudeSum / _stations.length;
    _originLongitude = longitudeSum / _stations.length;
    _cosOriginLatitude = math.cos(_originLatitude * math.pi / 180.0);
    _vertices = [
      for (final item in _stations) _toLocal(item.station.unifiedPoint()),
    ];

    var cumulativeMeters = 0.0;
    final segments = <_TrackSegment>[];
    final stationLoopMeters = <double>[];
    for (var index = 0; index < _vertices.length; index++) {
      stationLoopMeters.add(cumulativeMeters);
      final start = _vertices[index];
      final end = _vertices[(index + 1) % _vertices.length];
      final dx = end.x - start.x;
      final dy = end.y - start.y;
      final length = math.sqrt(dx * dx + dy * dy);
      if (length <= 1e-9) continue;
      segments.add(
        _TrackSegment(
          index: index,
          start: start,
          dx: dx,
          dy: dy,
          length: length,
          cumulativeStartMeters: cumulativeMeters,
          tangentDegrees:
              (math.atan2(dx, dy) * 180.0 / math.pi + 360.0) % 360.0,
        ),
      );
      cumulativeMeters += length;
    }
    if (cumulativeMeters <= 0 || !cumulativeMeters.isFinite) {
      throw ArgumentError.value(_stations, 'stations', '环路必须包含有效且不重合的坐标');
    }
    _segments = List.unmodifiable(segments);
    _stationLoopMeters = List.unmodifiable(stationLoopMeters);
    _loopTotalMeters = cumulativeMeters;

    // 初始化高峰线（开放折线，自东端行政楼南经风云剧场至西端滨江食堂）。
    if (_peakStations.length >= 2) {
      final peakVertices = [
        for (final item in _peakStations) _toLocal(item.station.unifiedPoint()),
      ];
      var peakCum = 0.0;
      final peakSegs = <_TrackSegment>[];
      final peakStationMeters = <double>[0.0];
      final bridgeIndices = <int>{};
      for (var index = 0; index < peakVertices.length - 1; index++) {
        final start = peakVertices[index];
        final end = peakVertices[index + 1];
        final dx = end.x - start.x;
        final dy = end.y - start.y;
        final length = math.sqrt(dx * dx + dy * dy);
        if (length > 1e-9) {
          peakSegs.add(
            _TrackSegment(
              index: index,
              start: start,
              dx: dx,
              dy: dy,
              length: length,
              cumulativeStartMeters: peakCum,
              tangentDegrees:
                  (math.atan2(dx, dy) * 180.0 / math.pi + 360.0) % 360.0,
            ),
          );
          if (!_peakStations[index].isRegularStop ||
              !_peakStations[index + 1].isRegularStop) {
            bridgeIndices.add(index);
          }
          peakCum += length;
        }
        peakStationMeters.add(peakCum);
      }
      _peakSegments = List.unmodifiable(peakSegs);
      _peakStationMeters = List.unmodifiable(peakStationMeters);
      _peakTotalMeters = peakCum;
      _peakBridgeSegmentIndices = Set.unmodifiable(bridgeIndices);
    } else {
      _peakSegments = const [];
      _peakStationMeters = const [];
      _peakTotalMeters = 0;
      _peakBridgeSegmentIndices = const {};
    }
  }

  ({double x, double y}) _toLocal(CampusBusGeoPoint point) {
    const metersPerDegree = 111320.0;
    return (
      x:
          (point.longitude - _originLongitude) *
          metersPerDegree *
          _cosOriginLatitude,
      y: (point.latitude - _originLatitude) * metersPerDegree,
    );
  }

  /// 将任意有效 WGS84 坐标正交投影到普通环线闭环折线上。
  CampusBusLoopProjection project(CampusBusGeoPoint point) =>
      _project(point).projection;

  _ProjectionResult _project(CampusBusGeoPoint point) {
    if (!point.isValid) {
      final first = _segments.first;
      return _ProjectionResult(
        projection: CampusBusLoopProjection(
          loopMeters: 0,
          loopTotalMeters: _loopTotalMeters,
          segmentIndex: first.index,
          segmentFraction: 0,
          crossTrackMeters: double.infinity,
          clockwiseTangentDeg: first.tangentDegrees,
        ),
        signedSideMeters: 0,
      );
    }

    final query = _toLocal(point);
    var bestSegment = _segments.first;
    var bestFraction = 0.0;
    var bestDistanceSquared = double.infinity;
    var bestX = bestSegment.start.x;
    var bestY = bestSegment.start.y;

    for (final segment in _segments) {
      final fraction =
          (((query.x - segment.start.x) * segment.dx +
                      (query.y - segment.start.y) * segment.dy) /
                  (segment.length * segment.length))
              .clamp(0.0, 1.0)
              .toDouble();
      final projectedX = segment.start.x + segment.dx * fraction;
      final projectedY = segment.start.y + segment.dy * fraction;
      final offsetX = query.x - projectedX;
      final offsetY = query.y - projectedY;
      final distanceSquared = offsetX * offsetX + offsetY * offsetY;
      if (distanceSquared < bestDistanceSquared) {
        bestSegment = segment;
        bestFraction = fraction;
        bestDistanceSquared = distanceSquared;
        bestX = projectedX;
        bestY = projectedY;
      }
    }

    // 精确顶点规约到出边段，避免留下接近 1.0 的比例。
    if (bestFraction >= 1.0 ||
        (1.0 - bestFraction) * bestSegment.length <= 1e-6) {
      final nextPosition =
          (_segments.indexOf(bestSegment) + 1) % _segments.length;
      bestSegment = _segments[nextPosition];
      bestFraction = 0;
      bestX = bestSegment.start.x;
      bestY = bestSegment.start.y;
    }

    final loopMeters =
        (bestSegment.cumulativeStartMeters +
            bestSegment.length * bestFraction) %
        _loopTotalMeters;
    final offsetX = query.x - bestX;
    final offsetY = query.y - bestY;
    final signedSideMeters =
        -(bestSegment.dx * offsetY - bestSegment.dy * offsetX) /
        bestSegment.length;
    return _ProjectionResult(
      projection: CampusBusLoopProjection(
        loopMeters: loopMeters.isFinite && loopMeters >= 0 ? loopMeters : 0,
        loopTotalMeters: _loopTotalMeters,
        segmentIndex: bestSegment.index,
        segmentFraction: bestFraction,
        crossTrackMeters: math.sqrt(bestDistanceSquared),
        clockwiseTangentDeg: bestSegment.tangentDegrees,
      ),
      signedSideMeters: signedSideMeters.isFinite ? signedSideMeters : 0,
    );
  }

  _PeakProjection? _projectPeak(CampusBusGeoPoint point) {
    if (_peakSegments.isEmpty || !point.isValid) return null;
    final query = _toLocal(point);
    var bestSegment = _peakSegments.first;
    var bestFraction = 0.0;
    var bestDistanceSquared = double.infinity;

    for (final segment in _peakSegments) {
      final fraction =
          (((query.x - segment.start.x) * segment.dx +
                      (query.y - segment.start.y) * segment.dy) /
                  (segment.length * segment.length))
              .clamp(0.0, 1.0)
              .toDouble();
      final projectedX = segment.start.x + segment.dx * fraction;
      final projectedY = segment.start.y + segment.dy * fraction;
      final offsetX = query.x - projectedX;
      final offsetY = query.y - projectedY;
      final distanceSquared = offsetX * offsetX + offsetY * offsetY;
      if (distanceSquared < bestDistanceSquared) {
        bestSegment = segment;
        bestFraction = fraction;
        bestDistanceSquared = distanceSquared;
      }
    }

    final meters =
        (bestSegment.cumulativeStartMeters + bestSegment.length * bestFraction)
            .clamp(0.0, _peakTotalMeters)
            .toDouble();
    final topologyPosition = (bestSegment.index + bestFraction)
        .clamp(0.0, (_peakStations.length - 1).toDouble())
        .toDouble();
    return _PeakProjection(
      peakMeters: meters,
      segmentIndex: bestSegment.index,
      segmentFraction: bestFraction,
      topologyPosition: topologyPosition,
      crossTrackMeters: math.sqrt(bestDistanceSquared),
      forwardTangentDeg: bestSegment.tangentDegrees,
    );
  }

  /// 输入最新完整车辆快照，返回在线且位于校园线网容差内的车辆，按 ID 稳定排序。
  List<TrackedCampusBus> update(
    List<CampusBusVehicle> vehicles, {
    DateTime? now,
  }) {
    final timestamp = now ?? DateTime.now();
    final latestById = <String, CampusBusVehicle>{};
    for (final vehicle in vehicles) {
      latestById[vehicle.id] = vehicle;
    }
    _history.removeWhere((id, _) => !latestById.containsKey(id));

    final tracked = <TrackedCampusBus>[];
    for (final vehicle in latestById.values) {
      var history = _history[vehicle.id];
      if (history?.lastOnlineAt != null &&
          timestamp.difference(history!.lastOnlineAt!) >
              const Duration(seconds: 60)) {
        _history.remove(vehicle.id);
        history = null;
      }
      if (!vehicle.online) {
        continue;
      }

      final projected = _project(vehicle.point);
      final peakProjected = _projectPeak(vehicle.point);
      final minCrossTrack = peakProjected == null
          ? projected.projection.crossTrackMeters
          : math.min(
              projected.projection.crossTrackMeters,
              peakProjected.crossTrackMeters,
            );
      if (minCrossTrack > kCampusBusMaxOffLoopMeters) {
        if (history != null) history.lastOnlineAt = timestamp;
        continue;
      }

      final state = history ?? _VehicleHistory();
      _history[vehicle.id] = state;
      state.lastOnlineAt = timestamp;
      _pruneSamples(state, timestamp);

      final isPeakTime = isCampusBusPeakWindow(timestamp);
      final onPeakTrack = _updatePeakTrackState(
        state,
        projected.projection,
        peakProjected,
        isPeakTime: isPeakTime,
      );

      final apiSpeed = vehicle.speedKmh;
      final validApiSpeed =
          apiSpeed != null && apiSpeed.isFinite && apiSpeed >= 0
          ? apiSpeed
          : null;
      final speed =
          validApiSpeed ??
          _estimateSpeed(state, vehicle, projected, peakProjected, timestamp);
      final sample = _TrackerSample(
        observedAt: timestamp,
        gpsTime: vehicle.gpsTime,
        point: vehicle.point,
        projection: projected.projection,
        peakProjection: peakProjected,
        crossTrackMeters: minCrossTrack,
        signedSideMeters: projected.signedSideMeters,
        heading: vehicle.heading,
        apiSpeedKmh: validApiSpeed,
        speedKmh: speed,
      );

      _appendSample(state, sample);

      if (onPeakTrack && peakProjected != null) {
        final peakDirection = _resolvePeakDirection(state, sample);
        final moving = speed >= 1.5 || _hasRecentMovement(state);
        final upcoming = _predictPeakUpcoming(
          peakProjection: peakProjected,
          direction: peakDirection,
          speedKmh: speed,
        );
        tracked.add(
          TrackedCampusBus(
            vehicle: vehicle,
            projection: projected.projection,
            direction: peakDirection,
            lineKind: CampusBusLineKind.suspectedPeak,
            speedKmh: speed,
            speedEstimated: validApiSpeed == null,
            isMoving: moving,
            currentSegmentLabel: _peakSegmentLabel(
              peakProjected,
              peakDirection,
              upcoming,
              moving,
            ),
            upcomingStations: upcoming,
            isOnPeakTrack: true,
            peakTopologyPosition: peakProjected.topologyPosition,
            currentSegmentLengthMeters: _peakSegmentLength(
              peakProjected.segmentIndex,
            ),
          ),
        );
        continue;
      }

      final displacement = _windowDisplacement(state);
      final softCorner = _isSoftCorner(projected.projection);
      final previousDirection = state.confirmedDirection;
      final direction = _resolveDirection(
        state,
        sample,
        displacement,
        softCorner: softCorner,
      );
      if (previousDirection != null && previousDirection != direction) {
        state.clearPeakPasses();
      }
      final lineKind = _resolveLineKind(state, sample, direction, isPeakTime);
      final moving = speed >= 1.5 || _hasRecentMovement(state);
      final upcoming = _predictUpcoming(
        projection: projected.projection,
        direction: direction,
        speedKmh: speed,
        lineKind: lineKind,
      );
      tracked.add(
        TrackedCampusBus(
          vehicle: vehicle,
          projection: projected.projection,
          direction: direction,
          lineKind: lineKind,
          speedKmh: speed,
          speedEstimated: validApiSpeed == null,
          isMoving: moving,
          currentSegmentLabel: _segmentLabel(
            projected.projection,
            direction,
            upcoming,
            moving,
          ),
          upcomingStations: upcoming,
          currentSegmentLengthMeters: _regularSegmentLength(
            projected.projection.segmentIndex,
          ),
        ),
      );
    }

    tracked.sort((a, b) => a.id.compareTo(b.id));
    return List.unmodifiable(tracked);
  }

  bool _updatePeakTrackState(
    _VehicleHistory state,
    CampusBusLoopProjection regular,
    _PeakProjection? peak, {
    required bool isPeakTime,
  }) {
    if (peak == null) {
      state.confirmedPeakTrack = false;
      return false;
    }

    // 驶入明德楼 ↔ 风云剧场 ↔ 中苑老食堂独有高峰联络道：直接确判为高峰线。
    final onPeakBridge =
        _peakBridgeSegmentIndices.contains(peak.segmentIndex) &&
        peak.crossTrackMeters <= 65.0 &&
        peak.crossTrackMeters + 15.0 < regular.crossTrackMeters;
    if (onPeakBridge) {
      state.confirmedPeakTrack = true;
      return true;
    }

    // 驶入仅属于普通环线的区段（气象楼南/气象谷/人才公寓南门/人才公寓新南门）：切回普通环线。
    if (regular.crossTrackMeters <= 45.0 && peak.crossTrackMeters > 75.0) {
      state.confirmedPeakTrack = false;
      state.confirmedPeakDirection = null;
      return false;
    }

    // 非高峰时段离开风云剧场联络道后恢复普通环线。
    if (!isPeakTime && state.confirmedPeakTrack && peak.crossTrackMeters > 45) {
      state.confirmedPeakTrack = false;
      state.confirmedPeakDirection = null;
      return false;
    }

    return state.confirmedPeakTrack;
  }

  CampusBusLoopDirection _resolvePeakDirection(
    _VehicleHistory history,
    _TrackerSample sample,
  ) {
    final peak = sample.peakProjection!;
    final alignment = sample.heading.isFinite
        ? math
              .cos((sample.heading - peak.forwardTangentDeg) * math.pi / 180.0)
              .clamp(-1.0, 1.0)
        : 0.0;

    // 沿高峰线折线位移判定（正向 = 行政楼南→滨江食堂 inner；反向 = 滨江食堂→行政楼南 outer）。
    double? peakDelta;
    for (var i = history.samples.length - 2; i >= 0; i--) {
      final prev = history.samples[i];
      if (prev.peakProjection == null) continue;
      final dt =
          sample.observedAt.difference(prev.observedAt).inMicroseconds / 1e6;
      if (dt < 1.5 || dt > 30) continue;
      final d = peak.peakMeters - prev.peakProjection!.peakMeters;
      if (d.abs() <= 400 && d.abs() / dt * 3.6 <= 75) {
        peakDelta = d;
        break;
      }
    }

    final confirmed = history.confirmedPeakDirection;
    if (confirmed == null) {
      if (peakDelta != null && peakDelta.abs() >= 12) {
        history.confirmedPeakDirection = peakDelta > 0
            ? CampusBusLoopDirection.inner
            : CampusBusLoopDirection.outer;
      } else if (alignment.abs() >= 0.40) {
        history.confirmedPeakDirection = alignment > 0
            ? CampusBusLoopDirection.inner
            : CampusBusLoopDirection.outer;
      }
      return history.confirmedPeakDirection ?? CampusBusLoopDirection.unknown;
    }

    final stopped = sample.speedKmh < 1.5 && (peakDelta?.abs() ?? 0) < 12;
    if (stopped) return confirmed;

    final sign = confirmed == CampusBusLoopDirection.inner ? 1.0 : -1.0;
    if (peakDelta != null && peakDelta.abs() >= 25 && peakDelta.sign == -sign) {
      history.confirmedPeakDirection = sign > 0
          ? CampusBusLoopDirection.outer
          : CampusBusLoopDirection.inner;
      return history.confirmedPeakDirection!;
    }
    if (sample.speedKmh >= 4 &&
        alignment.abs() >= 0.65 &&
        alignment.sign == -sign &&
        (peakDelta == null || peakDelta.sign != sign)) {
      history.confirmedPeakDirection = sign > 0
          ? CampusBusLoopDirection.outer
          : CampusBusLoopDirection.inner;
      return history.confirmedPeakDirection!;
    }
    return confirmed;
  }

  List<CampusBusStationEta> _predictPeakUpcoming({
    required _PeakProjection peakProjection,
    required CampusBusLoopDirection direction,
    required double speedKmh,
  }) {
    if (direction == CampusBusLoopDirection.unknown || _peakStations.isEmpty) {
      return const [];
    }
    final effectiveSpeed = speedKmh >= 6
        ? (0.4 * speedKmh + 0.6 * kCampusBusDefaultCruiseKmh)
              .clamp(8.0, 25.0)
              .toDouble()
        : kCampusBusDefaultCruiseKmh;
    final metersPerSecond = effectiveSpeed / 3.6;

    final entries = <CampusBusStationEta>[];
    final currentMeters = peakProjection.peakMeters;
    final indices = direction == CampusBusLoopDirection.inner
        ? List<int>.generate(_peakStations.length, (i) => i)
        : List<int>.generate(
            _peakStations.length,
            (i) => _peakStations.length - 1 - i,
          );

    var intermediateStops = 0;
    for (final index in indices) {
      final stationMeters = _peakStationMeters[index];
      final signedAhead = direction == CampusBusLoopDirection.inner
          ? stationMeters - currentMeters
          : currentMeters - stationMeters;
      if (signedAhead < -kCampusBusStationReleaseMeters) continue;
      final arriving = _isCapturedAtStation(
        signedAhead: signedAhead,
        speedKmh: speedKmh,
      );
      if (signedAhead < 0 && !arriving) continue;
      final distance = arriving ? 0.0 : signedAhead;
      final eta = arriving
          ? Duration.zero
          : Duration(
              seconds:
                  (distance / metersPerSecond).round() +
                  intermediateStops * kCampusBusStopDwellSeconds,
            );
      entries.add(
        CampusBusStationEta(
          station: _peakStations[index],
          distanceMeters: distance,
          intermediateStops: arriving ? 0 : intermediateStops,
          eta: eta,
          arriving: arriving,
        ),
      );
      if (!arriving) intermediateStops++;
    }
    return List.unmodifiable(entries);
  }

  String _peakSegmentLabel(
    _PeakProjection peakProjection,
    CampusBusLoopDirection direction,
    List<CampusBusStationEta> upcoming,
    bool moving,
  ) {
    if (upcoming.isNotEmpty && upcoming.first.arriving) {
      final prefix = moving ? '即将到达' : '正停靠';
      return '$prefix ${upcoming.first.station.zhName}';
    }
    final start = _peakStations[peakProjection.segmentIndex];
    final end = _peakStations[peakProjection.segmentIndex + 1];
    return switch (direction) {
      CampusBusLoopDirection.inner => '${start.zhName} → ${end.zhName}',
      CampusBusLoopDirection.outer => '${end.zhName} → ${start.zhName}',
      CampusBusLoopDirection.unknown => '${start.zhName} — ${end.zhName}',
    };
  }

  void _pruneSamples(_VehicleHistory history, DateTime timestamp) {
    history.samples.removeWhere(
      (old) =>
          !old.observedAt.isBefore(timestamp) ||
          timestamp.difference(old.observedAt) > const Duration(seconds: 30),
    );
    if (history.samples.isEmpty) {
      history.smoothedEstimatedSpeedKmh = null;
      history.oppositeHeadingStreak = 0;
      history.stopApproaches.clear();
    }
  }

  void _appendSample(_VehicleHistory history, _TrackerSample sample) {
    history.samples.add(sample);
    if (history.samples.length > 12) {
      history.samples.removeRange(0, history.samples.length - 12);
    }
  }

  double _estimateSpeed(
    _VehicleHistory history,
    CampusBusVehicle vehicle,
    _ProjectionResult projected,
    _PeakProjection? peakProjected,
    DateTime now,
  ) {
    final previousEstimate = history.smoothedEstimatedSpeedKmh;
    for (var index = history.samples.length - 1; index >= 0; index--) {
      final previous = history.samples[index];
      var elapsedSeconds =
          now.difference(previous.observedAt).inMicroseconds / 1e6;
      if (vehicle.gpsTime != null && previous.gpsTime != null) {
        final gpsDifference =
            vehicle.gpsTime!.difference(previous.gpsTime!).inMicroseconds / 1e6;
        if (gpsDifference > 0) elapsedSeconds = gpsDifference;
      }
      if (elapsedSeconds < 2 || elapsedSeconds > 15) continue;

      final straightDistance = metersBetweenCampusBusPoints(
        previous.point,
        vehicle.point,
      );
      if (straightDistance < 3 && elapsedSeconds >= 5) {
        history.smoothedEstimatedSpeedKmh = 0;
        return 0;
      }
      final trackDistance =
          history.confirmedPeakTrack &&
              peakProjected != null &&
              previous.peakProjection != null
          ? (peakProjected.peakMeters - previous.peakProjection!.peakMeters)
                .abs()
          : _signedArcDelta(
              previous.projection.loopMeters,
              projected.projection.loopMeters,
            ).abs();
      final distance = math.max(straightDistance, trackDistance);
      final rawSpeed = distance / elapsedSeconds * 3.6;
      if (!rawSpeed.isFinite || rawSpeed > 60) {
        return history.smoothedEstimatedSpeedKmh ??= 0;
      }
      final smoothed = previousEstimate == null
          ? rawSpeed
          : 0.6 * rawSpeed + 0.4 * previousEstimate;
      history.smoothedEstimatedSpeedKmh = smoothed;
      return smoothed;
    }
    return history.smoothedEstimatedSpeedKmh ??= 0;
  }

  _Displacement? _windowDisplacement(_VehicleHistory history) {
    if (history.samples.length < 2) return null;
    final current = history.samples.last;
    for (final previous in history.samples) {
      final displacement = _displacementBetween(previous, current);
      if (displacement != null && displacement.seconds >= 1.5) {
        return displacement;
      }
    }
    return null;
  }

  _Displacement? _displacementBetween(
    _TrackerSample previous,
    _TrackerSample current,
  ) {
    final seconds =
        current.observedAt.difference(previous.observedAt).inMicroseconds / 1e6;
    if (seconds <= 0 || seconds > 30) return null;
    final meters = _signedArcDelta(
      previous.projection.loopMeters,
      current.projection.loopMeters,
    );
    if (meters.abs() > 400 || meters.abs() / seconds * 3.6 > 75) {
      return null;
    }
    return _Displacement(meters: meters, seconds: seconds);
  }

  double _signedArcDelta(double previous, double current) =>
      ((current - previous + 1.5 * _loopTotalMeters) % _loopTotalMeters) -
      0.5 * _loopTotalMeters;

  double _positiveArcDelta(double from, double to) =>
      (to - from + _loopTotalMeters) % _loopTotalMeters;

  CampusBusLoopDirection _resolveDirection(
    _VehicleHistory history,
    _TrackerSample sample,
    _Displacement? displacement, {
    required bool softCorner,
  }) {
    final alignment = _headingAlignment(sample.heading, sample.projection);
    final confirmed = history.confirmedDirection;
    if (confirmed == null) {
      if (displacement != null && displacement.meters.abs() >= 12) {
        history.confirmedDirection = displacement.meters > 0
            ? CampusBusLoopDirection.inner
            : CampusBusLoopDirection.outer;
        history.confidenceScore = displacement.meters.sign * 0.75;
      } else if (history.samples.length == 1 && alignment.abs() >= 0.40) {
        history.confirmedDirection = alignment > 0
            ? CampusBusLoopDirection.inner
            : CampusBusLoopDirection.outer;
        history.confidenceScore = alignment;
      } else if (alignment.abs() >= 0.35) {
        final cornerWeight = softCorner ? 0.5 : 1.0;
        history.confidenceScore =
            (history.confidenceScore * 0.5 +
                    alignment.sign * 0.25 * cornerWeight)
                .clamp(-1.0, 1.0)
                .toDouble();
        if (history.confidenceScore.abs() >= 0.32) {
          history.confirmedDirection = history.confidenceScore > 0
              ? CampusBusLoopDirection.inner
              : CampusBusLoopDirection.outer;
        }
      }
      return history.confirmedDirection ?? CampusBusLoopDirection.unknown;
    }

    final stopped =
        sample.speedKmh < 1.5 && (displacement?.meters.abs() ?? 0) < 12;
    if (stopped) {
      history.oppositeHeadingStreak = 0;
      return confirmed;
    }

    final directionSign = confirmed == CampusBusLoopDirection.inner
        ? 1.0
        : -1.0;
    final delta = displacement?.meters ?? 0;
    final displacementDirection = delta.sign;
    if (_hasSustainedReverseTravel(history, directionSign)) {
      history.confirmedDirection = directionSign > 0
          ? CampusBusLoopDirection.outer
          : CampusBusLoopDirection.inner;
      history.confidenceScore = -directionSign * 0.75;
      history.oppositeHeadingStreak = 0;
      return history.confirmedDirection!;
    }

    final sameDirectionDisplacement =
        delta.abs() >= 12 && displacementDirection == directionSign;
    final softenedAlignment = alignment * (softCorner ? 0.5 : 1.0);
    final strongOppositeHeading =
        sample.speedKmh >= 4 &&
        softenedAlignment.abs() >= 0.55 &&
        softenedAlignment.sign == -directionSign &&
        !sameDirectionDisplacement;
    history.oppositeHeadingStreak = strongOppositeHeading
        ? history.oppositeHeadingStreak + 1
        : 0;

    if (history.oppositeHeadingStreak >= 2) {
      history.confirmedDirection = directionSign > 0
          ? CampusBusLoopDirection.outer
          : CampusBusLoopDirection.inner;
      history.confidenceScore = -directionSign * softenedAlignment.abs();
      history.oppositeHeadingStreak = 0;
      return history.confirmedDirection!;
    }

    if (delta.abs() >= 12 && displacementDirection == directionSign) {
      history.confidenceScore =
          (0.55 * history.confidenceScore + directionSign * 0.75)
              .clamp(-1.0, 1.0)
              .toDouble();
    } else if (softenedAlignment.abs() >= 0.35 &&
        softenedAlignment.sign == directionSign) {
      history.confidenceScore =
          (0.7 * history.confidenceScore + directionSign * 0.25)
              .clamp(-1.0, 1.0)
              .toDouble();
    }
    return confirmed;
  }

  bool _hasSustainedReverseTravel(
    _VehicleHistory history,
    double directionSign,
  ) {
    var reverseSamples = 0;
    var reverseMeters = 0.0;
    var seconds = 0.0;
    for (var index = history.samples.length - 1; index > 0; index--) {
      final step = _displacementBetween(
        history.samples[index - 1],
        history.samples[index],
      );
      if (step == null) break;
      final progress = step.meters * directionSign;
      if (progress >= 3) break;
      seconds += step.seconds;
      reverseMeters -= progress;
      if (progress <= -3) {
        reverseSamples++;
      }
      if (reverseSamples >= 2 && reverseMeters >= 25 && seconds >= 1.5) {
        return true;
      }
    }
    return false;
  }

  double _headingAlignment(double heading, CampusBusLoopProjection projection) {
    if (!heading.isFinite) return 0;
    return math
        .cos((heading - projection.clockwiseTangentDeg) * math.pi / 180.0)
        .clamp(-1.0, 1.0);
  }

  bool _isSoftCorner(CampusBusLoopProjection projection) {
    final index = projection.segmentIndex;
    final current = _segments.firstWhere((segment) => segment.index == index);
    final startDistance = projection.segmentFraction * current.length;
    final endDistance = (1 - projection.segmentFraction) * current.length;
    final possibleVertices = <(int, double)>[
      (index, startDistance),
      ((index + 1) % _vertices.length, endDistance),
    ];
    for (final (vertex, distance) in possibleVertices) {
      final vertexDistanceSquared =
          distance * distance +
          projection.crossTrackMeters * projection.crossTrackMeters;
      if (vertexDistanceSquared >= 25 * 25) continue;
      final beforeIndex = (vertex - 1 + _vertices.length) % _vertices.length;
      final afterIndex = vertex;
      final before = _segments.where((segment) => segment.index == beforeIndex);
      final after = _segments.where((segment) => segment.index == afterIndex);
      if (before.isEmpty || after.isEmpty) continue;
      final difference =
          (before.first.tangentDegrees - after.first.tangentDegrees + 540) %
              360 -
          180;
      if (difference.abs() > 45) return true;
    }
    return false;
  }

  bool _hasRecentMovement(_VehicleHistory history) {
    if (history.samples.length < 2) return false;
    final current = history.samples.last;
    for (var index = history.samples.length - 2; index >= 0; index--) {
      final previous = history.samples[index];
      final elapsed =
          current.observedAt.difference(previous.observedAt).inMicroseconds /
          1e6;
      if (elapsed <= 0 || elapsed > 8) break;
      if (history.confirmedPeakTrack &&
          current.peakProjection != null &&
          previous.peakProjection != null) {
        final delta =
            (current.peakProjection!.peakMeters -
                    previous.peakProjection!.peakMeters)
                .abs();
        if (delta <= 400 && delta / elapsed * 3.6 <= 75 && delta >= 10) {
          return true;
        }
      }
      final displacement = _displacementBetween(previous, current);
      if (displacement != null && displacement.meters.abs() >= 10) return true;
    }
    return false;
  }

  CampusBusLineKind _resolveLineKind(
    _VehicleHistory history,
    _TrackerSample sample,
    CampusBusLoopDirection direction,
    bool isPeakTime,
  ) {
    if (!isPeakTime) {
      history.clearPeakPasses();
      return CampusBusLineKind.regular;
    }
    if (direction == CampusBusLoopDirection.unknown) {
      history.stopApproaches.clear();
      return CampusBusLineKind.peakWindowCandidate;
    }
    final directionSign = direction == CampusBusLoopDirection.inner
        ? 1.0
        : -1.0;
    final previous = history.samples.length >= 2
        ? history.samples[history.samples.length - 2]
        : null;
    final step = previous == null
        ? null
        : _displacementBetween(previous, sample);
    for (var index = 0; index < _stations.length; index++) {
      final station = _stations[index];
      if (station.isPeakStop || history.passedRegularStops.contains(index)) {
        continue;
      }
      final stationMeters = _stationMeters(index);
      final stationOffset =
          directionSign *
          _signedArcDelta(stationMeters, sample.projection.loopMeters);
      final crossedStation =
          step != null &&
          step.meters * directionSign > 0 &&
          stationOffset >= 0 &&
          stationOffset <= step.meters.abs();
      var approach = history.stopApproaches[index];
      if (approach == null &&
          ((stationOffset >= -kCampusBusStationCaptureMeters &&
                  stationOffset <= 0) ||
              crossedStation)) {
        approach = _StopApproach(
          startedAt: sample.observedAt,
          direction: direction,
          keptCruising:
              sample.speedKmh >= 10 &&
              (!crossedStation || previous!.speedKmh >= 10),
        );
        history.stopApproaches[index] = approach;
      }
      if (approach == null || approach.direction != direction) continue;
      final elapsed = sample.observedAt.difference(approach.startedAt);
      if (elapsed > const Duration(seconds: 30) ||
          stationOffset < -kCampusBusStationCaptureMeters ||
          (previous != null &&
              (step == null || step.meters * directionSign < -3))) {
        history.stopApproaches.remove(index);
        continue;
      }
      approach.keptCruising = approach.keptCruising && sample.speedKmh >= 10;
      if (stationOffset <= 45) continue;
      if (approach.keptCruising) history.passedRegularStops.add(index);
      history.stopApproaches.remove(index);
    }
    return history.passedRegularStops.isEmpty
        ? CampusBusLineKind.peakWindowCandidate
        : CampusBusLineKind.suspectedPeak;
  }

  List<CampusBusStationEta> _predictUpcoming({
    required CampusBusLoopProjection projection,
    required CampusBusLoopDirection direction,
    required double speedKmh,
    required CampusBusLineKind lineKind,
  }) {
    if (direction == CampusBusLoopDirection.unknown) return const [];
    final effectiveSpeed = speedKmh >= 6
        ? (0.4 * speedKmh + 0.6 * kCampusBusDefaultCruiseKmh)
              .clamp(8.0, 25.0)
              .toDouble()
        : kCampusBusDefaultCruiseKmh;
    final metersPerSecond = effectiveSpeed / 3.6;
    final forwardDistances = <double>[];
    final captured = <bool>[];
    for (var index = 0; index < _stations.length; index++) {
      final stationMeters = _stationMeters(index);
      final forward = direction == CampusBusLoopDirection.inner
          ? _positiveArcDelta(projection.loopMeters, stationMeters)
          : _positiveArcDelta(stationMeters, projection.loopMeters);
      final back = _loopTotalMeters - forward;
      final signedAhead = forward <= back ? forward : -back;
      final arriving = _isCapturedAtStation(
        signedAhead: signedAhead,
        speedKmh: speedKmh,
      );
      forwardDistances.add(arriving ? 0 : forward);
      captured.add(arriving);
    }

    final entries = <CampusBusStationEta>[];
    for (var target = 0; target < _stations.length; target++) {
      final isArriving = captured[target];
      final distance = forwardDistances[target];
      var intermediateStops = 0;
      if (!isArriving) {
        for (var candidate = 0; candidate < _stations.length; candidate++) {
          if (candidate == target || captured[candidate]) continue;
          final candidateDistance = forwardDistances[candidate];
          if (candidateDistance > 0 && candidateDistance < distance) {
            if (lineKind != CampusBusLineKind.suspectedPeak ||
                _stations[candidate].isPeakStop) {
              intermediateStops++;
            }
          }
        }
      }
      final eta = isArriving
          ? Duration.zero
          : Duration(
              seconds:
                  (distance / metersPerSecond).round() +
                  intermediateStops * kCampusBusStopDwellSeconds,
            );
      entries.add(
        CampusBusStationEta(
          station: _stations[target],
          distanceMeters: distance,
          intermediateStops: intermediateStops,
          eta: eta,
          arriving: isArriving,
        ),
      );
    }
    entries.sort((a, b) {
      if (a.arriving != b.arriving) return a.arriving ? -1 : 1;
      final byDistance = a.distanceMeters.compareTo(b.distanceMeters);
      return byDistance != 0
          ? byDistance
          : a.station.index.compareTo(b.station.index);
    });
    return List.unmodifiable(entries);
  }

  String _segmentLabel(
    CampusBusLoopProjection projection,
    CampusBusLoopDirection direction,
    List<CampusBusStationEta> upcoming,
    bool moving,
  ) {
    if (upcoming.isNotEmpty && upcoming.first.arriving) {
      final prefix = moving ? '即将到达' : '正停靠';
      return '$prefix ${upcoming.first.station.zhName}';
    }
    final start = _stations[projection.segmentIndex];
    final end = _stations[(projection.segmentIndex + 1) % _stations.length];
    return switch (direction) {
      CampusBusLoopDirection.inner => '${start.zhName} → ${end.zhName}',
      CampusBusLoopDirection.outer => '${end.zhName} → ${start.zhName}',
      CampusBusLoopDirection.unknown => '${start.zhName} — ${end.zhName}',
    };
  }

  double _stationMeters(int index) => _stationLoopMeters[index];

  bool _isCapturedAtStation({
    required double signedAhead,
    required double speedKmh,
  }) {
    if (signedAhead >= 0) {
      return signedAhead <= kCampusBusStationCaptureMeters &&
          speedKmh < kCampusBusStationPassThroughKmh;
    }
    return -signedAhead <= kCampusBusStationReleaseMeters &&
        speedKmh < kCampusBusStationDepartReleaseKmh;
  }

  double _regularSegmentLength(int segmentIndex) {
    for (final seg in _segments) {
      if (seg.index == segmentIndex) return seg.length;
    }
    return _loopTotalMeters / _stations.length;
  }

  double _peakSegmentLength(int segmentIndex) {
    for (final seg in _peakSegments) {
      if (seg.index == segmentIndex) return seg.length;
    }
    return _peakSegments.isEmpty
        ? _loopTotalMeters / _stations.length
        : _peakTotalMeters / _peakSegments.length;
  }

  /// 查询指定站点（含普通环线 14 站与高峰线风云剧场站）的分方向到站班车汇总。
  CampusBusStationArrivalSummary arrivalsForStation(
    String stationId,
    List<TrackedCampusBus> tracked, {
    CampusBusLineFilter filter = CampusBusLineFilter.all,
  }) {
    final regularPosition = _stations.indexWhere(
      (item) => item.id == stationId,
    );
    final peakPosition = _peakStations.indexWhere(
      (item) => item.id == stationId,
    );

    final CampusBusTopologyStation station;
    final CampusBusTopologyStation nextInner;
    final CampusBusTopologyStation nextOuter;

    if (regularPosition >= 0) {
      station = _stations[regularPosition];
      nextInner = _stations[(regularPosition + 1) % _stations.length];
      nextOuter =
          _stations[(regularPosition - 1 + _stations.length) %
              _stations.length];
    } else if (peakPosition >= 0) {
      station = _peakStations[peakPosition];
      nextInner =
          _peakStations[math.min(peakPosition + 1, _peakStations.length - 1)];
      nextOuter = _peakStations[math.max(peakPosition - 1, 0)];
    } else {
      station = _stations.first;
      nextInner = _stations[1 % _stations.length];
      nextOuter = _stations[_stations.length - 1];
    }

    final inner = <CampusBusStationArrivalItem>[];
    final outer = <CampusBusStationArrivalItem>[];

    final stationVisible = switch (filter) {
      CampusBusLineFilter.all => true,
      CampusBusLineFilter.regular => station.isRegularStop,
      CampusBusLineFilter.peak => station.isPeakStop,
    };

    if (stationVisible) {
      for (final shuttle in tracked) {
        if (shuttle.direction == CampusBusLoopDirection.unknown) continue;
        if (filter == CampusBusLineFilter.regular && shuttle.isOnPeakTrack) {
          continue;
        }
        final target = shuttle.upcomingStations.where(
          (eta) => eta.station.id == station.id,
        );
        if (target.isEmpty) continue;
        final arrival = CampusBusStationArrivalItem(
          shuttle: shuttle,
          eta: target.first,
        );
        if (shuttle.direction == CampusBusLoopDirection.inner) {
          inner.add(arrival);
        } else {
          outer.add(arrival);
        }
      }
    }

    int compareArrivals(
      CampusBusStationArrivalItem first,
      CampusBusStationArrivalItem second,
    ) {
      final byEta = first.eta.eta.compareTo(second.eta.eta);
      if (byEta != 0) return byEta;
      final byDistance = first.eta.distanceMeters.compareTo(
        second.eta.distanceMeters,
      );
      return byDistance != 0
          ? byDistance
          : first.shuttle.id.compareTo(second.shuttle.id);
    }

    inner.sort(compareArrivals);
    outer.sort(compareArrivals);
    return CampusBusStationArrivalSummary(
      station: station,
      innerArrivals: List.unmodifiable(inner),
      outerArrivals: List.unmodifiable(outer),
      nextInnerStation: nextInner,
      nextOuterStation: nextOuter,
    );
  }

  /// 清空所有车辆历史轨迹与状态缓存。
  void reset() => _history.clear();
}

class _TrackSegment {
  const _TrackSegment({
    required this.index,
    required this.start,
    required this.dx,
    required this.dy,
    required this.length,
    required this.cumulativeStartMeters,
    required this.tangentDegrees,
  });

  final int index;
  final ({double x, double y}) start;
  final double dx;
  final double dy;
  final double length;
  final double cumulativeStartMeters;
  final double tangentDegrees;
}

class _ProjectionResult {
  const _ProjectionResult({
    required this.projection,
    required this.signedSideMeters,
  });

  final CampusBusLoopProjection projection;
  final double signedSideMeters;
}

class _PeakProjection {
  const _PeakProjection({
    required this.peakMeters,
    required this.segmentIndex,
    required this.segmentFraction,
    required this.topologyPosition,
    required this.crossTrackMeters,
    required this.forwardTangentDeg,
  });

  final double peakMeters;
  final int segmentIndex;
  final double segmentFraction;
  final double topologyPosition;
  final double crossTrackMeters;
  final double forwardTangentDeg;
}

class _Displacement {
  const _Displacement({required this.meters, required this.seconds});

  final double meters;
  final double seconds;
}

class _StopApproach {
  _StopApproach({
    required this.startedAt,
    required this.direction,
    required this.keptCruising,
  });

  final DateTime startedAt;
  final CampusBusLoopDirection direction;
  bool keptCruising;
}

class _TrackerSample {
  const _TrackerSample({
    required this.observedAt,
    required this.gpsTime,
    required this.point,
    required this.projection,
    required this.peakProjection,
    required this.crossTrackMeters,
    required this.signedSideMeters,
    required this.heading,
    required this.apiSpeedKmh,
    required this.speedKmh,
  });

  final DateTime observedAt;
  final DateTime? gpsTime;
  final CampusBusGeoPoint point;
  final CampusBusLoopProjection projection;
  final _PeakProjection? peakProjection;
  final double crossTrackMeters;
  final double signedSideMeters;
  final double heading;
  final double? apiSpeedKmh;
  final double speedKmh;
}

class _VehicleHistory {
  final List<_TrackerSample> samples = [];
  DateTime? lastOnlineAt;
  CampusBusLoopDirection? confirmedDirection;
  CampusBusLoopDirection? confirmedPeakDirection;
  bool confirmedPeakTrack = false;
  double confidenceScore = 0;
  double? smoothedEstimatedSpeedKmh;
  int oppositeHeadingStreak = 0;
  final Map<int, _StopApproach> stopApproaches = {};
  final Set<int> passedRegularStops = {};

  void clearPeakPasses() {
    stopApproaches.clear();
    passedRegularStops.clear();
  }
}
