import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../core/colors.dart';
import 'campus_bus_fonts.dart';
import 'campus_bus_route_data.dart';
import 'campus_bus_tracker_models.dart';

/// 普通环线站序周期（14 座站点，连续位置范围为 `[0, 14)`）。
const double _kRegularLoopPeriod = 14.0;

/// 高峰线开放站序上限（11 座站点，连续位置范围为 `[0, 10]`）。
const double _kPeakMaxPosition = 10.0;

/// 双线统一轨道线宽（逻辑像素）；俯视小巴车宽严格控制在该轨宽以内。
const double _kTrackStrokeWidth = 11.0;

/// 高峰线与普通环线并行段的中心距（13dp - 11dp = 2dp 清晰留白缝隙）。
const double _kTrackGap = 13.0;

/// 俯视顺轨小巴车体长度（逻辑像素）。
const double _kBusLength = 14.6;

/// 俯视顺轨小巴车体宽度（9.0dp < 11.0dp 轨道线宽，完整嵌于轨面内行驶）。
const double _kBusWidth = 9.0;

/// 换乘胶囊静息半高/端圆半径。
const double _kCapsuleRestRadius = 5.2;

/// 侧轨单站静息半径。
const double _kSideCircleRestRadius = 5.3;

/// 中央风云剧场站静息半径。
const double _kMidCircleRestRadius = 5.6;

/// 进站套框半径（描边 2.25dp -> 内壁约 7.5dp，稳稳包住俯视小巴）。
const double _kStationDockedRadius = 8.6;

/// 同轨在轨行驶小巴之间的最小中心距（14.6dp 车长 + 2.9dp 净距），防止会车/排队重叠。
const double _kMinInTransitSeparation = 17.5;

/// 单轨站双车同时停靠时沿轨向的对称半偏移。
const double _kSingleTrackDualHalfOffset = 7.2;

/// 站圈外扩弯月波纹最大扩散半径（严格收在站名净空之内，不压文字）。
const double _kMaxMeniscusExpand = 5.0;

/// 非聚焦线路或非高峰站点的淡化透明度。
const double _kDimmedAlpha = 0.14;

/// 横版布局最小完整逻辑宽度（紧凑尺度放大手机端一屏可见范围，宽屏自动全幅展开）。
const double _kHorizontalMinWidth = 548.0;

/// 横版布局逻辑高度。
const double _kHorizontalHeight = 296.0;

/// 两次 GPS 采样间隙内限幅航位推算的最大外推时长（秒）。
const double _kMaxDeadReckoningSec = 4.0;

/// 限幅航位推算的保守阻尼系数（防止超前过多并在下次真实 GPS 到达时回拉）。
const double _kDeadReckoningDamping = 0.85;

/// 区间连续滑行时的一阶指数跟随速率（每秒）。
const double _kPositionFollowRateInTransit = 3.2;

/// 进站捕获吸附时的一阶指数跟随速率（每秒）。
const double _kPositionFollowRateDocked = 5.6;

/// 行驶态流光与微尾迹进退平滑速率（每秒）。
const double _kKineticFollowRate = 6.5;

/// 站点与车辆的最小交互热区边长（符合触控可及性要求）。
const double _kMinTapTarget = 44.0;

/// 类港铁（MTR）+ Stringers 风格双线实时拓扑图组件，支持横/竖双版切换与俯视小巴图标。
///
/// - **横版（默认）**：贴合校园真实东西走向（西·滨江在左，东·行政楼在右），上排北路 7 站、
///   下排南路 7 站、中央竖向联络桥经过「风云剧场」；手机端流畅横滑，宽屏一屏全览；
/// - **竖版**：东·行政楼在上、西·滨江在下，7×7 对称结构一屏纵览全校 15 站；
/// - **俯视顺轨小巴**：宽 9.0dp 严控在 11dp 轨宽内，蓝/黄区分内外环，前挡风玻璃与柔和前灯光锥
///   清晰表达运行方向，轨内融色微尾流画于车站下方永不压框；
/// - **离散进站与限幅航位推算**：进站时平滑居中落入扩大站框，副标题两段式无重叠淡切；
///   未进站车辆在采样间隙按实测车速与区间米数保守外推，消除轮询间隙僵直停顿。
class CampusBusTopologyView extends StatefulWidget {
  const CampusBusTopologyView({
    super.key,
    required this.vehicles,
    required this.filter,
    required this.onVehicleTap,
    required this.onStationTap,
    this.orientation = CampusBusTopologyOrientation.horizontal,
    this.selectedVehicleId,
    this.selectedStationId,
  });

  /// 当前在线运行的小公交快照列表。
  final List<TrackedCampusBus> vehicles;

  /// 顶部线路筛选模式（全部 / 普通环线 / 高峰线）。
  final CampusBusLineFilter filter;

  /// 拓扑图布局方向（横版 / 竖版）。
  final CampusBusTopologyOrientation orientation;

  /// 点击运行车辆标记时的回调。
  final ValueChanged<TrackedCampusBus> onVehicleTap;

  /// 点击站点标记或站名标签时的回调。
  final ValueChanged<CampusBusTopologyStation> onStationTap;

  /// 当前选中的车辆 ID（为空表示未选中车辆）。
  final String? selectedVehicleId;

  /// 当前选中的站点 ID（为空表示未选中站点）。
  final String? selectedStationId;

  @override
  State<CampusBusTopologyView> createState() => _CampusBusTopologyViewState();
}

class _CampusBusTopologyViewState extends State<CampusBusTopologyView>
    with TickerProviderStateMixin {
  late final AnimationController _ambientController;
  final ScrollController _horizontalScroll = ScrollController();

  final Map<String, _VehicleMotionState> _vehicleMotions = {};
  final Map<String, _StationSpringState> _stationSprings = {
    for (final s in campusBusTopologyStations) s.id: _StationSpringState(),
  };
  final Map<String, _StationVisualNotifier> _stationNotifiers = {
    for (final s in campusBusTopologyStations)
      s.id: _StationVisualNotifier(_StationVisualState.idle),
  };
  final Map<String, TextPainter> _captionPainterCache = {};
  final ValueNotifier<int> _dynamicFrameTick = ValueNotifier<int>(0);
  final ValueNotifier<int> _vehicleTargetsTick = ValueNotifier<int>(0);

  _TopologyGeometry? _cachedGeometry;
  List<TrackedCampusBus> _latestVisible = const [];
  CampusBusMtrPalette? _latestMtrPalette;
  bool _latestReduceMotion = false;
  _TopologyFrameSnapshot _latestFrame = const _TopologyFrameSnapshot(
    vehicles: [],
    stationStates: {},
  );
  double _latestNowSec = 0.0;
  List<_RenderedVehicle> _lastTargetVehicles = const [];

  double _lastSpringSec = 0.0;
  bool _hasCenteredHorizontal = false;
  bool _showLeftFade = false;
  bool _showRightFade = false;

  double get _nowSec =>
      SchedulerBinding.instance.currentFrameTimeStamp.inMicroseconds / 1e6;

  @override
  void initState() {
    super.initState();
    _ambientController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 6),
    )..addListener(_onAmbientTick);
    _horizontalScroll.addListener(_updateHorizontalFades);

    _lastSpringSec = _nowSec;
    _syncVehicles(widget.vehicles);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAmbientTicker();
  }

  @override
  void didUpdateWidget(covariant CampusBusTopologyView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.orientation != widget.orientation) {
      _hasCenteredHorizontal = false;
    }
    _syncVehicles(widget.vehicles);
    _syncAmbientTicker();
  }

  void _updateHorizontalFades() {
    if (!_horizontalScroll.hasClients) return;
    final pos = _horizontalScroll.position;
    final left = pos.pixels > 8.0;
    final right = pos.pixels < pos.maxScrollExtent - 8.0;
    if (left != _showLeftFade || right != _showRightFade) {
      setState(() {
        _showLeftFade = left;
        _showRightFade = right;
      });
    }
  }

  void _scheduleCenterHorizontal() {
    if (_hasCenteredHorizontal) return;
    _hasCenteredHorizontal = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_horizontalScroll.hasClients) return;
      final maxExtent = _horizontalScroll.position.maxScrollExtent;
      if (maxExtent > 0) {
        _horizontalScroll.jumpTo(maxExtent / 2.0);
      }
      _updateHorizontalFades();
    });
  }

  bool _hasActiveSpringTransition() {
    for (final s in _stationSprings.values) {
      if (s.p > 0.002 || s.vel.abs() > 0.005) return true;
    }
    return false;
  }

  void _syncAmbientTicker() {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final hasVisible = _visibleVehicles(
      widget.vehicles,
      widget.filter,
    ).isNotEmpty;
    final needTicker =
        !reduceMotion && (hasVisible || _hasActiveSpringTransition());
    if (needTicker) {
      if (!_ambientController.isAnimating) {
        _lastSpringSec = _nowSec;
        _ambientController.repeat();
      }
    } else if (_ambientController.isAnimating) {
      _ambientController.stop();
    }
  }

  @override
  void dispose() {
    _ambientController.removeListener(_onAmbientTick);
    _horizontalScroll.removeListener(_updateHorizontalFades);
    _horizontalScroll.dispose();
    _ambientController.dispose();
    _dynamicFrameTick.dispose();
    _vehicleTargetsTick.dispose();
    for (final notifier in _stationNotifiers.values) {
      notifier.dispose();
    }
    for (final painter in _captionPainterCache.values) {
      painter.dispose();
    }
    _captionPainterCache.clear();
    super.dispose();
  }

  _TopologyGeometry _resolveGeometry({
    required bool isHorizontal,
    required Size size,
  }) {
    final cached = _cachedGeometry;
    if (cached != null &&
        cached.isHorizontal == isHorizontal &&
        cached.size == size) {
      return cached;
    }
    final next = isHorizontal
        ? _TopologyGeometry.computeHorizontal(size: size)
        : _TopologyGeometry.computeVertical(size: size);
    _cachedGeometry = next;
    return next;
  }

  void _syncStationNotifiers(
    Map<String, _StationVisualState> nextStates, {
    required bool notify,
  }) {
    for (final entry in nextStates.entries) {
      _stationNotifiers[entry.key]?.update(entry.value, notify: notify);
    }
  }

  bool _vehicleTargetsChanged(List<_RenderedVehicle> next) {
    final prev = _lastTargetVehicles;
    if (prev.length != next.length) return true;
    for (var i = 0; i < next.length; i++) {
      final a = prev[i];
      final b = next[i];
      if (a.shuttle.id != b.shuttle.id || a.isSelected != b.isSelected) {
        return true;
      }
      final dx = a.drawPoint.dx - b.drawPoint.dx;
      final dy = a.drawPoint.dy - b.drawPoint.dy;
      if (dx * dx + dy * dy >= 2.25) return true;
    }
    return false;
  }

  void _onAmbientTick() {
    final geometry = _cachedGeometry;
    final mtrPalette = _latestMtrPalette;
    if (!mounted || geometry == null || mtrPalette == null) return;
    final nowSec = _latestReduceMotion ? 0.0 : _nowSec;
    final frame = _computeFrame(
      visibleVehicles: _latestVisible,
      geometry: geometry,
      mtrPalette: mtrPalette,
      nowSec: nowSec,
      reduceMotion: _latestReduceMotion,
    );
    _latestNowSec = nowSec;
    _latestFrame = frame;
    _syncStationNotifiers(frame.stationStates, notify: true);
    if (_vehicleTargetsChanged(frame.vehicles)) {
      _lastTargetVehicles = frame.vehicles;
      _vehicleTargetsTick.value++;
    }
    _dynamicFrameTick.value++;
  }

  /// 提取车辆对应的原始连续轨位（未做站端压缩，供物理米数航位推算使用）。
  _TrackPos _rawTrackPosOf(TrackedCampusBus v) {
    if (v.isOnPeakTrack && v.peakTopologyPosition != null) {
      return _TrackPos(
        onPeak: true,
        pos: v.peakTopologyPosition!.clamp(0.0, _kPeakMaxPosition).toDouble(),
      );
    }
    return _TrackPos(
      onPeak: false,
      pos: _normalizeRegularPosition(v.topologyStationPosition),
    );
  }

  /// 计算车辆在无航位推算偏移时的目标显示轨位。
  _TrackPos _baseDisplayPosOf(
    TrackedCampusBus v, {
    required bool isHorizontal,
  }) {
    final dockedId = v.dockedStationId;
    if (v.isOnPeakTrack && v.peakTopologyPosition != null) {
      if (dockedId != null) {
        final peakIdx = kPeakLineStationSequence.indexOf(dockedId);
        if (peakIdx >= 0) {
          return _TrackPos(onPeak: true, pos: peakIdx.toDouble());
        }
      }
      final raw = v.peakTopologyPosition!
          .clamp(0.0, _kPeakMaxPosition)
          .toDouble();
      return _TrackPos(
        onPeak: true,
        pos: _padInTransitPeakPos(raw, isHorizontal: isHorizontal),
      );
    }

    if (dockedId != null) {
      final station = findCampusBusTopologyStation(dockedId);
      if (station != null && station.isRegularStop) {
        return _TrackPos(onPeak: false, pos: station.index.toDouble());
      }
    }
    final raw = _normalizeRegularPosition(v.topologyStationPosition);
    return _TrackPos(
      onPeak: false,
      pos: _padInTransitRegularPos(raw, isHorizontal: isHorizontal),
    );
  }

  double _targetKineticOf(TrackedCampusBus v) {
    if (v.dockedStationId != null ||
        !v.isMoving ||
        v.speedKmh < 2.0 ||
        v.direction == CampusBusLoopDirection.unknown) {
      return 0.0;
    }
    return ((v.speedKmh - 1.5) / 11.0).clamp(0.0, 1.0).toDouble();
  }

  /// 按当前 GPS 速度与方向在两次采样间隙执行保守限幅航位推算，避免轮询间隙僵直停顿。
  _TrackPos _deadReckonedTargetPos(
    TrackedCampusBus v,
    _VehicleMotionState motion, {
    required bool isHorizontal,
    required double nowSec,
    required bool reduceMotion,
  }) {
    if (v.dockedStationId != null) {
      return _baseDisplayPosOf(v, isHorizontal: isHorizontal);
    }

    var estRawPos = motion.rawBasePos;
    if (!reduceMotion &&
        v.isMoving &&
        v.speedKmh >= 2.0 &&
        v.direction != CampusBusLoopDirection.unknown) {
      final ageSec = math.max(0.0, nowSec - motion.baseUpdatedSec);
      final leadSec = math.min(ageSec, _kMaxDeadReckoningSec);
      if (leadSec > 0.0) {
        final rawLeadMeters =
            (v.speedKmh / 3.6) * _kDeadReckoningDamping * leadSec;
        final nextDist = v.nextStation?.distanceMeters;
        const stopMargin = kCampusBusStationCaptureMeters + 2.0;
        final safeLeadMeters = nextDist != null
            ? math.max(0.0, math.min(rawLeadMeters, nextDist - stopMargin))
            : rawLeadMeters;
        final segMeters = math.max(60.0, v.currentSegmentLengthMeters);
        final leadPos = (safeLeadMeters / segMeters).clamp(0.0, 0.45);
        final dirSign = v.direction == CampusBusLoopDirection.inner
            ? 1.0
            : -1.0;

        if (motion.onPeak) {
          final clamped = estRawPos.clamp(0.0, _kPeakMaxPosition).toDouble();
          final seg = clamped >= _kPeakMaxPosition
              ? 9
              : clamped.floor().clamp(0, 9);
          final nextFrac = (clamped - seg + dirSign * leadPos).clamp(
            0.005,
            0.995,
          );
          estRawPos = (seg + nextFrac).clamp(0.0, _kPeakMaxPosition).toDouble();
        } else {
          final norm = _normalizeRegularPosition(estRawPos);
          final seg = norm.floor().clamp(0, 13);
          final nextFrac = (norm - seg + dirSign * leadPos).clamp(0.005, 0.995);
          estRawPos = _normalizeRegularPosition(seg + nextFrac);
        }
      }
    }

    return motion.onPeak
        ? _TrackPos(
            onPeak: true,
            pos: _padInTransitPeakPos(estRawPos, isHorizontal: isHorizontal),
          )
        : _TrackPos(
            onPeak: false,
            pos: _padInTransitRegularPos(estRawPos, isHorizontal: isHorizontal),
          );
  }

  void _syncVehicles(List<TrackedCampusBus> nextVehicles) {
    final activeIds = <String>{};
    final nowSec = _nowSec;
    final isHorizontal =
        widget.orientation == CampusBusTopologyOrientation.horizontal;

    for (final v in nextVehicles) {
      final id = v.id;
      activeIds.add(id);

      final raw = _rawTrackPosOf(v);
      final baseDisplay = _baseDisplayPosOf(v, isHorizontal: isHorizontal);
      final existing = _vehicleMotions[id];
      if (existing == null || existing.onPeak != raw.onPeak) {
        _vehicleMotions[id] = _VehicleMotionState(
          onPeak: raw.onPeak,
          rawBasePos: raw.pos,
          lastDockedStationId: v.dockedStationId,
          baseUpdatedSec: nowSec,
          displayPos: baseDisplay.pos,
          kineticP: _targetKineticOf(v),
        );
      } else {
        final rawShift = raw.onPeak
            ? (raw.pos - existing.rawBasePos).abs()
            : _shortestRegularDelta(existing.rawBasePos, raw.pos).abs();
        if (rawShift > 1e-4 ||
            existing.lastDockedStationId != v.dockedStationId) {
          existing.rawBasePos = raw.pos;
          existing.lastDockedStationId = v.dockedStationId;
          existing.baseUpdatedSec = nowSec;
        }
      }
    }

    _vehicleMotions.removeWhere((id, _) => !activeIds.contains(id));
  }

  /// 沿真实轨道反向采样 6 个微步点，用于绘制严控在 11dp 轨宽内的弯曲微尾流。
  List<Offset> _buildWakePoints({
    required TrackedCampusBus vehicle,
    required _TrackPos currentPos,
    required _TopologyGeometry geometry,
  }) {
    final dirSign = vehicle.direction == CampusBusLoopDirection.outer
        ? -1.0
        : 1.0;
    final speedNorm = ((vehicle.speedKmh - 4.0) / 14.0)
        .clamp(0.0, 1.0)
        .toDouble();
    final tailPx = 7.0 + 6.5 * speedNorm;
    final segPx = currentPos.onPeak
        ? geometry.peakSegmentLength(
            currentPos.pos >= _kPeakMaxPosition
                ? 9
                : currentPos.pos.floor().clamp(0, 9),
          )
        : geometry.regularSegmentLength(
            _normalizeRegularPosition(currentPos.pos).floor().clamp(0, 13),
          );
    if (segPx <= 1.0) return const [];

    const steps = 5;
    final stepPos = (tailPx / segPx) / steps;
    return [
      for (var i = 0; i <= steps; i++)
        currentPos.onPeak
            ? geometry
                  .samplePeakTrack(
                    (currentPos.pos - dirSign * stepPos * i)
                        .clamp(0.0, _kPeakMaxPosition)
                        .toDouble(),
                  )
                  .point
            : geometry
                  .sampleRegularLoop(
                    _normalizeRegularPosition(
                      currentPos.pos - dirSign * stepPos * i,
                    ),
                  )
                  .point,
    ];
  }

  /// 步进各站离散进站弹簧，执行防重叠分离与泊位居中，产出只读视觉帧快照。
  _TopologyFrameSnapshot _computeFrame({
    required List<TrackedCampusBus> visibleVehicles,
    required _TopologyGeometry geometry,
    required CampusBusMtrPalette mtrPalette,
    required double nowSec,
    required bool reduceMotion,
  }) {
    final elapsed = reduceMotion ? 0.0 : math.max(0.0, nowSec - _lastSpringSec);
    if (!reduceMotion && nowSec > _lastSpringSec) {
      _lastSpringSec = nowSec;
    }

    final sorted = List<TrackedCampusBus>.from(visibleVehicles)
      ..sort((a, b) => a.id.compareTo(b.id));
    final isHorizontal = geometry.isHorizontal;

    // 1. 步进限幅航位推算与指数阻尼平滑轨位，并对非停靠的同轨近邻车辆执行沿轨防重叠分离
    final dt = math.min(elapsed, 0.75);
    final resolvedPositions = <String, _TrackPos>{};
    for (final v in sorted) {
      final raw = _rawTrackPosOf(v);
      final motion = _vehicleMotions.putIfAbsent(
        v.id,
        () => _VehicleMotionState(
          onPeak: raw.onPeak,
          rawBasePos: raw.pos,
          lastDockedStationId: v.dockedStationId,
          baseUpdatedSec: nowSec,
          displayPos: _baseDisplayPosOf(v, isHorizontal: isHorizontal).pos,
          kineticP: _targetKineticOf(v),
        ),
      );
      final target = _deadReckonedTargetPos(
        v,
        motion,
        isHorizontal: isHorizontal,
        nowSec: nowSec,
        reduceMotion: reduceMotion,
      );
      final targetK = _targetKineticOf(v);
      if (reduceMotion) {
        motion.displayPos = target.pos;
        motion.kineticP = targetK;
      } else if (dt > 0.0) {
        final rate = v.dockedStationId != null
            ? _kPositionFollowRateDocked
            : _kPositionFollowRateInTransit;
        final alpha = 1.0 - math.exp(-dt * rate);
        if (target.onPeak) {
          motion.displayPos =
              (motion.displayPos + (target.pos - motion.displayPos) * alpha)
                  .clamp(0.0, _kPeakMaxPosition)
                  .toDouble();
        } else {
          final delta = _shortestRegularDelta(motion.displayPos, target.pos);
          motion.displayPos = _normalizeRegularPosition(
            motion.displayPos + delta * alpha,
          );
        }
        final kAlpha = 1.0 - math.exp(-dt * _kKineticFollowRate);
        motion.kineticP =
            (motion.kineticP + (targetK - motion.kineticP) * kAlpha)
                .clamp(0.0, 1.0)
                .toDouble();
      }
      resolvedPositions[v.id] = _TrackPos(
        onPeak: motion.onPeak,
        pos: motion.displayPos,
      );
    }
    _separateInTransitVehicles(
      vehicles: sorted,
      positions: resolvedPositions,
      geometry: geometry,
    );

    final vehicleSamples = <String, _TrackSample>{};
    final vehicleStationP = <String, double>{};
    final vehicleCenterOverrides = <String, Offset>{};

    for (final v in sorted) {
      final pos = resolvedPositions[v.id]!;
      final sample = pos.onPeak
          ? geometry.samplePeakTrack(pos.pos)
          : geometry.sampleRegularLoop(pos.pos);
      vehicleSamples[v.id] = sample;
      vehicleStationP[v.id] = 0.0;
    }

    // 2. 离散进站态驱动每座车站的弹簧展开与单/双车泊位分配
    final stationStates = <String, _StationVisualState>{};
    for (final s in campusBusTopologyStations) {
      final isDimmed =
          (widget.filter == CampusBusLineFilter.peak && !s.isPeakStop) ||
          (widget.filter == CampusBusLineFilter.regular && !s.isRegularStop);

      final dockedVehicles = <TrackedCampusBus>[];
      if (!isDimmed) {
        for (final v in sorted) {
          if (v.isOnPeakTrack && !s.isPeakStop) continue;
          if (!v.isOnPeakTrack && !s.isRegularStop) continue;
          if (v.dockedStationId == s.id) {
            dockedVehicles.add(v);
          }
        }
      }

      final hasDocked = dockedVehicles.isNotEmpty;
      final targetP = hasDocked ? 1.0 : 0.0;
      final primaryVehicle = hasDocked ? dockedVehicles.first : null;

      final spring = _stationSprings[s.id]!;
      if (primaryVehicle != null) {
        spring.activeVehicleId = primaryVehicle.id;
        spring.activeVehicleCount = dockedVehicles.length;
        spring.activeDirection = primaryVehicle.direction;
        spring.activeRingColor = mtrPalette.directionColorFor(
          primaryVehicle.direction,
        );
        spring.activeInkColor = mtrPalette.directionInkFor(
          primaryVehicle.direction,
        );
      }

      _stepSpring(
        spring,
        target: targetP,
        elapsedSec: elapsed,
        reduceMotion: reduceMotion,
        kOpen: 210.0,
        cOpen: 23.0,
        kClose: 155.0,
        cClose: 25.0,
      );

      final multiDocked = dockedVehicles.length >= 2;
      if (hasDocked) {
        spring.dualDocked = multiDocked;
      } else if (spring.p <= 0.002) {
        spring.activeVehicleId = null;
        spring.activeVehicleCount = 0;
        spring.dualDocked = false;
      }

      final clampedP = spring.p.clamp(0.0, 1.0);
      if (hasDocked) {
        if (s.isInterchange) {
          final regularAnchor = geometry.stationCenter(s);
          final peakAnchor = geometry.peakAnchor(s);
          final capsuleCenter = Offset(
            (regularAnchor.dx + peakAnchor.dx) / 2,
            (regularAnchor.dy + peakAnchor.dy) / 2,
          );

          if (!multiDocked) {
            // 单车停靠换乘胶囊：平滑居中至胶囊正中，被放大站框对称包住
            final v = dockedVehicles.first;
            final sample = vehicleSamples[v.id]!;
            final dist = (sample.point - capsuleCenter).distance;
            final blend = _smoothstepUnit(1.0 - (dist - 2.0) / 14.0) * clampedP;
            vehicleCenterOverrides[v.id] = Offset.lerp(
              sample.point,
              capsuleCenter,
              blend,
            )!;
            vehicleStationP[v.id] = math.max(
              vehicleStationP[v.id] ?? 0.0,
              clampedP,
            );
          } else {
            // 双车停靠换乘胶囊：分占两端对称泊位（横版为上下泊位、竖版为左右泊位）
            final hasPeak = dockedVehicles.any((v) => v.isOnPeakTrack);
            final hasReg = dockedVehicles.any((v) => !v.isOnPeakTrack);
            for (var i = 0; i < dockedVehicles.length; i++) {
              final v = dockedVehicles[i];
              final Offset bayPt;
              if (hasPeak && hasReg) {
                bayPt = v.isOnPeakTrack ? peakAnchor : regularAnchor;
              } else {
                bayPt = i.isEven ? regularAnchor : peakAnchor;
              }
              final sample = vehicleSamples[v.id]!;
              final dist = (sample.point - bayPt).distance;
              final slotBlend =
                  _smoothstepUnit(1.0 - (dist - 1.5) / 14.0) * clampedP;
              vehicleCenterOverrides[v.id] = Offset.lerp(
                sample.point,
                bayPt,
                slotBlend,
              )!;
              vehicleStationP[v.id] = math.max(
                vehicleStationP[v.id] ?? 0.0,
                clampedP,
              );
            }
          }
        } else {
          // 单轨站（单线圆站 / 中央风云剧场）
          final center = geometry.stationCenter(s);
          // 决定双车对称展开轴向：沿该站所处轨道的切线方向
          final dualAlongX = isHorizontal
              ? s.side != CampusBusTopologySide.centerPeakBridge
              : s.side == CampusBusTopologySide.centerPeakBridge;
          for (var i = 0; i < dockedVehicles.length; i++) {
            final v = dockedVehicles[i];
            final sample = vehicleSamples[v.id]!;
            Offset targetPt = center;
            if (multiDocked) {
              final sign = i.isEven ? -1.0 : 1.0;
              targetPt = dualAlongX
                  ? Offset(
                      center.dx + sign * _kSingleTrackDualHalfOffset,
                      center.dy,
                    )
                  : Offset(
                      center.dx,
                      center.dy + sign * _kSingleTrackDualHalfOffset,
                    );
            }
            final dist = (sample.point - targetPt).distance;
            final slotBlend =
                _smoothstepUnit(1.0 - (dist - 1.5) / 14.0) * clampedP;
            if (multiDocked) {
              vehicleCenterOverrides[v.id] = Offset.lerp(
                sample.point,
                targetPt,
                slotBlend,
              )!;
            }
            vehicleStationP[v.id] = math.max(
              vehicleStationP[v.id] ?? 0.0,
              clampedP,
            );
          }
        }
      } else if (clampedP > 0.02) {
        for (final v in sorted) {
          if (v.isOnPeakTrack && !s.isPeakStop) continue;
          if (!v.isOnPeakTrack && !s.isRegularStop) continue;
          final anchor = v.isOnPeakTrack
              ? geometry.peakAnchor(s)
              : geometry.stationCenter(s);
          final dist = (vehicleSamples[v.id]!.point - anchor).distance;
          if (dist < 14.0) {
            final cavityP =
                _smoothstepUnit(1.0 - (dist - 2.0) / 12.0) * clampedP;
            vehicleStationP[v.id] = math.max(
              vehicleStationP[v.id] ?? 0.0,
              cavityP,
            );
          }
        }
      }

      stationStates[s.id] = _StationVisualState(
        dockP: isDimmed ? 0.0 : spring.p,
        activeVehicleId: spring.activeVehicleId,
        activeVehicleCount: spring.activeVehicleCount,
        ringColor: spring.activeRingColor ?? mtrPalette.innerRing,
        inkColor: spring.activeInkColor ?? mtrPalette.innerRingInk,
        dualDocked: spring.dualDocked,
      );
    }

    // 3. 构造最终渲染车辆列表（含俯视顺轨小巴朝向与弯曲微尾流）
    final rendered = <_RenderedVehicle>[];
    for (final v in sorted) {
      final sample = vehicleSamples[v.id]!;
      final drawPoint = vehicleCenterOverrides[v.id] ?? sample.point;
      final headingAngle = switch (v.direction) {
        CampusBusLoopDirection.inner => sample.angleRad,
        CampusBusLoopDirection.outer => sample.angleRad + math.pi,
        CampusBusLoopDirection.unknown => sample.angleRad,
      };
      final inStationP = vehicleStationP[v.id] ?? 0.0;
      final kineticP = _vehicleMotions[v.id]?.kineticP ?? 0.0;
      final effectiveKinetic = kineticP * (1.0 - inStationP);
      final wakePoints = effectiveKinetic > 0.04
          ? _buildWakePoints(
              vehicle: v,
              currentPos: resolvedPositions[v.id]!,
              geometry: geometry,
            )
          : const <Offset>[];

      rendered.add(
        _RenderedVehicle(
          shuttle: v,
          drawPoint: drawPoint,
          headingAngle: headingAngle,
          inStationP: inStationP,
          kineticP: kineticP,
          wakePoints: wakePoints,
          isSelected: v.id == widget.selectedVehicleId,
        ),
      );
    }

    rendered.sort((a, b) {
      if (a.isSelected == b.isSelected) return 0;
      return a.isSelected ? 1 : -1;
    });

    if (sorted.isEmpty &&
        !_hasActiveSpringTransition() &&
        _ambientController.isAnimating) {
      _ambientController.stop();
    }

    return _TopologyFrameSnapshot(
      vehicles: rendered,
      stationStates: stationStates,
    );
  }

  @override
  Widget build(BuildContext context) {
    final appPalette = AppPalette.of(context);
    final mtrPalette = CampusBusMtrPalette.of(context);
    final visible = _visibleVehicles(widget.vehicles, widget.filter);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final isHorizontal =
        widget.orientation == CampusBusTopologyOrientation.horizontal;

    return LayoutBuilder(
      builder: (context, constraints) {
        final viewportWidth = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 358.0;

        if (isHorizontal) {
          final needsScroll = viewportWidth < _kHorizontalMinWidth;
          final canvasWidth = needsScroll
              ? _kHorizontalMinWidth
              : math.min(viewportWidth, 860.0);
          final geometry = _resolveGeometry(
            isHorizontal: true,
            size: Size(canvasWidth, _kHorizontalHeight),
          );
          if (needsScroll) {
            _scheduleCenterHorizontal();
          }

          final board = _buildAnimatedBoard(
            width: canvasWidth,
            height: _kHorizontalHeight,
            geometry: geometry,
            visible: visible,
            appPalette: appPalette,
            mtrPalette: mtrPalette,
            reduceMotion: reduceMotion,
          );

          if (!needsScroll) {
            return Center(child: board);
          }

          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                children: [
                  SingleChildScrollView(
                    key: const ValueKey('campus-bus-horizontal-scroll'),
                    controller: _horizontalScroll,
                    scrollDirection: Axis.horizontal,
                    physics: const BouncingScrollPhysics(),
                    child: board,
                  ),
                  if (_showLeftFade)
                    Positioned(
                      left: 0,
                      top: 0,
                      bottom: 0,
                      width: 18,
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.centerLeft,
                              end: Alignment.centerRight,
                              colors: [
                                appPalette.surface,
                                appPalette.surface.withValues(alpha: 0.0),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (_showRightFade)
                    Positioned(
                      right: 0,
                      top: 0,
                      bottom: 0,
                      width: 18,
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.centerRight,
                              end: Alignment.centerLeft,
                              colors: [
                                appPalette.surface,
                                appPalette.surface.withValues(alpha: 0.0),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                '← 左右滑动浏览东西全线 →',
                style: TextStyle(fontSize: 10, color: appPalette.hint),
              ),
            ],
          );
        }

        final height = (viewportWidth * 1.46).clamp(508.0, 568.0);
        final geometry = _resolveGeometry(
          isHorizontal: false,
          size: Size(viewportWidth, height),
        );
        return _buildAnimatedBoard(
          width: viewportWidth,
          height: height,
          geometry: geometry,
          visible: visible,
          appPalette: appPalette,
          mtrPalette: mtrPalette,
          reduceMotion: reduceMotion,
        );
      },
    );
  }

  Widget _buildAnimatedBoard({
    required double width,
    required double height,
    required _TopologyGeometry geometry,
    required List<TrackedCampusBus> visible,
    required AppPalette appPalette,
    required CampusBusMtrPalette mtrPalette,
    required bool reduceMotion,
  }) {
    _latestVisible = visible;
    _latestMtrPalette = mtrPalette;
    _latestReduceMotion = reduceMotion;
    final nowSec = reduceMotion ? 0.0 : _nowSec;
    final frame = _computeFrame(
      visibleVehicles: visible,
      geometry: geometry,
      mtrPalette: mtrPalette,
      nowSec: nowSec,
      reduceMotion: reduceMotion,
    );
    _latestNowSec = nowSec;
    _latestFrame = frame;
    _lastTargetVehicles = frame.vehicles;
    _syncStationNotifiers(frame.stationStates, notify: false);

    return SizedBox(
      width: width,
      height: height,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // 静态轨道与东西方位文字层：仅在几何/筛选/主题变更时重绘，动画帧零开销。
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _CampusBusStaticTrackPainter(
                    geometry: geometry,
                    filter: widget.filter,
                    appPalette: appPalette,
                    mtrPalette: mtrPalette,
                    captionCache: _captionPainterCache,
                  ),
                ),
              ),
            ),
          ),
          // 动态尾流、进站波纹、站点标点与小公交车辆层：由帧信号直接驱动重绘，不重建子树。
          Positioned.fill(
            child: IgnorePointer(
              child: RepaintBoundary(
                child: CustomPaint(
                  painter: _CampusBusDynamicLayerPainter(
                    repaint: _dynamicFrameTick,
                    geometry: geometry,
                    filter: widget.filter,
                    appPalette: appPalette,
                    mtrPalette: mtrPalette,
                    selectedStationId: widget.selectedStationId,
                    reduceMotion: reduceMotion,
                    readFrame: () => _latestFrame,
                    readNowSec: () => _latestNowSec,
                  ),
                ),
              ),
            ),
          ),
          // 15 座站点交互层各自订阅独立状态，纯行驶帧零重建。
          for (final station in campusBusTopologyStations)
            ValueListenableBuilder<_StationVisualState>(
              valueListenable: _stationNotifiers[station.id]!,
              builder: (context, state, _) => _buildStationInteractive(
                station: station,
                geometry: geometry,
                mtrPalette: mtrPalette,
                state: state,
              ),
            ),
          // 车辆点击热区层仅在车辆列表变化或屏幕位移超过 1.5dp 时轻量刷新。
          Positioned.fill(
            child: ValueListenableBuilder<int>(
              valueListenable: _vehicleTargetsTick,
              builder: (context, _, _) => Stack(
                clipBehavior: Clip.none,
                children: [
                  for (final item in _latestFrame.vehicles)
                    _buildVehicleHitTarget(item),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStationInteractive({
    required CampusBusTopologyStation station,
    required _TopologyGeometry geometry,
    required CampusBusMtrPalette mtrPalette,
    required _StationVisualState state,
  }) {
    final isSelected = station.id == widget.selectedStationId;
    final isDimmed =
        (widget.filter == CampusBusLineFilter.peak && !station.isPeakStop) ||
        (widget.filter == CampusBusLineFilter.regular &&
            !station.isRegularStop);
    final opacity = isDimmed ? _kDimmedAlpha : 1.0;

    final zhFontSize = geometry.isHorizontal
        ? 10.8
        : (geometry.isCompact ? 11.4 : 12.6);
    final enFontSize = geometry.isHorizontal
        ? 7.8
        : (geometry.isCompact ? 8.0 : 8.6);
    final p = isDimmed ? 0.0 : state.dockP.clamp(0.0, 1.0).toDouble();
    final zhColor = Color.lerp(
      mtrPalette.mtrPrimaryText,
      state.inkColor,
      _smoothstepUnit(p),
    )!.withValues(alpha: opacity);

    // 两段式互不相交顺序淡切：前半程 [0, 0.42] 英文先淡出归零，
    // 后半程 [0.56, 1.0] 进站提示再淡入，任意中间帧都绝不叠字。
    final enOpacity = (1.0 - p / 0.42).clamp(0.0, 1.0).toDouble();
    final arriveOpacity = ((p - 0.56) / 0.44).clamp(0.0, 1.0).toDouble();

    Widget buildSubtitle(CrossAxisAlignment align) {
      final alignment = switch (align) {
        CrossAxisAlignment.end => Alignment.centerRight,
        CrossAxisAlignment.center => Alignment.center,
        _ => Alignment.centerLeft,
      };
      final textAlign = switch (align) {
        CrossAxisAlignment.end => TextAlign.right,
        CrossAxisAlignment.center => TextAlign.center,
        _ => TextAlign.left,
      };
      final showArrive = arriveOpacity > 0.01 && state.activeVehicleId != null;
      final isMulti = state.activeVehicleCount >= 2;

      return Stack(
        alignment: alignment,
        children: [
          Opacity(
            opacity: enOpacity,
            child: Text(
              station.enName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: textAlign,
              style: CampusBusFonts.enStation(
                color: mtrPalette.mtrSecondaryText.withValues(alpha: opacity),
                fontSize: enFontSize,
                fontWeight: FontWeight.w600,
                height: 1.1,
              ),
            ),
          ),
          if (showArrive)
            Opacity(
              opacity: arriveOpacity,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: alignment,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Container(
                      width: 4.4,
                      height: 4.4,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: state.inkColor.withValues(alpha: opacity),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: '进站 · ',
                            style: TextStyle(
                              fontSize: enFontSize + 0.2,
                              fontWeight: FontWeight.w600,
                              height: 1.0,
                              color: state.inkColor.withValues(alpha: opacity),
                            ),
                          ),
                          TextSpan(
                            text: isMulti
                                ? '${state.activeVehicleCount} 辆'
                                : state.activeVehicleId!,
                            style: isMulti
                                ? TextStyle(
                                    fontSize: enFontSize + 0.2,
                                    fontWeight: FontWeight.w700,
                                    height: 1.0,
                                    color: state.inkColor.withValues(
                                      alpha: opacity,
                                    ),
                                  )
                                : CampusBusFonts.badge(
                                    color: state.inkColor.withValues(
                                      alpha: opacity,
                                    ),
                                    fontSize: enFontSize + 0.3,
                                    height: 1.0,
                                  ),
                          ),
                        ],
                      ),
                      maxLines: 1,
                    ),
                  ],
                ),
              ),
            ),
        ],
      );
    }

    if (geometry.isHorizontal) {
      return _buildHorizontalStationInteractive(
        station: station,
        geometry: geometry,
        mtrPalette: mtrPalette,
        isSelected: isSelected,
        opacity: opacity,
        zhFontSize: zhFontSize,
        zhColor: zhColor,
        buildSubtitle: buildSubtitle,
      );
    }

    return _buildVerticalStationInteractive(
      station: station,
      geometry: geometry,
      mtrPalette: mtrPalette,
      isSelected: isSelected,
      opacity: opacity,
      zhFontSize: zhFontSize,
      zhColor: zhColor,
      buildSubtitle: buildSubtitle,
    );
  }

  Widget _buildHorizontalStationInteractive({
    required CampusBusTopologyStation station,
    required _TopologyGeometry geometry,
    required CampusBusMtrPalette mtrPalette,
    required bool isSelected,
    required double opacity,
    required double zhFontSize,
    required Color zhColor,
    required Widget Function(CrossAxisAlignment) buildSubtitle,
  }) {
    final anchor = geometry.stationCenter(station);

    if (station.side == CampusBusTopologySide.centerPeakBridge) {
      const hitLeftOffset = 14.0;
      const hitW = 112.0;
      const hitH = 64.0;
      return Positioned(
        left: anchor.dx - hitLeftOffset,
        top: anchor.dy - hitH / 2,
        width: hitW,
        height: hitH,
        child: Semantics(
          button: true,
          selected: isSelected,
          label: '${station.zhName}（${station.enName}），高峰线停靠站',
          child: GestureDetector(
            key: ValueKey('campus-bus-station-${station.id}'),
            behavior: HitTestBehavior.opaque,
            onTap: () => widget.onStationTap(station),
            child: Opacity(
              opacity: opacity,
              child: Padding(
                padding: const EdgeInsets.only(left: hitLeftOffset + 13.5),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5.5,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: mtrPalette.peakLine,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: const Text(
                        '高峰',
                        style: TextStyle(
                          fontSize: 8.2,
                          fontWeight: FontWeight.w700,
                          height: 1.1,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(height: 2.5),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        station.zhName,
                        maxLines: 1,
                        style: CampusBusFonts.zhStation(
                          color: zhColor,
                          fontSize: zhFontSize,
                          fontWeight: FontWeight.w800,
                          height: 1.1,
                        ),
                      ),
                    ),
                    const SizedBox(height: 1.5),
                    buildSubtitle(CrossAxisAlignment.start),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    final isTop = station.side == CampusBusTopologySide.leftNorthRoad;
    final colW = (geometry.colSpacing - 3.0).clamp(56.0, 96.0);
    final stopType = station.isInterchange ? '普通环线与高峰线共站' : '普通环线站';
    const labelClearance = 14.0;
    const hitSpan = 68.0;

    if (isTop) {
      return Positioned(
        left: anchor.dx - colW / 2,
        top: geometry.outerTop - hitSpan + 16.0,
        width: colW,
        height: hitSpan,
        child: Semantics(
          button: true,
          selected: isSelected,
          label: '${station.zhName}（${station.enName}），$stopType',
          child: GestureDetector(
            key: ValueKey('campus-bus-station-${station.id}'),
            behavior: HitTestBehavior.opaque,
            onTap: () => widget.onStationTap(station),
            child: Padding(
              padding: const EdgeInsets.only(bottom: 16.0 + labelClearance),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      station.zhName,
                      maxLines: 1,
                      textAlign: TextAlign.center,
                      style: CampusBusFonts.zhStation(
                        color: zhColor,
                        fontSize: zhFontSize,
                        fontWeight: FontWeight.w800,
                        height: 1.12,
                      ),
                    ),
                  ),
                  const SizedBox(height: 1.5),
                  SizedBox(
                    width: colW,
                    child: buildSubtitle(CrossAxisAlignment.center),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Positioned(
      left: anchor.dx - colW / 2,
      top: geometry.outerBottom - 16.0,
      width: colW,
      height: hitSpan,
      child: Semantics(
        button: true,
        selected: isSelected,
        label: '${station.zhName}（${station.enName}），$stopType',
        child: GestureDetector(
          key: ValueKey('campus-bus-station-${station.id}'),
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.onStationTap(station),
          child: Padding(
            padding: const EdgeInsets.only(top: 16.0 + labelClearance),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.start,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    station.zhName,
                    maxLines: 1,
                    textAlign: TextAlign.center,
                    style: CampusBusFonts.zhStation(
                      color: zhColor,
                      fontSize: zhFontSize,
                      fontWeight: FontWeight.w800,
                      height: 1.12,
                    ),
                  ),
                ),
                const SizedBox(height: 1.5),
                SizedBox(
                  width: colW,
                  child: buildSubtitle(CrossAxisAlignment.center),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildVerticalStationInteractive({
    required CampusBusTopologyStation station,
    required _TopologyGeometry geometry,
    required CampusBusMtrPalette mtrPalette,
    required bool isSelected,
    required double opacity,
    required double zhFontSize,
    required Color zhColor,
    required Widget Function(CrossAxisAlignment) buildSubtitle,
  }) {
    if (station.side == CampusBusTopologySide.centerPeakBridge) {
      final center = geometry.stationCenter(station);
      final hitW = math.max(82.0, geometry.innerCorridorWidth - 2.0);
      const bridgeLocalY = 54.0;
      const hitH = 96.0;
      const verticalClearance = 13.0;

      return Positioned(
        left: center.dx - hitW / 2,
        top: center.dy - bridgeLocalY,
        width: hitW,
        height: hitH,
        child: Semantics(
          button: true,
          selected: isSelected,
          label: '${station.zhName}（${station.enName}），高峰线停靠站',
          child: GestureDetector(
            key: ValueKey('campus-bus-station-${station.id}'),
            behavior: HitTestBehavior.opaque,
            onTap: () => widget.onStationTap(station),
            child: Opacity(
              opacity: opacity,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: hitH - bridgeLocalY + verticalClearance,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5.5,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: mtrPalette.peakLine,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: const Text(
                            '高峰',
                            style: TextStyle(
                              fontSize: 8.5,
                              fontWeight: FontWeight.w700,
                              height: 1.1,
                              color: Colors.white,
                            ),
                          ),
                        ),
                        const SizedBox(height: 2.5),
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            station.zhName,
                            maxLines: 1,
                            textAlign: TextAlign.center,
                            style: CampusBusFonts.zhStation(
                              color: zhColor,
                              fontSize: zhFontSize,
                              fontWeight: FontWeight.w800,
                              height: 1.1,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    top: bridgeLocalY + verticalClearance,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: buildSubtitle(CrossAxisAlignment.center),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final anchor = geometry.stationCenter(station);
    final isLeft = station.side == CampusBusTopologySide.leftNorthRoad;
    final labelWidth = geometry.labelWidth;
    final hitHeight = _kMinTapTarget + 4.0;
    final top = anchor.dy - hitHeight / 2;

    final double left;
    final double hitWidth;
    final double textPaddingLeft;
    final double textPaddingRight;

    if (isLeft) {
      left = geometry.outerLeft - geometry.labelGap - labelWidth;
      hitWidth = labelWidth + geometry.labelGap + _kTrackGap + 14.0;
      textPaddingLeft = 0;
      textPaddingRight = geometry.labelGap + _kTrackGap + 14.0;
    } else {
      left = geometry.outerRight - _kTrackGap - 14.0;
      hitWidth = _kTrackGap + 14.0 + geometry.labelGap + labelWidth;
      textPaddingLeft = _kTrackGap + 14.0 + geometry.labelGap;
      textPaddingRight = 0;
    }

    final stopType = station.isInterchange ? '普通环线与高峰线共站' : '普通环线站';
    final crossAlign = isLeft
        ? CrossAxisAlignment.end
        : CrossAxisAlignment.start;
    final boxAlign = isLeft ? Alignment.centerRight : Alignment.centerLeft;

    return Positioned(
      left: left,
      top: top,
      width: hitWidth,
      height: hitHeight,
      child: Semantics(
        button: true,
        selected: isSelected,
        label: '${station.zhName}（${station.enName}），$stopType',
        child: GestureDetector(
          key: ValueKey('campus-bus-station-${station.id}'),
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.onStationTap(station),
          child: Padding(
            padding: EdgeInsets.only(
              left: textPaddingLeft,
              right: textPaddingRight,
            ),
            child: Align(
              alignment: boxAlign,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: crossAlign,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: boxAlign,
                    child: Text(
                      station.zhName,
                      maxLines: 1,
                      textAlign: isLeft ? TextAlign.right : TextAlign.left,
                      style: CampusBusFonts.zhStation(
                        color: zhColor,
                        fontSize: zhFontSize,
                        fontWeight: FontWeight.w800,
                        height: 1.12,
                      ),
                    ),
                  ),
                  const SizedBox(height: 1.5),
                  SizedBox(width: labelWidth, child: buildSubtitle(crossAlign)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildVehicleHitTarget(_RenderedVehicle item) {
    final v = item.shuttle;
    final nextText = v.nextStation == null
        ? ''
        : '，下一站${v.nextStation!.station.zhName}';
    final semanticLabel = '小公交 ${v.id}，${v.direction.label}$nextText';

    return Positioned(
      left: item.drawPoint.dx - _kMinTapTarget / 2,
      top: item.drawPoint.dy - _kMinTapTarget / 2,
      width: _kMinTapTarget,
      height: _kMinTapTarget,
      child: Semantics(
        button: true,
        selected: item.isSelected,
        label: semanticLabel,
        child: GestureDetector(
          key: ValueKey('campus-bus-vehicle-${v.id}'),
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.onVehicleTap(v),
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}

List<TrackedCampusBus> _visibleVehicles(
  List<TrackedCampusBus> vehicles,
  CampusBusLineFilter filter,
) {
  if (filter == CampusBusLineFilter.regular) {
    return vehicles.where((v) => !v.isOnPeakTrack).toList(growable: false);
  }
  return vehicles;
}

double _normalizeRegularPosition(double value) {
  if (!value.isFinite) return 0.0;
  final mod = value % _kRegularLoopPeriod;
  return mod < 0 ? mod + _kRegularLoopPeriod : mod;
}

double _shortestRegularDelta(double from, double to) {
  var diff = (to - from) % _kRegularLoopPeriod;
  if (diff < 0) diff += _kRegularLoopPeriod;
  if (diff > _kRegularLoopPeriod / 2) diff -= _kRegularLoopPeriod;
  return diff;
}

/// 普通环线各区间的站端安全净空比例（使未进站小巴与两端静息站框保持清晰间隔）。
double _regularSegmentPad(int seg, {required bool isHorizontal}) {
  if (seg == 6 || seg == 13) return isHorizontal ? 0.12 : 0.10;
  return isHorizontal ? 0.18 : 0.22;
}

/// 高峰线各区间的站端安全净空比例。
double _peakSegmentPad(int seg, {required bool isHorizontal}) {
  if (seg == 0 || seg == 9) return isHorizontal ? 0.14 : 0.12;
  if (seg == 4 || seg == 5) return isHorizontal ? 0.28 : 0.30;
  return isHorizontal ? 0.18 : 0.22;
}

double _padInTransitRegularPos(double rawPos, {required bool isHorizontal}) {
  final norm = _normalizeRegularPosition(rawPos);
  final seg = norm.floor().clamp(0, 13);
  final frac = (norm - seg).clamp(0.0, 1.0);
  final pad = _regularSegmentPad(seg, isHorizontal: isHorizontal);
  return _normalizeRegularPosition(seg + pad + (1.0 - 2.0 * pad) * frac);
}

double _padInTransitPeakPos(double rawPos, {required bool isHorizontal}) {
  final clamped = rawPos.clamp(0.0, _kPeakMaxPosition).toDouble();
  final seg = clamped >= _kPeakMaxPosition ? 9 : clamped.floor().clamp(0, 9);
  final frac = (clamped - seg).clamp(0.0, 1.0);
  final pad = _peakSegmentPad(seg, isHorizontal: isHorizontal);
  return (seg + pad + (1.0 - 2.0 * pad) * frac)
      .clamp(0.0, _kPeakMaxPosition)
      .toDouble();
}

/// 对同一轨道上未停靠的近邻行驶小巴做轻柔沿轨排斥，防止会车或弯道排队追尾重叠。
void _separateInTransitVehicles({
  required List<TrackedCampusBus> vehicles,
  required Map<String, _TrackPos> positions,
  required _TopologyGeometry geometry,
}) {
  final regularIds = <String>[];
  final peakIds = <String>[];
  for (final v in vehicles) {
    if (v.dockedStationId != null) continue;
    final p = positions[v.id];
    if (p == null) continue;
    if (p.onPeak) {
      peakIds.add(v.id);
    } else {
      regularIds.add(v.id);
    }
  }

  _relaxTrackGroup(
    ids: regularIds,
    positions: positions,
    onPeak: false,
    geometry: geometry,
  );
  _relaxTrackGroup(
    ids: peakIds,
    positions: positions,
    onPeak: true,
    geometry: geometry,
  );
}

void _relaxTrackGroup({
  required List<String> ids,
  required Map<String, _TrackPos> positions,
  required bool onPeak,
  required _TopologyGeometry geometry,
}) {
  if (ids.length < 2) return;
  final isHorizontal = geometry.isHorizontal;

  Offset samplePoint(double pos) => onPeak
      ? geometry.samplePeakTrack(pos).point
      : geometry.sampleRegularLoop(pos).point;

  double clampToSegment(double originalPos, double nextPos) {
    if (onPeak) {
      final seg = originalPos >= _kPeakMaxPosition
          ? 9
          : originalPos.floor().clamp(0, 9);
      final pad = _peakSegmentPad(seg, isHorizontal: isHorizontal);
      return nextPos.clamp(seg + pad, seg + 1.0 - pad).toDouble();
    }
    final norm = _normalizeRegularPosition(originalPos);
    final seg = norm.floor().clamp(0, 13);
    final pad = _regularSegmentPad(seg, isHorizontal: isHorizontal);
    final delta = _shortestRegularDelta(norm, nextPos);
    final shifted = (norm - seg) + delta;
    return _normalizeRegularPosition(
      seg + shifted.clamp(pad, 1.0 - pad).toDouble(),
    );
  }

  final origins = <String, double>{
    for (final id in ids) id: positions[id]!.pos,
  };

  for (var iter = 0; iter < 4; iter++) {
    ids.sort((a, b) => positions[a]!.pos.compareTo(positions[b]!.pos));
    for (var i = 0; i < ids.length; i++) {
      final nextIdx = i + 1;
      if (nextIdx >= ids.length && (onPeak || ids.length <= 2)) break;
      final idA = ids[i];
      final idB = ids[nextIdx % ids.length];
      if (idA == idB) continue;

      final posA = positions[idA]!.pos;
      final posB = positions[idB]!.pos;
      final dist = (samplePoint(posB) - samplePoint(posA)).distance;
      if (dist >= _kMinInTransitSeparation) continue;

      final segLen = onPeak
          ? geometry.peakSegmentLength(posA.floor().clamp(0, 9))
          : geometry.regularSegmentLength(
              _normalizeRegularPosition(posA).floor().clamp(0, 13),
            );
      if (segLen <= 1.0) continue;

      final needDp = (_kMinInTransitSeparation - dist) * 0.54;
      final shiftPos = (needDp / segLen).clamp(0.01, 0.28);
      final forwardSign = onPeak
          ? (posB >= posA ? 1.0 : -1.0)
          : (_shortestRegularDelta(posA, posB) >= 0 ? 1.0 : -1.0);

      final nextA = clampToSegment(
        origins[idA]!,
        onPeak
            ? posA - forwardSign * shiftPos
            : _normalizeRegularPosition(posA - forwardSign * shiftPos),
      );
      final nextB = clampToSegment(
        origins[idB]!,
        onPeak
            ? posB + forwardSign * shiftPos
            : _normalizeRegularPosition(posB + forwardSign * shiftPos),
      );

      positions[idA] = _TrackPos(onPeak: onPeak, pos: nextA);
      positions[idB] = _TrackPos(onPeak: onPeak, pos: nextB);
    }
  }
}

double _smoothstepUnit(double x) {
  final u = x.clamp(0.0, 1.0);
  return u * u * (3.0 - 2.0 * u);
}

void _stepSpring(
  _StationSpringState state, {
  required double target,
  required double elapsedSec,
  required bool reduceMotion,
  required double kOpen,
  required double cOpen,
  required double kClose,
  required double cClose,
}) {
  if (reduceMotion) {
    state.p = target;
    state.vel = 0.0;
    return;
  }
  if (elapsedSec <= 0.0) return;

  const fixedStep = 1.0 / 60.0;
  var remaining = math.min(elapsedSec, 0.75);
  while (remaining > 1e-5) {
    final dt = math.min(remaining, fixedStep);
    remaining -= dt;
    final opening = target >= state.p;
    final k = opening ? kOpen : kClose;
    final c = opening ? cOpen : cClose;
    final acc = (target - state.p) * k - state.vel * c;
    state.vel += acc * dt;
    state.p += state.vel * dt;
    if (state.p < 0.0) {
      state.p = 0.0;
      state.vel = 0.0;
    }
    if ((target - state.p).abs() < 0.001 && state.vel.abs() < 0.005) {
      state.p = target;
      state.vel = 0.0;
      break;
    }
  }
}

class _TrackPos {
  const _TrackPos({required this.onPeak, required this.pos});
  final bool onPeak;
  final double pos;
}

class _VehicleMotionState {
  _VehicleMotionState({
    required this.onPeak,
    required this.rawBasePos,
    required this.lastDockedStationId,
    required this.baseUpdatedSec,
    required this.displayPos,
    required this.kineticP,
  });

  final bool onPeak;
  double rawBasePos;
  String? lastDockedStationId;
  double baseUpdatedSec;
  double displayPos;
  double kineticP;
}

class _StationSpringState {
  double p = 0.0;
  double vel = 0.0;
  String? activeVehicleId;
  int activeVehicleCount = 0;
  CampusBusLoopDirection activeDirection = CampusBusLoopDirection.inner;
  Color? activeRingColor;
  Color? activeInkColor;
  bool dualDocked = false;
}

class _StationVisualState {
  const _StationVisualState({
    required this.dockP,
    required this.activeVehicleId,
    required this.activeVehicleCount,
    required this.ringColor,
    required this.inkColor,
    required this.dualDocked,
  });

  static const idle = _StationVisualState(
    dockP: 0.0,
    activeVehicleId: null,
    activeVehicleCount: 0,
    ringColor: Color(0xFF38BDF8),
    inkColor: Color(0xFF0284C7),
    dualDocked: false,
  );

  final double dockP;
  final String? activeVehicleId;
  final int activeVehicleCount;
  final Color ringColor;
  final Color inkColor;
  final bool dualDocked;

  bool visualsEqual(_StationVisualState other) =>
      (dockP - other.dockP).abs() <= 0.002 &&
      activeVehicleId == other.activeVehicleId &&
      activeVehicleCount == other.activeVehicleCount &&
      ringColor == other.ringColor &&
      inkColor == other.inkColor &&
      dualDocked == other.dualDocked;
}

class _StationVisualNotifier extends ChangeNotifier
    implements ValueListenable<_StationVisualState> {
  _StationVisualNotifier(this._value);

  _StationVisualState _value;

  @override
  _StationVisualState get value => _value;

  void update(_StationVisualState next, {required bool notify}) {
    if (_value.visualsEqual(next)) return;
    _value = next;
    if (notify) notifyListeners();
  }
}

class _RenderedVehicle {
  const _RenderedVehicle({
    required this.shuttle,
    required this.drawPoint,
    required this.headingAngle,
    required this.inStationP,
    required this.kineticP,
    required this.wakePoints,
    required this.isSelected,
  });

  final TrackedCampusBus shuttle;
  final Offset drawPoint;
  final double headingAngle;
  final double inStationP;
  final double kineticP;
  final List<Offset> wakePoints;
  final bool isSelected;
}

class _TopologyFrameSnapshot {
  const _TopologyFrameSnapshot({
    required this.vehicles,
    required this.stationStates,
  });

  final List<_RenderedVehicle> vehicles;
  final Map<String, _StationVisualState> stationStates;
}

class _TrackSample {
  const _TrackSample({required this.point, required this.angleRad});
  final Offset point;
  final double angleRad;
}

/// 横/竖双版统一几何模型（14 站普通环线 + 11 站经风云剧场 S 形高峰线）。
class _TopologyGeometry {
  _TopologyGeometry({
    required this.orientation,
    required this.size,
    required this.outerRect,
    required this.innerRect,
    required this.outerRadius,
    required this.innerRadius,
    required this.rowYs,
    required this.colXs,
    required this.labelWidth,
    required this.labelGap,
    required this.isCompact,
  }) {
    _peakPath = isHorizontal
        ? _buildHorizontalPeakPath()
        : _buildVerticalPeakPath();
  }

  final CampusBusTopologyOrientation orientation;
  final Size size;
  final Rect outerRect;
  final Rect innerRect;
  final double outerRadius;
  final double innerRadius;
  final List<double> rowYs;
  final List<double> colXs;
  final double labelWidth;
  final double labelGap;
  final bool isCompact;

  late final Path _peakPath;

  bool get isHorizontal =>
      orientation == CampusBusTopologyOrientation.horizontal;
  double get outerLeft => outerRect.left;
  double get outerRight => outerRect.right;
  double get outerTop => outerRect.top;
  double get outerBottom => outerRect.bottom;
  double get innerLeft => innerRect.left;
  double get innerRight => innerRect.right;
  double get innerTop => innerRect.top;
  double get innerBottom => innerRect.bottom;
  double get centerX => outerRect.center.dx;
  double get centerY => outerRect.center.dy;
  double get bridgeY => isHorizontal ? centerY : rowYs[3];
  double get bridgeX => isHorizontal ? colXs[3] : centerX;
  double get innerCorridorWidth => math.max(0.0, innerRight - innerLeft);
  double get colSpacing => colXs.length >= 2 ? (colXs[1] - colXs[0]).abs() : 84;
  Path get peakPath => _peakPath;

  /// 普通环线第 [seg] 段（0..13）在画布上的近似弧长（逻辑像素）。
  double regularSegmentLength(int seg) {
    if (isHorizontal) {
      if (seg == 6 || seg == 13) {
        final vert = math.max(0.0, outerRect.height - 2 * outerRadius);
        final stub = math.max(0.0, colXs[0] - (outerLeft + outerRadius));
        return 2 * stub + math.pi * outerRadius + vert;
      }
      return colSpacing;
    }
    if (seg == 6 || seg == 13) {
      final horiz = math.max(0.0, outerRect.width - 2 * outerRadius);
      final stub = math.max(0.0, rowYs[0] - (outerTop + outerRadius));
      return 2 * stub + math.pi * outerRadius + horiz;
    }
    return (rowYs[1] - rowYs[0]).abs();
  }

  /// 高峰线第 [seg] 段（0..9）在画布上的近似弧长（逻辑像素）。
  double peakSegmentLength(int seg) {
    if (isHorizontal) {
      if (seg == 0 || seg == 9) {
        final vert = math.max(0.0, innerRect.height - 2 * innerRadius);
        final stub = math.max(0.0, colXs[0] - (innerLeft + innerRadius));
        return 2 * stub + math.pi * innerRadius + vert;
      }
      if (seg == 4 || seg == 5) {
        return math.max(1.0, (innerBottom - innerTop) / 2.0);
      }
      return colSpacing;
    }
    if (seg == 0 || seg == 9) {
      final horiz = math.max(0.0, innerRect.width - 2 * innerRadius);
      final stub = math.max(0.0, rowYs[0] - (innerTop + innerRadius));
      return 2 * stub + math.pi * innerRadius + horiz;
    }
    if (seg == 4 || seg == 5) {
      return innerCorridorWidth / 2.0;
    }
    return (rowYs[1] - rowYs[0]).abs();
  }

  static _TopologyGeometry computeHorizontal({required Size size}) {
    final width = size.width;
    const outerLeft = 32.0;
    final outerRight = math.max(outerLeft + 360.0, width - 32.0);
    const outerTop = 82.0;
    const outerBottom = 214.0;
    final outerRect = Rect.fromLTRB(
      outerLeft,
      outerTop,
      outerRight,
      outerBottom,
    );
    const outerRadius = 24.0;
    final innerRect = outerRect.deflate(_kTrackGap);
    const innerRadius = outerRadius - _kTrackGap; // 11.0

    final firstColX = outerLeft + 44.0;
    final lastColX = outerRight - 44.0;
    final colXs = List<double>.generate(
      7,
      (i) => firstColX + (lastColX - firstColX) * (i / 6.0),
    );

    return _TopologyGeometry(
      orientation: CampusBusTopologyOrientation.horizontal,
      size: size,
      outerRect: outerRect,
      innerRect: innerRect,
      outerRadius: outerRadius,
      innerRadius: innerRadius,
      rowYs: const [],
      colXs: colXs,
      labelWidth: 63.0,
      labelGap: 14.0,
      isCompact: false,
    );
  }

  static _TopologyGeometry computeVertical({required Size size}) {
    final width = size.width;
    final height = size.height;
    final isCompact = width < 330.0;
    final maxContentWidth = width >= 520.0 ? 480.0 : width;
    final outerPad = isCompact ? 4.0 : 6.0;
    final labelGap = isCompact ? 14.5 : 17.5;
    final available = (maxContentWidth - outerPad * 2 - labelGap * 2).clamp(
      176.0,
      480.0,
    );
    final trackWidth = (available * 0.34).clamp(90.0, 142.0);
    final labelWidth = ((available - trackWidth) / 2).clamp(62.0, 160.0);

    const topPad = 30.0;
    const bottomPad = 30.0;
    final outerLeft = (width - trackWidth) / 2;
    final outerRight = outerLeft + trackWidth;
    final outerTop = topPad;
    final outerBottom = math.max(outerTop + 260.0, height - bottomPad);
    final outerRect = Rect.fromLTRB(
      outerLeft,
      outerTop,
      outerRight,
      outerBottom,
    );

    const outerRadius = 26.0;
    final innerRect = outerRect.deflate(_kTrackGap);
    const innerRadius = outerRadius - _kTrackGap; // 13.0

    final firstRowY = outerTop + outerRadius + 16.0;
    final lastRowY = outerBottom - outerRadius - 16.0;
    final rowYs = List<double>.generate(
      7,
      (i) => firstRowY + (lastRowY - firstRowY) * (i / 6.0),
    );

    return _TopologyGeometry(
      orientation: CampusBusTopologyOrientation.vertical,
      size: size,
      outerRect: outerRect,
      innerRect: innerRect,
      outerRadius: outerRadius,
      innerRadius: innerRadius,
      rowYs: rowYs,
      colXs: const [],
      labelWidth: labelWidth,
      labelGap: labelGap,
      isCompact: isCompact,
    );
  }

  /// 横版高峰线 S 形路径：行政楼南(右下) → 东 U 弯 → 行政楼北..明德楼(上排) → 中央竖桥风云剧场 → 中苑老食堂..滨江楼(下排) → 西 U 弯 → 滨江食堂(左上)。
  Path _buildHorizontalPeakPath() {
    const br = 10.0;
    final xm = colXs[3];
    final p = Path();
    p.moveTo(colXs[6], innerBottom);
    p.lineTo(innerRight - innerRadius, innerBottom);
    p.arcToPoint(
      Offset(innerRight, innerBottom - innerRadius),
      radius: Radius.circular(innerRadius),
      clockwise: false,
    );
    p.lineTo(innerRight, innerTop + innerRadius);
    p.arcToPoint(
      Offset(innerRight - innerRadius, innerTop),
      radius: Radius.circular(innerRadius),
      clockwise: false,
    );
    p.lineTo(xm + br, innerTop);
    p.quadraticBezierTo(xm, innerTop, xm, innerTop + br);
    p.lineTo(xm, innerBottom - br);
    p.quadraticBezierTo(xm, innerBottom, xm - br, innerBottom);
    p.lineTo(innerLeft + innerRadius, innerBottom);
    p.arcToPoint(
      Offset(innerLeft, innerBottom - innerRadius),
      radius: Radius.circular(innerRadius),
      clockwise: true,
    );
    p.lineTo(innerLeft, innerTop + innerRadius);
    p.arcToPoint(
      Offset(innerLeft + innerRadius, innerTop),
      radius: Radius.circular(innerRadius),
      clockwise: true,
    );
    p.lineTo(colXs[0], innerTop);
    return p;
  }

  /// 竖版高峰线 S 形路径。
  Path _buildVerticalPeakPath() {
    const br = 10.0;
    final p = Path();
    p.moveTo(innerRight, rowYs[0]);
    p.lineTo(innerRight, innerTop + innerRadius);
    p.arcToPoint(
      Offset(innerRight - innerRadius, innerTop),
      radius: Radius.circular(innerRadius),
      clockwise: false,
    );
    p.lineTo(innerLeft + innerRadius, innerTop);
    p.arcToPoint(
      Offset(innerLeft, innerTop + innerRadius),
      radius: Radius.circular(innerRadius),
      clockwise: false,
    );
    p.lineTo(innerLeft, bridgeY - br);
    p.quadraticBezierTo(innerLeft, bridgeY, innerLeft + br, bridgeY);
    p.lineTo(innerRight - br, bridgeY);
    p.quadraticBezierTo(innerRight, bridgeY, innerRight, bridgeY + br);
    p.lineTo(innerRight, innerBottom - innerRadius);
    p.arcToPoint(
      Offset(innerRight - innerRadius, innerBottom),
      radius: Radius.circular(innerRadius),
      clockwise: true,
    );
    p.lineTo(innerLeft + innerRadius, innerBottom);
    p.arcToPoint(
      Offset(innerLeft, innerBottom - innerRadius),
      radius: Radius.circular(innerRadius),
      clockwise: true,
    );
    p.lineTo(innerLeft, rowYs[6]);
    return p;
  }

  /// 站点在普通环线外轨（或中央桥）上的中心锚点。
  Offset stationCenter(CampusBusTopologyStation station) {
    if (isHorizontal) {
      if (station.side == CampusBusTopologySide.centerPeakBridge) {
        return Offset(colXs[3], centerY);
      }
      final x = colXs[6 - station.sideOrder.clamp(0, 6)];
      return station.side == CampusBusTopologySide.leftNorthRoad
          ? Offset(x, outerTop)
          : Offset(x, outerBottom);
    }
    final y = rowYs[station.sideOrder.clamp(0, 6)];
    return switch (station.side) {
      CampusBusTopologySide.leftNorthRoad => Offset(outerLeft, y),
      CampusBusTopologySide.rightSouthRoad => Offset(outerRight, y),
      CampusBusTopologySide.centerPeakBridge => Offset(centerX, bridgeY),
    };
  }

  /// 站点在高峰线内轨（或中央桥）上的锚点。
  Offset peakAnchor(CampusBusTopologyStation station) {
    if (isHorizontal) {
      if (station.side == CampusBusTopologySide.centerPeakBridge) {
        return Offset(colXs[3], centerY);
      }
      final x = colXs[6 - station.sideOrder.clamp(0, 6)];
      return station.side == CampusBusTopologySide.leftNorthRoad
          ? Offset(x, innerTop)
          : Offset(x, innerBottom);
    }
    final y = rowYs[station.sideOrder.clamp(0, 6)];
    return switch (station.side) {
      CampusBusTopologySide.leftNorthRoad => Offset(innerLeft, y),
      CampusBusTopologySide.rightSouthRoad => Offset(innerRight, y),
      CampusBusTopologySide.centerPeakBridge => Offset(centerX, bridgeY),
    };
  }

  /// 将普通环线连续站序 `pos ∈ [0, 14)` 映射到外轨点与顺时针切线角。
  _TrackSample sampleRegularLoop(double rawPos) => isHorizontal
      ? _sampleHorizontalRegular(rawPos)
      : _sampleVerticalRegular(rawPos);

  /// 将高峰线连续站序 `pos ∈ [0, 10]` 映射到紫轨 S 形路径点与正向切线角。
  _TrackSample samplePeakTrack(double rawPos) => isHorizontal
      ? _sampleHorizontalPeak(rawPos)
      : _sampleVerticalPeak(rawPos);

  _TrackSample _sampleHorizontalRegular(double rawPos) {
    final pos = _normalizeRegularPosition(rawPos);
    final r = outerRadius;
    final stubLen = math.max(0.0, colXs[0] - (outerLeft + r));
    final vertLen = math.max(0.0, outerRect.height - 2 * r);
    final arcLen = (math.pi / 2) * r;
    final curveTotal = 2 * stubLen + 2 * arcLen + vertLen;

    // 0..6: 下排南路（东→西：col 6 -> col 0）
    if (pos < 6.0) {
      final seg = pos.floor().clamp(0, 5);
      final frac = pos - seg;
      final x = colXs[6 - seg] + (colXs[5 - seg] - colXs[6 - seg]) * frac;
      return _TrackSample(point: Offset(x, outerBottom), angleRad: math.pi);
    }
    // 6..7: 左端西 U 弯（滨江楼 -> 滨江食堂，顺时针向上）
    if (pos < 7.0) {
      var d = (pos - 6.0) * curveTotal;
      if (d <= stubLen) {
        return _TrackSample(
          point: Offset(colXs[0] - d, outerBottom),
          angleRad: math.pi,
        );
      }
      d -= stubLen;
      if (d <= arcLen) {
        final theta = math.pi / 2 + d / r;
        return _TrackSample(
          point: Offset(
            outerLeft + r + r * math.cos(theta),
            outerBottom - r + r * math.sin(theta),
          ),
          angleRad: theta + math.pi / 2,
        );
      }
      d -= arcLen;
      if (d <= vertLen) {
        return _TrackSample(
          point: Offset(outerLeft, (outerBottom - r) - d),
          angleRad: -math.pi / 2,
        );
      }
      d -= vertLen;
      if (d <= arcLen) {
        final theta = math.pi + d / r;
        return _TrackSample(
          point: Offset(
            outerLeft + r + r * math.cos(theta),
            outerTop + r + r * math.sin(theta),
          ),
          angleRad: theta + math.pi / 2,
        );
      }
      d -= arcLen;
      return _TrackSample(
        point: Offset(outerLeft + r + d, outerTop),
        angleRad: 0.0,
      );
    }
    // 7..13: 上排北路（西→东：col 0 -> col 6）
    if (pos < 13.0) {
      final local = pos - 7.0;
      final seg = local.floor().clamp(0, 5);
      final frac = local - seg;
      final x = colXs[seg] + (colXs[seg + 1] - colXs[seg]) * frac;
      return _TrackSample(point: Offset(x, outerTop), angleRad: 0.0);
    }
    // 13..14: 右端东 U 弯（行政楼北 -> 行政楼南，顺时针向下）
    var d = (pos - 13.0) * curveTotal;
    if (d <= stubLen) {
      return _TrackSample(point: Offset(colXs[6] + d, outerTop), angleRad: 0.0);
    }
    d -= stubLen;
    if (d <= arcLen) {
      final theta = -math.pi / 2 + d / r;
      return _TrackSample(
        point: Offset(
          outerRight - r + r * math.cos(theta),
          outerTop + r + r * math.sin(theta),
        ),
        angleRad: theta + math.pi / 2,
      );
    }
    d -= arcLen;
    if (d <= vertLen) {
      return _TrackSample(
        point: Offset(outerRight, outerTop + r + d),
        angleRad: math.pi / 2,
      );
    }
    d -= vertLen;
    if (d <= arcLen) {
      final theta = d / r;
      return _TrackSample(
        point: Offset(
          outerRight - r + r * math.cos(theta),
          outerBottom - r + r * math.sin(theta),
        ),
        angleRad: theta + math.pi / 2,
      );
    }
    d -= arcLen;
    return _TrackSample(
      point: Offset((outerRight - r) - d, outerBottom),
      angleRad: math.pi,
    );
  }

  _TrackSample _sampleHorizontalPeak(double rawPos) {
    final pos = rawPos.clamp(0.0, _kPeakMaxPosition).toDouble();
    final r = innerRadius;
    final stubLen = math.max(0.0, (innerRight - r) - colXs[6]);
    final vertLen = math.max(0.0, innerRect.height - 2 * r);
    final arcLen = (math.pi / 2) * r;
    final curveTotal = 2 * stubLen + 2 * arcLen + vertLen;

    // 0..1: 右端东 U 弯（行政楼南 -> 行政楼北，逆时针向上）
    if (pos < 1.0) {
      var d = pos * curveTotal;
      if (d <= stubLen) {
        return _TrackSample(
          point: Offset(colXs[6] + d, innerBottom),
          angleRad: 0.0,
        );
      }
      d -= stubLen;
      if (d <= arcLen) {
        final theta = math.pi / 2 - d / r;
        return _TrackSample(
          point: Offset(
            innerRight - r + r * math.cos(theta),
            innerBottom - r + r * math.sin(theta),
          ),
          angleRad: theta - math.pi / 2,
        );
      }
      d -= arcLen;
      if (d <= vertLen) {
        return _TrackSample(
          point: Offset(innerRight, (innerBottom - r) - d),
          angleRad: -math.pi / 2,
        );
      }
      d -= vertLen;
      if (d <= arcLen) {
        final theta = -d / r;
        return _TrackSample(
          point: Offset(
            innerRight - r + r * math.cos(theta),
            innerTop + r + r * math.sin(theta),
          ),
          angleRad: theta - math.pi / 2,
        );
      }
      d -= arcLen;
      return _TrackSample(
        point: Offset((innerRight - r) - d, innerTop),
        angleRad: math.pi,
      );
    }
    // 1..4: 上排右到左（行政楼北 -> 明德楼）
    if (pos < 4.0) {
      final local = pos - 1.0;
      final seg = local.floor().clamp(0, 2);
      final frac = local - seg;
      final x = colXs[6 - seg] + (colXs[5 - seg] - colXs[6 - seg]) * frac;
      return _TrackSample(point: Offset(x, innerTop), angleRad: math.pi);
    }
    // 4..6: 中央竖桥（明德楼 -> 风云剧场 -> 中苑老食堂）
    if (pos < 6.0) {
      final u = (pos - 4.0) / 2.0;
      return _TrackSample(
        point: Offset(colXs[3], innerTop + (innerBottom - innerTop) * u),
        angleRad: math.pi / 2,
      );
    }
    // 6..9: 下排右到左（中苑老食堂 -> 滨江楼）
    if (pos < 9.0) {
      final local = pos - 6.0;
      final seg = local.floor().clamp(0, 2);
      final frac = local - seg;
      final x = colXs[3 - seg] + (colXs[2 - seg] - colXs[3 - seg]) * frac;
      return _TrackSample(point: Offset(x, innerBottom), angleRad: math.pi);
    }
    // 9..10: 左端西 U 弯（滨江楼 -> 滨江食堂，顺时针向上）
    var d = (pos - 9.0) * curveTotal;
    if (d <= stubLen) {
      return _TrackSample(
        point: Offset(colXs[0] - d, innerBottom),
        angleRad: math.pi,
      );
    }
    d -= stubLen;
    if (d <= arcLen) {
      final theta = math.pi / 2 + d / r;
      return _TrackSample(
        point: Offset(
          innerLeft + r + r * math.cos(theta),
          innerBottom - r + r * math.sin(theta),
        ),
        angleRad: theta + math.pi / 2,
      );
    }
    d -= arcLen;
    if (d <= vertLen) {
      return _TrackSample(
        point: Offset(innerLeft, (innerBottom - r) - d),
        angleRad: -math.pi / 2,
      );
    }
    d -= vertLen;
    if (d <= arcLen) {
      final theta = math.pi + d / r;
      return _TrackSample(
        point: Offset(
          innerLeft + r + r * math.cos(theta),
          innerTop + r + r * math.sin(theta),
        ),
        angleRad: theta + math.pi / 2,
      );
    }
    d -= arcLen;
    return _TrackSample(
      point: Offset(innerLeft + r + d, innerTop),
      angleRad: 0.0,
    );
  }

  _TrackSample _sampleVerticalRegular(double rawPos) {
    final pos = _normalizeRegularPosition(rawPos);
    final r = outerRadius;
    final straightTop = outerTop + r;
    final straightBottom = outerBottom - r;
    final horizLen = math.max(0.0, outerRect.width - 2 * r);
    final arcLen = (math.pi / 2) * r;
    final stubLen = math.max(0.0, rowYs[0] - straightTop);
    final curveTotal = 2 * stubLen + 2 * arcLen + horizLen;

    if (pos < 6.0) {
      final seg = pos.floor().clamp(0, 5);
      final frac = pos - seg;
      final y = rowYs[seg] + (rowYs[seg + 1] - rowYs[seg]) * frac;
      return _TrackSample(point: Offset(outerRight, y), angleRad: math.pi / 2);
    }

    if (pos < 7.0) {
      var d = (pos - 6.0) * curveTotal;
      if (d <= stubLen) {
        return _TrackSample(
          point: Offset(outerRight, rowYs[6] + d),
          angleRad: math.pi / 2,
        );
      }
      d -= stubLen;
      if (d <= arcLen) {
        final theta = d / r;
        return _TrackSample(
          point: Offset(
            outerRight - r + r * math.cos(theta),
            straightBottom + r * math.sin(theta),
          ),
          angleRad: theta + math.pi / 2,
        );
      }
      d -= arcLen;
      if (d <= horizLen) {
        return _TrackSample(
          point: Offset((outerRight - r) - d, outerBottom),
          angleRad: math.pi,
        );
      }
      d -= horizLen;
      if (d <= arcLen) {
        final theta = math.pi / 2 + d / r;
        return _TrackSample(
          point: Offset(
            outerLeft + r + r * math.cos(theta),
            straightBottom + r * math.sin(theta),
          ),
          angleRad: theta + math.pi / 2,
        );
      }
      d -= arcLen;
      return _TrackSample(
        point: Offset(outerLeft, straightBottom - d),
        angleRad: -math.pi / 2,
      );
    }

    if (pos < 13.0) {
      final local = pos - 7.0;
      final seg = local.floor().clamp(0, 5);
      final frac = local - seg;
      final fromRow = 6 - seg;
      final toRow = 5 - seg;
      final y = rowYs[fromRow] + (rowYs[toRow] - rowYs[fromRow]) * frac;
      return _TrackSample(point: Offset(outerLeft, y), angleRad: -math.pi / 2);
    }

    var d = (pos - 13.0) * curveTotal;
    if (d <= stubLen) {
      return _TrackSample(
        point: Offset(outerLeft, rowYs[0] - d),
        angleRad: -math.pi / 2,
      );
    }
    d -= stubLen;
    if (d <= arcLen) {
      final theta = math.pi + d / r;
      return _TrackSample(
        point: Offset(
          outerLeft + r + r * math.cos(theta),
          straightTop + r * math.sin(theta),
        ),
        angleRad: theta + math.pi / 2,
      );
    }
    d -= arcLen;
    if (d <= horizLen) {
      return _TrackSample(
        point: Offset((outerLeft + r) + d, outerTop),
        angleRad: 0.0,
      );
    }
    d -= horizLen;
    if (d <= arcLen) {
      final theta = 1.5 * math.pi + d / r;
      return _TrackSample(
        point: Offset(
          outerRight - r + r * math.cos(theta),
          straightTop + r * math.sin(theta),
        ),
        angleRad: theta + math.pi / 2,
      );
    }
    d -= arcLen;
    return _TrackSample(
      point: Offset(outerRight, straightTop + d),
      angleRad: math.pi / 2,
    );
  }

  _TrackSample _sampleVerticalPeak(double rawPos) {
    final pos = rawPos.clamp(0.0, _kPeakMaxPosition).toDouble();
    final r = innerRadius;
    final horizLen = math.max(0.0, innerRect.width - 2 * r);
    final arcLen = (math.pi / 2) * r;
    final stubLen = math.max(0.0, rowYs[0] - (innerTop + r));
    final curveTotal = 2 * stubLen + 2 * arcLen + horizLen;

    if (pos < 1.0) {
      var d = pos * curveTotal;
      if (d <= stubLen) {
        return _TrackSample(
          point: Offset(innerRight, rowYs[0] - d),
          angleRad: -math.pi / 2,
        );
      }
      d -= stubLen;
      if (d <= arcLen) {
        final theta = -d / r;
        return _TrackSample(
          point: Offset(
            innerRight - r + r * math.cos(theta),
            innerTop + r + r * math.sin(theta),
          ),
          angleRad: theta - math.pi / 2,
        );
      }
      d -= arcLen;
      if (d <= horizLen) {
        return _TrackSample(
          point: Offset((innerRight - r) - d, innerTop),
          angleRad: math.pi,
        );
      }
      d -= horizLen;
      if (d <= arcLen) {
        final theta = -math.pi / 2 - d / r;
        return _TrackSample(
          point: Offset(
            innerLeft + r + r * math.cos(theta),
            innerTop + r + r * math.sin(theta),
          ),
          angleRad: theta - math.pi / 2,
        );
      }
      d -= arcLen;
      return _TrackSample(
        point: Offset(innerLeft, innerTop + r + d),
        angleRad: math.pi / 2,
      );
    }

    if (pos < 4.0) {
      final local = pos - 1.0;
      final seg = local.floor().clamp(0, 2);
      final frac = local - seg;
      final y = rowYs[seg] + (rowYs[seg + 1] - rowYs[seg]) * frac;
      return _TrackSample(point: Offset(innerLeft, y), angleRad: math.pi / 2);
    }

    if (pos < 6.0) {
      final u = (pos - 4.0) / 2.0;
      final x = innerLeft + (innerRight - innerLeft) * u;
      return _TrackSample(point: Offset(x, bridgeY), angleRad: 0.0);
    }

    if (pos < 9.0) {
      final local = pos - 6.0;
      final seg = local.floor().clamp(0, 2);
      final frac = local - seg;
      final y = rowYs[3 + seg] + (rowYs[4 + seg] - rowYs[3 + seg]) * frac;
      return _TrackSample(point: Offset(innerRight, y), angleRad: math.pi / 2);
    }

    var d = (pos - 9.0) * curveTotal;
    if (d <= stubLen) {
      return _TrackSample(
        point: Offset(innerRight, rowYs[6] + d),
        angleRad: math.pi / 2,
      );
    }
    d -= stubLen;
    if (d <= arcLen) {
      final theta = d / r;
      return _TrackSample(
        point: Offset(
          innerRight - r + r * math.cos(theta),
          innerBottom - r + r * math.sin(theta),
        ),
        angleRad: theta + math.pi / 2,
      );
    }
    d -= arcLen;
    if (d <= horizLen) {
      return _TrackSample(
        point: Offset((innerRight - r) - d, innerBottom),
        angleRad: math.pi,
      );
    }
    d -= horizLen;
    if (d <= arcLen) {
      final theta = math.pi / 2 + d / r;
      return _TrackSample(
        point: Offset(
          innerLeft + r + r * math.cos(theta),
          innerBottom - r + r * math.sin(theta),
        ),
        angleRad: theta + math.pi / 2,
      );
    }
    d -= arcLen;
    return _TrackSample(
      point: Offset(innerLeft, innerBottom - r - d),
      angleRad: -math.pi / 2,
    );
  }
}

class _StationShape {
  const _StationShape({
    required this.isCapsule,
    required this.x1,
    required this.y1,
    required this.x2,
    required this.y2,
    required this.radius,
  });

  final bool isCapsule;
  final double x1;
  final double y1;
  final double x2;
  final double y2;
  final double radius;

  double get cx => (x1 + x2) / 2;
  double get cy => (y1 + y2) / 2;
  bool get isVertical => (y2 - y1).abs() > (x2 - x1).abs();

  RRect toRRect([double extraRadius = 0.0]) {
    final rad = math.max(0.5, radius + extraRadius);
    final left = math.min(x1, x2) - rad;
    final right = math.max(x1, x2) + rad;
    final top = math.min(y1, y2) - rad;
    final bottom = math.max(y1, y2) + rad;
    return RRect.fromRectAndRadius(
      Rect.fromLTRB(left, top, right, bottom),
      Radius.circular(rad),
    );
  }
}

/// 静态轨道与东西方位标识绘制器（独立于高频车辆动画层，缓存已布局的 `TextPainter`）。
class _CampusBusStaticTrackPainter extends CustomPainter {
  const _CampusBusStaticTrackPainter({
    required this.geometry,
    required this.filter,
    required this.appPalette,
    required this.mtrPalette,
    required this.captionCache,
  });

  final _TopologyGeometry geometry;
  final CampusBusLineFilter filter;
  final AppPalette appPalette;
  final CampusBusMtrPalette mtrPalette;
  final Map<String, TextPainter> captionCache;

  @override
  void paint(Canvas canvas, Size size) {
    _drawOrientationCaptions(canvas);
    _drawTracks(canvas);
  }

  void _drawOrientationCaptions(Canvas canvas) {
    final style = CampusBusFonts.zhStation(
      color: appPalette.hint,
      fontSize: 10.0,
      fontWeight: FontWeight.w800,
      height: 1.0,
    );
    if (geometry.isHorizontal) {
      _paintVerticalCaption(
        canvas,
        text: '西·滨江',
        style: style,
        center: Offset(13.0, geometry.centerY),
      );
      _paintVerticalCaption(
        canvas,
        text: '东·行政楼',
        style: style,
        center: Offset(geometry.size.width - 13.0, geometry.centerY),
      );
      return;
    }
    _paintCenteredText(
      canvas,
      text: '东 · 行政楼',
      style: style,
      center: Offset(geometry.centerX, geometry.outerTop - 16.0),
    );
    _paintCenteredText(
      canvas,
      text: '西 · 滨江',
      style: style,
      center: Offset(geometry.centerX, geometry.outerBottom + 16.0),
    );
  }

  void _drawTracks(Canvas canvas) {
    final regularAlpha = filter == CampusBusLineFilter.peak
        ? _kDimmedAlpha
        : 1.0;
    final peakAlpha = filter == CampusBusLineFilter.regular
        ? _kDimmedAlpha
        : 1.0;

    final outerRRect = RRect.fromRectAndRadius(
      geometry.outerRect,
      Radius.circular(geometry.outerRadius),
    );
    final regularPaint = Paint()
      ..color = mtrPalette.regularLine.withValues(alpha: regularAlpha)
      ..style = PaintingStyle.stroke
      ..strokeWidth = _kTrackStrokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final peakPaint = Paint()
      ..color = mtrPalette.peakLine.withValues(alpha: peakAlpha)
      ..style = PaintingStyle.stroke
      ..strokeWidth = _kTrackStrokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    canvas.drawRRect(outerRRect, regularPaint);
    canvas.drawPath(geometry.peakPath, peakPaint);
  }

  void _paintCenteredText(
    Canvas canvas, {
    required String text,
    required TextStyle style,
    required Offset center,
  }) {
    final colorValue = style.color?.toARGB32() ?? 0;
    final key = '$text|$colorValue|${style.fontSize}';
    final painter = captionCache.putIfAbsent(
      key,
      () => TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout(),
    );
    painter.paint(
      canvas,
      Offset(center.dx - painter.width / 2, center.dy - painter.height / 2),
    );
  }

  void _paintVerticalCaption(
    Canvas canvas, {
    required String text,
    required TextStyle style,
    required Offset center,
  }) {
    final chars = text.runes.map(String.fromCharCode).toList(growable: false);
    const step = 13.5;
    final startY = center.dy - ((chars.length - 1) * step) / 2.0;
    for (var i = 0; i < chars.length; i++) {
      _paintCenteredText(
        canvas,
        text: chars[i],
        style: style,
        center: Offset(center.dx, startY + i * step),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _CampusBusStaticTrackPainter oldDelegate) =>
      oldDelegate.geometry.orientation != geometry.orientation ||
      oldDelegate.geometry.size != geometry.size ||
      oldDelegate.filter != filter ||
      oldDelegate.appPalette.hint != appPalette.hint ||
      oldDelegate.mtrPalette.regularLine != mtrPalette.regularLine ||
      oldDelegate.mtrPalette.peakLine != mtrPalette.peakLine;
}

/// 动态前景绘制器：仅绘制尾流、进站波纹、站点标记与小公交车辆，由 `repaint` 信号直接驱动。
class _CampusBusDynamicLayerPainter extends CustomPainter {
  const _CampusBusDynamicLayerPainter({
    required Listenable repaint,
    required this.geometry,
    required this.filter,
    required this.appPalette,
    required this.mtrPalette,
    required this.selectedStationId,
    required this.reduceMotion,
    required this.readFrame,
    required this.readNowSec,
  }) : super(repaint: repaint);

  final _TopologyGeometry geometry;
  final CampusBusLineFilter filter;
  final AppPalette appPalette;
  final CampusBusMtrPalette mtrPalette;
  final String? selectedStationId;
  final bool reduceMotion;
  final ValueGetter<_TopologyFrameSnapshot> readFrame;
  final ValueGetter<double> readNowSec;

  @override
  void paint(Canvas canvas, Size size) {
    final frame = readFrame();
    final nowSec = readNowSec();
    _drawTrackWakes(canvas, frame.vehicles, nowSec);
    _drawDockRipples(canvas, frame.stationStates, nowSec);
    _drawStations(canvas, frame.stationStates);
    _drawVehicles(canvas, frame.vehicles);
  }

  _StationShape _stationShape(
    CampusBusTopologyStation station,
    double dockP,
    bool dualDocked,
  ) {
    final p = math.max(0.0, dockP);
    if (station.isInterchange) {
      final outer = geometry.stationCenter(station);
      final inner = geometry.peakAnchor(station);
      final rad =
          _kCapsuleRestRadius +
          (_kStationDockedRadius - _kCapsuleRestRadius) * p;
      return _StationShape(
        isCapsule: true,
        x1: math.min(outer.dx, inner.dx),
        y1: math.min(outer.dy, inner.dy),
        x2: math.max(outer.dx, inner.dx),
        y2: math.max(outer.dy, inner.dy),
        radius: rad,
      );
    }

    final center = geometry.stationCenter(station);
    final rest = station.side == CampusBusTopologySide.centerPeakBridge
        ? _kMidCircleRestRadius
        : _kSideCircleRestRadius;
    final rad = rest + (_kStationDockedRadius - rest) * p;
    final dualSpan = dualDocked
        ? _kSingleTrackDualHalfOffset * p.clamp(0.0, 1.0)
        : 0.0;
    if (dualSpan > 0.2) {
      final dualAlongX = geometry.isHorizontal
          ? station.side != CampusBusTopologySide.centerPeakBridge
          : station.side == CampusBusTopologySide.centerPeakBridge;
      return _StationShape(
        isCapsule: true,
        x1: dualAlongX ? center.dx - dualSpan : center.dx,
        y1: dualAlongX ? center.dy : center.dy - dualSpan,
        x2: dualAlongX ? center.dx + dualSpan : center.dx,
        y2: dualAlongX ? center.dy : center.dy + dualSpan,
        radius: rad,
      );
    }
    return _StationShape(
      isCapsule: false,
      x1: center.dx,
      y1: center.dy,
      x2: center.dx,
      y2: center.dy,
      radius: rad,
    );
  }

  /// 绘制行驶态车辆的轨内弯曲微尾流（位于轨道表面、车站标记下方，严控在 11dp 轨宽内）。
  void _drawTrackWakes(
    Canvas canvas,
    List<_RenderedVehicle> vehicles,
    double nowSec,
  ) {
    final pulse = reduceMotion ? 0.85 : (0.76 + 0.24 * math.sin(nowSec * 4.0));
    for (final item in vehicles) {
      final pts = item.wakePoints;
      if (pts.length < 2) continue;
      final effectiveK =
          item.kineticP * (1.0 - item.inStationP.clamp(0.0, 1.0));
      if (effectiveK <= 0.04) continue;
      final ringColor = mtrPalette.directionColorFor(item.shuttle.direction);
      final wakeCoreColor = Color.lerp(ringColor, Colors.white, 0.50)!;
      final segCount = pts.length - 1;
      for (var i = 0; i < segCount; i++) {
        final frac = i / segCount;
        final fade = math.pow(1.0 - frac, 1.85).toDouble() * effectiveK * pulse;
        if (fade <= 0.01) continue;
        final width = 4.0 + (0.9 - 4.0) * frac;
        canvas.drawLine(
          pts[i],
          pts[i + 1],
          Paint()
            ..color = ringColor.withValues(alpha: (0.28 * fade).clamp(0.0, 1.0))
            ..strokeWidth = width
            ..strokeCap = StrokeCap.round,
        );
        canvas.drawLine(
          pts[i],
          pts[i + 1],
          Paint()
            ..color = wakeCoreColor.withValues(
              alpha: (0.16 * fade).clamp(0.0, 1.0),
            )
            ..strokeWidth = math.max(0.5, width * 0.28)
            ..strokeCap = StrokeCap.round,
        );
      }
    }
  }

  void _drawDockRipples(
    Canvas canvas,
    Map<String, _StationVisualState> stationStates,
    double nowSec,
  ) {
    if (reduceMotion) return;
    for (final s in campusBusTopologyStations) {
      final isDimmed =
          (filter == CampusBusLineFilter.peak && !s.isPeakStop) ||
          (filter == CampusBusLineFilter.regular && !s.isRegularStop);
      if (isDimmed) continue;
      final st = stationStates[s.id];
      if (st == null || st.dockP < 0.12) continue;

      final shape = _stationShape(s, st.dockP, st.dualDocked);
      final strength = math.pow(st.dockP.clamp(0.0, 1.0), 1.35).toDouble();
      final p1 = nowSec % 1.55;
      final p2 = (nowSec + 0.77) % 1.55;
      _drawMeniscusWave(canvas, shape, st.ringColor, p1, strength);
      _drawMeniscusWave(canvas, shape, st.ringColor, p2, strength * 0.58);
    }
  }

  void _drawMeniscusWave(
    Canvas canvas,
    _StationShape shape,
    Color color,
    double ageSec,
    double intensity,
  ) {
    final p = ageSec / 0.96;
    if (p <= 0 || p >= 1 || intensity <= 0.02) return;
    final travel = 1.0 - math.pow(1.0 - p, 2.3).toDouble();
    final expand = _kMaxMeniscusExpand * travel;
    final strength =
        intensity *
        _smoothstepUnit(p / 0.16) *
        math.pow(1.0 - p, 1.35).toDouble();
    if (strength <= 0.01) return;
    final bandW = 1.8 * (1.0 - 0.55 * travel) + 0.5;
    final rrect = shape.toRRect(expand);
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = color.withValues(alpha: (0.30 * strength).clamp(0.0, 1.0))
        ..strokeWidth = bandW * 1.4,
    );
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = Colors.white.withValues(
          alpha: (0.45 * strength).clamp(0.0, 1.0),
        )
        ..strokeWidth = math.max(0.6, bandW * 0.4),
    );
  }

  void _drawStations(
    Canvas canvas,
    Map<String, _StationVisualState> stationStates,
  ) {
    final isDark = appPalette.isDark;
    for (final s in campusBusTopologyStations) {
      final isDimmed =
          (filter == CampusBusLineFilter.peak && !s.isPeakStop) ||
          (filter == CampusBusLineFilter.regular && !s.isRegularStop);
      final alpha = isDimmed ? _kDimmedAlpha : 1.0;
      final isSel = s.id == selectedStationId;
      final st = stationStates[s.id]!;
      final dockP = isDimmed ? 0.0 : st.dockP;
      final clampedP = dockP.clamp(0.0, 1.0);
      final shape = _stationShape(s, dockP, st.dualDocked);

      final strokeColor = isSel
          ? mtrPalette.innerRingInk
          : Color.lerp(
              mtrPalette.stationStroke,
              st.inkColor,
              _smoothstepUnit(clampedP),
            )!;
      final strokeWidth = isSel ? 2.35 : (2.10 + 0.15 * clampedP);

      if (shape.isCapsule) {
        final rrect = shape.toRRect();
        canvas.drawRRect(
          rrect,
          Paint()..color = mtrPalette.stationFill.withValues(alpha: alpha),
        );

        if (st.dualDocked && clampedP > 0.3) {
          final halfLen = math.max(2.0, shape.radius - strokeWidth * 0.5 - 1.6);
          final p1 = shape.isVertical
              ? Offset(shape.cx - halfLen, shape.cy)
              : Offset(shape.cx, shape.cy - halfLen);
          final p2 = shape.isVertical
              ? Offset(shape.cx + halfLen, shape.cy)
              : Offset(shape.cx, shape.cy + halfLen);
          canvas.drawLine(
            p1,
            p2,
            Paint()
              ..color = (isDark ? Colors.white : const Color(0xFF171A1F))
                  .withValues(alpha: (isDark ? 0.18 : 0.14) * clampedP * alpha)
              ..strokeWidth = 1.0
              ..strokeCap = StrokeCap.round,
          );
        }

        canvas.drawRRect(
          rrect,
          Paint()
            ..style = PaintingStyle.stroke
            ..color = strokeColor.withValues(alpha: alpha)
            ..strokeWidth = strokeWidth,
        );
      } else {
        final center = Offset(shape.cx, shape.cy);
        canvas.drawCircle(
          center,
          shape.radius,
          Paint()..color = mtrPalette.stationFill.withValues(alpha: alpha),
        );
        canvas.drawCircle(
          center,
          shape.radius,
          Paint()
            ..style = PaintingStyle.stroke
            ..color = strokeColor.withValues(alpha: alpha)
            ..strokeWidth = strokeWidth,
        );
      }
    }
  }

  void _drawVehicles(Canvas canvas, List<_RenderedVehicle> vehicles) {
    for (final item in vehicles) {
      _drawTopDownBus(canvas, item);
    }
  }

  /// 俯视顺轨小巴车身主色（蓝 = 内环、黄 = 外环、灰 = 方向待判定）。
  Color _busBodyColor(CampusBusLoopDirection direction) {
    if (appPalette.isDark) {
      return switch (direction) {
        CampusBusLoopDirection.inner => const Color(0xFF0EA5E9),
        CampusBusLoopDirection.outer => const Color(0xFFEAB308),
        CampusBusLoopDirection.unknown => mtrPalette.unknownRing,
      };
    }
    return switch (direction) {
      CampusBusLoopDirection.inner => const Color(0xFF0284C7),
      CampusBusLoopDirection.outer => const Color(0xFFD97706),
      CampusBusLoopDirection.unknown => mtrPalette.unknownRing,
    };
  }

  /// 样式 B：俯视顺轨小巴图标（车宽 9.0dp 严控在 11dp 轨宽内，车头挡风玻璃指示行进方向）。
  void _drawTopDownBus(Canvas canvas, _RenderedVehicle item) {
    final isDark = appPalette.isDark;
    final p = item.inStationP.clamp(0.0, 1.0);
    final k = item.kineticP.clamp(0.0, 1.0) * (1.0 - p);
    final bodyColor = _busBodyColor(item.shuttle.direction);
    final roofColor = Color.lerp(bodyColor, Colors.white, 0.32)!;
    final glassColor = isDark
        ? const Color(0xFF0F172A)
        : const Color(0xFF172540);
    const len = _kBusLength;
    const wid = _kBusWidth;

    canvas.save();
    canvas.translate(item.drawPoint.dx, item.drawPoint.dy);
    canvas.rotate(item.headingAngle);

    if (item.isSelected) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTRB(
            -len / 2 - 2.6,
            -wid / 2 - 2.6,
            len / 2 + 2.6,
            wid / 2 + 2.6,
          ),
          const Radius.circular(5.5),
        ),
        Paint()
          ..style = PaintingStyle.stroke
          ..color = bodyColor.withValues(alpha: 0.92)
          ..strokeWidth = 1.4,
      );
    }

    // 1. 行驶态极轻前车灯光锥（柔和克制，辅助区分车头朝向与运动状态）
    if (k > 0.08) {
      final beamRect = const Rect.fromLTRB(
        len / 2 - 1.0,
        -wid * 0.52,
        len / 2 + 6.5,
        wid * 0.52,
      );
      final beamShader = LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: [
          Colors.white.withValues(alpha: (0.28 * k).clamp(0.0, 1.0)),
          Colors.white.withValues(alpha: 0.0),
        ],
      ).createShader(beamRect);
      final beamPath = Path()
        ..moveTo(len / 2 - 0.5, -wid * 0.34)
        ..lineTo(len / 2 + 6.5, -wid * 0.52)
        ..lineTo(len / 2 + 6.5, wid * 0.52)
        ..lineTo(len / 2 - 0.5, wid * 0.34)
        ..close();
      canvas.drawPath(beamPath, Paint()..shader = beamShader);
    }

    // 2. 轨道护边（在红/紫轨道上用净白/暗底护边清晰分离，进站后自动褪淡融入站框）
    final rimAlpha = 0.95 * (1.0 - p);
    if (rimAlpha > 0.02) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTRB(
            -len / 2 - 0.9,
            -wid / 2 - 0.9,
            len / 2 + 0.9,
            wid / 2 + 0.9,
          ),
          const Radius.circular(4.3),
        ),
        Paint()
          ..color = (isDark ? const Color(0xFF1C1D21) : Colors.white)
              .withValues(alpha: rimAlpha),
      );
    }

    // 3. 车身主体
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTRB(-len / 2, -wid / 2, len / 2, wid / 2),
        const Radius.circular(3.6),
      ),
      Paint()..color = bodyColor,
    );

    // 4. 前挡风玻璃（车头 +X 侧，深色弧形窗明确指示行驶方向）
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTRB(
          len / 2 - 4.0,
          -wid / 2 + 1.2,
          len / 2 - 1.3,
          wid / 2 - 1.2,
        ),
        const Radius.circular(1.1),
      ),
      Paint()..color = glassColor.withValues(alpha: 0.86),
    );

    // 5. 车顶浅色顶盖与双段天窗/空调包
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTRB(
          -len / 2 + 2.2,
          -wid / 2 + 1.7,
          len / 2 - 4.6,
          wid / 2 - 1.7,
        ),
        const Radius.circular(1.6),
      ),
      Paint()..color = roofColor.withValues(alpha: 0.85),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTRB(
          -len / 2 + 3.2,
          -wid / 2 + 2.5,
          -len / 2 + 5.6,
          wid / 2 - 2.5,
        ),
        const Radius.circular(0.7),
      ),
      Paint()..color = Colors.white.withValues(alpha: 0.65),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTRB(
          -len / 2 + 6.5,
          -wid / 2 + 2.5,
          -len / 2 + 8.6,
          wid / 2 - 2.5,
        ),
        const Radius.circular(0.7),
      ),
      Paint()..color = Colors.white.withValues(alpha: 0.65),
    );

    // 6. 后窗细线
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTRB(
          -len / 2 + 0.9,
          -wid / 2 + 1.8,
          -len / 2 + 1.8,
          wid / 2 - 1.8,
        ),
        const Radius.circular(0.4),
      ),
      Paint()..color = glassColor.withValues(alpha: 0.55),
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _CampusBusDynamicLayerPainter oldDelegate) =>
      oldDelegate.geometry.orientation != geometry.orientation ||
      oldDelegate.geometry.size != geometry.size ||
      oldDelegate.filter != filter ||
      oldDelegate.selectedStationId != selectedStationId ||
      oldDelegate.appPalette != appPalette ||
      oldDelegate.mtrPalette != mtrPalette ||
      oldDelegate.reduceMotion != reduceMotion;
}
