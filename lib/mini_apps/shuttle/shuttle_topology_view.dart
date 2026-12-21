import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../core/colors.dart';
import 'shuttle_fonts.dart';
import 'shuttle_route_data.dart';
import 'shuttle_tracker_models.dart';

/// 普通环线站序周期（14 座站点，连续位置范围为 `[0, 14)`）。
const double _kRegularLoopPeriod = 14.0;

/// 高峰线开放站序上限（11 座站点，连续位置范围为 `[0, 10]`）。
const double _kPeakMaxPosition = 10.0;

/// 双线统一轨道线宽（逻辑像素）；所有车辆圆环外径均严格不超过该轨宽。
const double _kTrackStrokeWidth = 11.0;

/// 高峰线与普通环线并行段的中心距（13dp - 11dp = 2dp 清晰留白缝隙）。
const double _kTrackGap = 13.0;

/// 车辆珐琅圆环外缘半径（5.0dp -> 外径 10.0dp < 11.0dp 轨道线宽）。
const double _kBusOuterRadius = 5.0;

/// 换乘胶囊静息半高/端圆半径。
const double _kCapsuleRestRadius = 5.2;

/// 侧轨单站静息半径。
const double _kSideCircleRestRadius = 5.3;

/// 中央风云剧场站静息半径。
const double _kMidCircleRestRadius = 5.6;

/// 进站紧扣外框半径（描边 2.20dp -> 内壁半径 5.60dp，与 5.00dp 车环仅留 0.60dp 均匀扣缝）。
const double _kStationDockedRadius = 6.70;

/// 同轨在轨行驶车辆之间的最小中心距（10.0dp 外径 + 1.5dp 清晰间隔），防止会车/排队重叠。
const double _kMinInTransitSeparation = 11.5;

/// 单轨站双车同时停靠时沿轨向的对称半偏移（11.0dp 中心距 -> 1.0dp 间隔）。
const double _kSingleTrackDualHalfOffset = 5.5;

/// 站圈外扩弯月波纹最大扩散半径（严格收在站名净空之内，不压文字）。
const double _kMaxMeniscusExpand = 5.8;

/// 非聚焦线路或非高峰站点的淡化透明度。
const double _kDimmedAlpha = 0.14;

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

/// 方案 B 竖向对称港铁（MTR）+ Stringers 光学珐琅紧扣动效拓扑图组件。
///
/// - 左侧北路 7 站与右侧南路 7 站严格水平对齐，形成建筑感「日」字对称网格；
/// - 普通环线（红轨）围合全部 14 站；
/// - 高峰线（紫轨）沿真实走向经由中央联络桥穿过「风云剧场」直通行政楼南与滨江食堂；
/// - 逻辑进站与图形落位严格统一：进入不对称站点捕获区时平滑吸附至站心整数锚点，
///   未进站车辆在采样间隙按实测车速做限幅航位推算并留足站端净空，消除僵直停顿；
/// - 行驶中叠加轨内弯曲微尾流与前缘航向迎光月牙弧（严控 11dp 轨宽内），停滞与进站自动收敛；
/// - 站框舒张仅由离散进站态驱动，副标题采用无重叠两段式淡切，同站多车自动分配对称双泊位。
class ShuttleTopologyView extends StatefulWidget {
  const ShuttleTopologyView({
    super.key,
    required this.vehicles,
    required this.filter,
    required this.onVehicleTap,
    required this.onStationTap,
    this.selectedVehicleId,
    this.selectedStationId,
  });

  /// 当前在线运行的小公交快照列表。
  final List<TrackedShuttle> vehicles;

  /// 顶部线路筛选模式（全部 / 普通环线 / 高峰线）。
  final ShuttleLineFilter filter;

  /// 点击运行车辆标记时的回调。
  final ValueChanged<TrackedShuttle> onVehicleTap;

  /// 点击站点标记或站名标签时的回调。
  final ValueChanged<ShuttleTopologyStation> onStationTap;

  /// 当前选中的车辆 ID（为空表示未选中车辆）。
  final String? selectedVehicleId;

  /// 当前选中的站点 ID（为空表示未选中站点）。
  final String? selectedStationId;

  @override
  State<ShuttleTopologyView> createState() => _ShuttleTopologyViewState();
}

class _ShuttleTopologyViewState extends State<ShuttleTopologyView>
    with TickerProviderStateMixin {
  late final AnimationController _ambientController;

  final Map<String, _VehicleMotionState> _vehicleMotions = {};
  final Map<String, _StationSpringState> _stationSprings = {
    for (final s in shuttleTopologyStations) s.id: _StationSpringState(),
  };
  final Map<String, _VehicleMorphState> _vehicleMorphs = {};
  double _lastSpringSec = 0.0;

  double get _nowSec =>
      SchedulerBinding.instance.currentFrameTimeStamp.inMicroseconds / 1e6;

  @override
  void initState() {
    super.initState();
    _ambientController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 6),
    );

    _lastSpringSec = _nowSec;
    _syncVehicles(widget.vehicles);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAmbientTicker();
  }

  @override
  void didUpdateWidget(covariant ShuttleTopologyView oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncVehicles(widget.vehicles);
    _syncAmbientTicker();
  }

  bool _hasActiveSpringTransition() {
    for (final s in _stationSprings.values) {
      if (s.p > 0.002 || s.vel.abs() > 0.005) return true;
    }
    for (final m in _vehicleMorphs.values) {
      if (m.morph > 0.002 || m.vel.abs() > 0.005) return true;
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
    _ambientController.dispose();
    super.dispose();
  }

  /// 提取车辆对应的原始连续轨位（未做站端压缩，供物理米数航位推算使用）。
  _TrackPos _rawTrackPosOf(TrackedShuttle v) {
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

  /// 计算车辆在无航位推算偏移时的目标显示轨位：
  /// - 若已判定进站（`dockedStationId != null`），直接吸附至该站精确整数锚点；
  /// - 若处于区间行驶态，将区间比例线性压缩至 `[pad, 1 - pad]`，与静息站框保持净空。
  _TrackPos _baseDisplayPosOf(TrackedShuttle v) {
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
      return _TrackPos(onPeak: true, pos: _padInTransitPeakPos(raw));
    }

    if (dockedId != null) {
      final station = findShuttleTopologyStation(dockedId);
      if (station != null && station.isRegularStop) {
        return _TrackPos(onPeak: false, pos: station.index.toDouble());
      }
    }
    final raw = _normalizeRegularPosition(v.topologyStationPosition);
    return _TrackPos(onPeak: false, pos: _padInTransitRegularPos(raw));
  }

  double _targetKineticOf(TrackedShuttle v) {
    if (v.dockedStationId != null ||
        !v.isMoving ||
        v.speedKmh < 2.0 ||
        v.direction == ShuttleLoopDirection.unknown) {
      return 0.0;
    }
    return ((v.speedKmh - 1.5) / 11.0).clamp(0.0, 1.0).toDouble();
  }

  /// 按当前 GPS 速度与方向在两次采样间隙执行保守限幅航位推算，避免轮询间隙僵直停顿。
  _TrackPos _deadReckonedTargetPos(
    TrackedShuttle v,
    _VehicleMotionState motion, {
    required double nowSec,
    required bool reduceMotion,
  }) {
    if (v.dockedStationId != null) {
      return _baseDisplayPosOf(v);
    }

    var estRawPos = motion.rawBasePos;
    if (!reduceMotion &&
        v.isMoving &&
        v.speedKmh >= 2.0 &&
        v.direction != ShuttleLoopDirection.unknown) {
      final ageSec = math.max(0.0, nowSec - motion.baseUpdatedSec);
      final leadSec = math.min(ageSec, _kMaxDeadReckoningSec);
      if (leadSec > 0.0) {
        final rawLeadMeters =
            (v.speedKmh / 3.6) * _kDeadReckoningDamping * leadSec;
        final nextDist = v.nextStation?.distanceMeters;
        const stopMargin = kShuttleStationCaptureMeters + 2.0;
        final safeLeadMeters = nextDist != null
            ? math.max(0.0, math.min(rawLeadMeters, nextDist - stopMargin))
            : rawLeadMeters;
        final segMeters = math.max(60.0, v.currentSegmentLengthMeters);
        final leadPos = (safeLeadMeters / segMeters).clamp(0.0, 0.45);
        final dirSign = v.direction == ShuttleLoopDirection.inner ? 1.0 : -1.0;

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
        ? _TrackPos(onPeak: true, pos: _padInTransitPeakPos(estRawPos))
        : _TrackPos(onPeak: false, pos: _padInTransitRegularPos(estRawPos));
  }

  void _syncVehicles(List<TrackedShuttle> nextVehicles) {
    final activeIds = <String>{};
    final nowSec = _nowSec;

    for (final v in nextVehicles) {
      final id = v.id;
      activeIds.add(id);
      _vehicleMorphs.putIfAbsent(id, _VehicleMorphState.new);

      final raw = _rawTrackPosOf(v);
      final baseDisplay = _baseDisplayPosOf(v);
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
    _vehicleMorphs.removeWhere((id, _) => !activeIds.contains(id));
  }

  /// 沿真实轨道反向采样 6 个微步点，用于绘制严控在 11dp 轨宽内的弯曲微尾流。
  List<Offset> _buildWakePoints({
    required TrackedShuttle vehicle,
    required _TrackPos currentPos,
    required _TopologyGeometry geometry,
  }) {
    final dirSign = vehicle.direction == ShuttleLoopDirection.outer
        ? -1.0
        : 1.0;
    final speedNorm = ((vehicle.speedKmh - 4.0) / 14.0)
        .clamp(0.0, 1.0)
        .toDouble();
    final tailPx = 6.5 + 6.5 * speedNorm;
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

  /// 步进各站离散进站弹簧与换乘胶囊舒展弹簧，执行防重叠分离，并产出只读视觉帧快照。
  _TopologyFrameSnapshot _computeFrame({
    required List<TrackedShuttle> visibleVehicles,
    required _TopologyGeometry geometry,
    required ShuttleMtrPalette mtrPalette,
    required double nowSec,
    required bool reduceMotion,
  }) {
    final elapsed = reduceMotion ? 0.0 : math.max(0.0, nowSec - _lastSpringSec);
    if (!reduceMotion && nowSec > _lastSpringSec) {
      _lastSpringSec = nowSec;
    }

    final sorted = List<TrackedShuttle>.from(visibleVehicles)
      ..sort((a, b) => a.id.compareTo(b.id));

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
          displayPos: _baseDisplayPosOf(v).pos,
          kineticP: _targetKineticOf(v),
        ),
      );
      final target = _deadReckonedTargetPos(
        v,
        motion,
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
      _vehicleMorphs.putIfAbsent(v.id, _VehicleMorphState.new);
    }
    _separateInTransitVehicles(
      vehicles: sorted,
      positions: resolvedPositions,
      geometry: geometry,
    );

    final vehicleSamples = <String, _TrackSample>{};
    final vehicleStationP = <String, double>{};
    final morphTargets = <String, double>{};
    final morphOtherXs = <String, double?>{};
    final vehicleCenterOverrides = <String, Offset>{};

    for (final v in sorted) {
      final pos = resolvedPositions[v.id]!;
      final sample = pos.onPeak
          ? geometry.samplePeakTrack(pos.pos)
          : geometry.sampleRegularLoop(pos.pos);
      vehicleSamples[v.id] = sample;
      vehicleStationP[v.id] = 0.0;
      morphTargets[v.id] = 0.0;
      morphOtherXs[v.id] = null;
    }

    // 2. 离散进站态驱动每座车站的弹簧展开与多车泊位分配（消除半开卡死与叠字）
    final stationStates = <String, _StationVisualState>{};
    for (final s in shuttleTopologyStations) {
      final isDimmed =
          (widget.filter == ShuttleLineFilter.peak && !s.isPeakStop) ||
          (widget.filter == ShuttleLineFilter.regular && !s.isRegularStop);

      final dockedVehicles = <TrackedShuttle>[];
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
        spring.activeRingColor = mtrPalette.ringColorFor(
          primaryVehicle.direction,
        );
        spring.activeInkColor = mtrPalette.ringInkFor(primaryVehicle.direction);
      }

      _stepSpring(
        spring,
        target: targetP,
        elapsedSec: elapsed,
        reduceMotion: reduceMotion,
        kOpen: 210.0,
        cOpen: 23.0,
        kClose: 150.0,
        cClose: 24.5,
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
          final leftBayX = math.min(regularAnchor.dx, peakAnchor.dx);
          final rightBayX = math.max(regularAnchor.dx, peakAnchor.dx);
          final cy = regularAnchor.dy;

          if (!multiDocked) {
            final v = dockedVehicles.first;
            final sample = vehicleSamples[v.id]!;
            final anchor = v.isOnPeakTrack ? peakAnchor : regularAnchor;
            final dist = (sample.point - anchor).distance;
            final cavityP = _ramp(1.0 - (dist - 2.0) / 10.5) * clampedP;
            vehicleStationP[v.id] = math.max(
              vehicleStationP[v.id] ?? 0.0,
              cavityP,
            );
            final otherX = v.isOnPeakTrack ? regularAnchor.dx : peakAnchor.dx;
            final settledInBay =
                dist < 3.0 && (reduceMotion || spring.p > 0.72);
            if (settledInBay) {
              morphTargets[v.id] = 1.0;
              morphOtherXs[v.id] = otherX;
            } else if (dist < 14.0 && morphOtherXs[v.id] == null) {
              morphOtherXs[v.id] = otherX;
            }
          } else {
            // 同站多车停靠换乘胶囊：不论是否同轨，均分配到左右对称双泊位，绝不堆叠
            final hasPeak = dockedVehicles.any((v) => v.isOnPeakTrack);
            final hasReg = dockedVehicles.any((v) => !v.isOnPeakTrack);
            for (var i = 0; i < dockedVehicles.length; i++) {
              final v = dockedVehicles[i];
              final double targetX;
              if (hasPeak && hasReg) {
                targetX = v.isOnPeakTrack ? peakAnchor.dx : regularAnchor.dx;
              } else {
                targetX = i.isEven ? leftBayX : rightBayX;
              }
              final bayPt = Offset(targetX, cy);
              final sample = vehicleSamples[v.id]!;
              final dist = (sample.point - bayPt).distance;
              // 当车已接近站点时平滑落入分配泊位，彻底避免两车叠在一处
              final slotBlend = _ramp(1.0 - (dist - 1.5) / 14.0) * clampedP;
              vehicleCenterOverrides[v.id] = Offset.lerp(
                sample.point,
                bayPt,
                slotBlend,
              )!;
              vehicleStationP[v.id] = math.max(
                vehicleStationP[v.id] ?? 0.0,
                slotBlend,
              );
              morphTargets[v.id] = 0.0;
            }
          }
        } else {
          // 单轨站（侧轨圆站 / 中央风云剧场）
          final center = geometry.stationCenter(s);
          final isHorizontal = s.side == ShuttleTopologySide.centerPeakBridge;
          for (var i = 0; i < dockedVehicles.length; i++) {
            final v = dockedVehicles[i];
            final sample = vehicleSamples[v.id]!;
            Offset targetPt = center;
            if (multiDocked) {
              final sign = i.isEven ? -1.0 : 1.0;
              targetPt = isHorizontal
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
            final slotBlend = _ramp(1.0 - (dist - 1.5) / 14.0) * clampedP;
            if (multiDocked) {
              vehicleCenterOverrides[v.id] = Offset.lerp(
                sample.point,
                targetPt,
                slotBlend,
              )!;
            }
            final cavityP = _ramp(1.0 - (dist - 2.0) / 10.5) * clampedP;
            vehicleStationP[v.id] = math.max(
              vehicleStationP[v.id] ?? 0.0,
              cavityP,
            );
          }
        }
      } else if (clampedP > 0.02) {
        // 刚离站尚在收拢站框时，同步平滑过渡出站车辆的釉面材质（避免首帧闪烁）
        for (final v in sorted) {
          if (v.isOnPeakTrack && !s.isPeakStop) continue;
          if (!v.isOnPeakTrack && !s.isRegularStop) continue;
          final anchor = v.isOnPeakTrack
              ? geometry.peakAnchor(s)
              : geometry.stationCenter(s);
          final dist = (vehicleSamples[v.id]!.point - anchor).distance;
          if (dist < 12.5) {
            final cavityP = _ramp(1.0 - (dist - 2.0) / 10.5) * clampedP;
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

    // 3. 更新每辆车胶囊舒展弹簧并构造最终渲染车辆列表
    final rendered = <_RenderedVehicle>[];
    for (final v in sorted) {
      final sample = vehicleSamples[v.id]!;
      final basePoint = vehicleCenterOverrides[v.id] ?? sample.point;
      final morphState = _vehicleMorphs[v.id]!;
      final targetMorph = morphTargets[v.id] ?? 0.0;
      final nextOtherX = morphOtherXs[v.id];
      if (nextOtherX != null) {
        morphState.otherTrackX = nextOtherX;
      }

      _stepMorphSpring(
        morphState,
        target: targetMorph,
        elapsedSec: elapsed,
        reduceMotion: reduceMotion,
      );
      if (morphState.morph <= 0.002 && targetMorph == 0.0) {
        morphState.otherTrackX = null;
      }

      final anchorX = basePoint.dx;
      final stretchX = morphState.otherTrackX != null
          ? anchorX + (morphState.otherTrackX! - anchorX) * morphState.morph
          : anchorX;
      final leftCx = math.min(anchorX, stretchX);
      final rightCx = math.max(anchorX, stretchX);
      final headingAngle = switch (v.direction) {
        ShuttleLoopDirection.inner => sample.angleRad,
        ShuttleLoopDirection.outer => sample.angleRad + math.pi,
        ShuttleLoopDirection.unknown => sample.angleRad,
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
          drawPoint: Offset((leftCx + rightCx) / 2, basePoint.dy),
          leftCx: leftCx,
          rightCx: rightCx,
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
    final mtrPalette = ShuttleMtrPalette.of(context);
    final visible = _visibleVehicles(widget.vehicles, widget.filter);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 358.0;
        final height = (width * 1.46).clamp(508.0, 568.0);
        final geometry = _TopologyGeometry.compute(size: Size(width, height));

        return SizedBox(
          width: width,
          height: height,
          child: AnimatedBuilder(
            animation: _ambientController,
            builder: (context, _) {
              final nowSec = reduceMotion ? 0.0 : _nowSec;
              final frame = _computeFrame(
                visibleVehicles: visible,
                geometry: geometry,
                mtrPalette: mtrPalette,
                nowSec: nowSec,
                reduceMotion: reduceMotion,
              );

              return Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: IgnorePointer(
                      child: CustomPaint(
                        painter: _ShuttleTopologyPainter(
                          geometry: geometry,
                          filter: widget.filter,
                          appPalette: appPalette,
                          mtrPalette: mtrPalette,
                          selectedStationId: widget.selectedStationId,
                          vehicles: frame.vehicles,
                          stationStates: frame.stationStates,
                          nowSec: nowSec,
                          reduceMotion: reduceMotion,
                        ),
                      ),
                    ),
                  ),
                  for (final station in shuttleTopologyStations)
                    _buildStationInteractive(
                      station: station,
                      geometry: geometry,
                      mtrPalette: mtrPalette,
                      state: frame.stationStates[station.id]!,
                    ),
                  for (final item in frame.vehicles)
                    _buildVehicleHitTarget(item),
                ],
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildStationInteractive({
    required ShuttleTopologyStation station,
    required _TopologyGeometry geometry,
    required ShuttleMtrPalette mtrPalette,
    required _StationVisualState state,
  }) {
    final isSelected = station.id == widget.selectedStationId;
    final isDimmed =
        (widget.filter == ShuttleLineFilter.peak && !station.isPeakStop) ||
        (widget.filter == ShuttleLineFilter.regular && !station.isRegularStop);
    final opacity = isDimmed ? _kDimmedAlpha : 1.0;

    final zhFontSize = geometry.isCompact ? 11.4 : 12.6;
    final enFontSize = geometry.isCompact ? 8.0 : 8.6;
    final p = isDimmed ? 0.0 : state.dockP.clamp(0.0, 1.0).toDouble();
    final zhColor = Color.lerp(
      mtrPalette.mtrPrimaryText,
      state.inkColor,
      _ramp(p),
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
              style: ShuttleFonts.enStation(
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
                                : ShuttleFonts.badge(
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

    if (station.side == ShuttleTopologySide.centerPeakBridge) {
      final center = geometry.stationCenter(station);
      final hitW = math.max(82.0, geometry.innerCorridorWidth - 2.0);
      const bridgeLocalY = 54.0;
      const hitH = 92.0;
      // 紧扣站圈放大后外缘为 6.70 + 1.10 = 7.80dp；上下独立锚定在桥心 ±11.5dp，永不压线
      const verticalClearance = 11.5;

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
            key: ValueKey('shuttle-station-${station.id}'),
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
                            style: ShuttleFonts.zhStation(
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
    final isLeft = station.side == ShuttleTopologySide.leftNorthRoad;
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
          key: ValueKey('shuttle-station-${station.id}'),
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
                      style: ShuttleFonts.zhStation(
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
          key: ValueKey('shuttle-vehicle-${v.id}'),
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.onVehicleTap(v),
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}

List<TrackedShuttle> _visibleVehicles(
  List<TrackedShuttle> vehicles,
  ShuttleLineFilter filter,
) {
  if (filter == ShuttleLineFilter.regular) {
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

/// 普通环线各区间的站端安全净空比例（使未进站车环距两端站心均 >= ~13dp，不擦碰静息站框）。
double _regularSegmentPad(int seg) => (seg == 6 || seg == 13) ? 0.10 : 0.21;

/// 高峰线各区间的站端安全净空比例（中央半桥较短，需 0.30；U 弯较长，需 0.12）。
double _peakSegmentPad(int seg) {
  if (seg == 0 || seg == 9) return 0.12;
  if (seg == 4 || seg == 5) return 0.30;
  return 0.21;
}

double _padInTransitRegularPos(double rawPos) {
  final norm = _normalizeRegularPosition(rawPos);
  final seg = norm.floor().clamp(0, 13);
  final frac = (norm - seg).clamp(0.0, 1.0);
  final pad = _regularSegmentPad(seg);
  return _normalizeRegularPosition(seg + pad + (1.0 - 2.0 * pad) * frac);
}

double _padInTransitPeakPos(double rawPos) {
  final clamped = rawPos.clamp(0.0, _kPeakMaxPosition).toDouble();
  final seg = clamped >= _kPeakMaxPosition ? 9 : clamped.floor().clamp(0, 9);
  final frac = (clamped - seg).clamp(0.0, 1.0);
  final pad = _peakSegmentPad(seg);
  return (seg + pad + (1.0 - 2.0 * pad) * frac)
      .clamp(0.0, _kPeakMaxPosition)
      .toDouble();
}

/// 对同一轨道上未停靠的近邻行驶车辆做轻柔沿轨排斥，确保会车或弯道排队时两环永不重叠。
void _separateInTransitVehicles({
  required List<TrackedShuttle> vehicles,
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

  Offset samplePoint(double pos) => onPeak
      ? geometry.samplePeakTrack(pos).point
      : geometry.sampleRegularLoop(pos).point;

  double clampToSegment(double originalPos, double nextPos) {
    if (onPeak) {
      final seg = originalPos >= _kPeakMaxPosition
          ? 9
          : originalPos.floor().clamp(0, 9);
      final pad = _peakSegmentPad(seg);
      return nextPos.clamp(seg + pad, seg + 1.0 - pad).toDouble();
    }
    final norm = _normalizeRegularPosition(originalPos);
    final seg = norm.floor().clamp(0, 13);
    final pad = _regularSegmentPad(seg);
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
      final shiftPos = (needDp / segLen).clamp(0.01, 0.25);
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

double _ramp(double x) {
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

void _stepMorphSpring(
  _VehicleMorphState state, {
  required double target,
  required double elapsedSec,
  required bool reduceMotion,
}) {
  if (reduceMotion) {
    state.morph = target;
    state.vel = 0.0;
    return;
  }
  if (elapsedSec <= 0.0) return;

  const fixedStep = 1.0 / 60.0;
  var remaining = math.min(elapsedSec, 0.75);
  while (remaining > 1e-5) {
    final dt = math.min(remaining, fixedStep);
    remaining -= dt;
    final opening = target >= state.morph;
    final k = opening ? 240.0 : 320.0;
    final c = opening ? 26.0 : 32.0;
    final acc = (target - state.morph) * k - state.vel * c;
    state.vel += acc * dt;
    state.morph = (state.morph + state.vel * dt).clamp(0.0, 1.0).toDouble();
    if ((target - state.morph).abs() < 0.001 && state.vel.abs() < 0.005) {
      state.morph = target;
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
  ShuttleLoopDirection activeDirection = ShuttleLoopDirection.inner;
  Color? activeRingColor;
  Color? activeInkColor;
  bool dualDocked = false;
}

class _VehicleMorphState {
  double morph = 0.0;
  double vel = 0.0;
  double? otherTrackX;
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

  final double dockP;
  final String? activeVehicleId;
  final int activeVehicleCount;
  final Color ringColor;
  final Color inkColor;
  final bool dualDocked;
}

class _RenderedVehicle {
  const _RenderedVehicle({
    required this.shuttle,
    required this.drawPoint,
    required this.leftCx,
    required this.rightCx,
    required this.headingAngle,
    required this.inStationP,
    required this.kineticP,
    required this.wakePoints,
    required this.isSelected,
  });

  final TrackedShuttle shuttle;
  final Offset drawPoint;
  final double leftCx;
  final double rightCx;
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

/// 方案 B 竖向对称双轨（「日」字结构：7×7 普通环线 + 经风云剧场 S 形高峰线）几何模型。
class _TopologyGeometry {
  _TopologyGeometry({
    required this.size,
    required this.outerRect,
    required this.innerRect,
    required this.outerRadius,
    required this.innerRadius,
    required this.rowYs,
    required this.labelWidth,
    required this.labelGap,
    required this.isCompact,
  }) {
    _peakPath = _buildPeakPath();
  }

  final Size size;
  final Rect outerRect;
  final Rect innerRect;
  final double outerRadius;
  final double innerRadius;
  final List<double> rowYs;
  final double labelWidth;
  final double labelGap;
  final bool isCompact;

  late final Path _peakPath;

  double get outerLeft => outerRect.left;
  double get outerRight => outerRect.right;
  double get outerTop => outerRect.top;
  double get outerBottom => outerRect.bottom;
  double get innerLeft => innerRect.left;
  double get innerRight => innerRect.right;
  double get innerTop => innerRect.top;
  double get innerBottom => innerRect.bottom;
  double get centerX => outerRect.center.dx;
  double get bridgeY => rowYs[3];
  double get innerCorridorWidth => math.max(0.0, innerRight - innerLeft);
  Path get peakPath => _peakPath;

  /// 普通环线第 [seg] 段（0..13）在画布上的近似弧长（逻辑像素）。
  double regularSegmentLength(int seg) {
    if (seg == 6 || seg == 13) {
      final horiz = math.max(0.0, outerRect.width - 2 * outerRadius);
      final stub = math.max(0.0, rowYs[0] - (outerTop + outerRadius));
      return 2 * stub + math.pi * outerRadius + horiz;
    }
    return (rowYs[1] - rowYs[0]).abs();
  }

  /// 高峰线第 [seg] 段（0..9）在画布上的近似弧长（逻辑像素）。
  double peakSegmentLength(int seg) {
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

  static _TopologyGeometry compute({required Size size}) {
    final width = size.width;
    final height = size.height;
    final isCompact = width < 330.0;
    final maxContentWidth = width >= 520.0 ? 480.0 : width;
    final outerPad = isCompact ? 4.0 : 6.0;
    // 紧扣外框最大外缘 6.70 + 1.10 = 7.80dp，15.5dp 轨心净距可保证放大后仍留 7.7dp 纯白留白
    final labelGap = isCompact ? 13.0 : 15.5;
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
    const innerRadius = outerRadius - _kTrackGap; // 13.0，四角严格同心

    final firstRowY = outerTop + outerRadius + 16.0;
    final lastRowY = outerBottom - outerRadius - 16.0;
    final rowYs = List<double>.generate(
      7,
      (i) => firstRowY + (lastRowY - firstRowY) * (i / 6.0),
    );

    return _TopologyGeometry(
      size: size,
      outerRect: outerRect,
      innerRect: innerRect,
      outerRadius: outerRadius,
      innerRadius: innerRadius,
      rowYs: rowYs,
      labelWidth: labelWidth,
      labelGap: labelGap,
      isCompact: isCompact,
    );
  }

  /// 构建高峰线 S 形路径：行政楼南 → 东 U 弯 → 行政楼北..明德楼 → 中央风云剧场桥 → 中苑老食堂..滨江楼 → 西 U 弯 → 滨江食堂。
  Path _buildPeakPath() {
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
  Offset stationCenter(ShuttleTopologyStation station) {
    final y = rowYs[station.sideOrder.clamp(0, 6)];
    return switch (station.side) {
      ShuttleTopologySide.leftNorthRoad => Offset(outerLeft, y),
      ShuttleTopologySide.rightSouthRoad => Offset(outerRight, y),
      ShuttleTopologySide.centerPeakBridge => Offset(centerX, bridgeY),
    };
  }

  /// 站点在高峰线内轨（或中央桥）上的锚点。
  Offset peakAnchor(ShuttleTopologyStation station) {
    final y = rowYs[station.sideOrder.clamp(0, 6)];
    return switch (station.side) {
      ShuttleTopologySide.leftNorthRoad => Offset(innerLeft, y),
      ShuttleTopologySide.rightSouthRoad => Offset(innerRight, y),
      ShuttleTopologySide.centerPeakBridge => Offset(centerX, bridgeY),
    };
  }

  /// 将普通环线连续站序 `pos ∈ [0, 14)` 映射到外轨点与顺时针切线角。
  _TrackSample sampleRegularLoop(double rawPos) {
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

  /// 将高峰线连续站序 `pos ∈ [0, 10]` 映射到紫轨 S 形路径点与正向切线角。
  _TrackSample samplePeakTrack(double rawPos) {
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

class _ShuttleTopologyPainter extends CustomPainter {
  const _ShuttleTopologyPainter({
    required this.geometry,
    required this.filter,
    required this.appPalette,
    required this.mtrPalette,
    required this.selectedStationId,
    required this.vehicles,
    required this.stationStates,
    required this.nowSec,
    required this.reduceMotion,
  });

  final _TopologyGeometry geometry;
  final ShuttleLineFilter filter;
  final AppPalette appPalette;
  final ShuttleMtrPalette mtrPalette;
  final String? selectedStationId;
  final List<_RenderedVehicle> vehicles;
  final Map<String, _StationVisualState> stationStates;
  final double nowSec;
  final bool reduceMotion;

  @override
  void paint(Canvas canvas, Size size) {
    _drawOrientationCaptions(canvas);
    _drawTracks(canvas);
    _drawTrackWakes(canvas);
    _drawDockRipples(canvas);
    _drawStations(canvas);
    _drawVehicles(canvas);
  }

  _StationShape _stationShape(
    ShuttleTopologyStation station,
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
        y1: outer.dy,
        x2: math.max(outer.dx, inner.dx),
        y2: outer.dy,
        radius: rad,
      );
    }

    final center = geometry.stationCenter(station);
    final rest = station.side == ShuttleTopologySide.centerPeakBridge
        ? _kMidCircleRestRadius
        : _kSideCircleRestRadius;
    final rad = rest + (_kStationDockedRadius - rest) * p;
    final dualSpan = dualDocked
        ? _kSingleTrackDualHalfOffset * p.clamp(0.0, 1.0)
        : 0.0;
    if (dualSpan > 0.2) {
      final isHoriz = station.side == ShuttleTopologySide.centerPeakBridge;
      return _StationShape(
        isCapsule: true,
        x1: isHoriz ? center.dx - dualSpan : center.dx,
        y1: isHoriz ? center.dy : center.dy - dualSpan,
        x2: isHoriz ? center.dx + dualSpan : center.dx,
        y2: isHoriz ? center.dy : center.dy + dualSpan,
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

  void _drawOrientationCaptions(Canvas canvas) {
    final style = ShuttleFonts.zhStation(
      color: appPalette.hint,
      fontSize: 10.0,
      fontWeight: FontWeight.w800,
      height: 1.0,
    );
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
    final regularAlpha = filter == ShuttleLineFilter.peak ? _kDimmedAlpha : 1.0;
    final peakAlpha = filter == ShuttleLineFilter.regular ? _kDimmedAlpha : 1.0;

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

  void _drawDockRipples(Canvas canvas) {
    if (reduceMotion) return;
    for (final s in shuttleTopologyStations) {
      final isDimmed =
          (filter == ShuttleLineFilter.peak && !s.isPeakStop) ||
          (filter == ShuttleLineFilter.regular && !s.isRegularStop);
      if (isDimmed) continue;
      final st = stationStates[s.id];
      if (st == null || st.dockP < 0.12) continue;

      final shape = _stationShape(s, st.dockP, st.dualDocked);
      final strength = math.pow(st.dockP.clamp(0.0, 1.0), 1.35).toDouble();
      final p1 = nowSec % 1.55;
      final p2 = (nowSec + 0.77) % 1.55;
      _drawMeniscusWave(canvas, shape, st.ringColor, p1, strength);
      _drawMeniscusWave(canvas, shape, st.ringColor, p2, strength * 0.62);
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
        intensity * _ramp(p / 0.16) * math.pow(1.0 - p, 1.35).toDouble();
    if (strength <= 0.01) return;
    final bandW = 1.9 * (1.0 - 0.55 * travel) + 0.55;

    if (shape.isCapsule) {
      final rrect = shape.toRRect(expand);
      canvas.drawRRect(
        rrect,
        Paint()
          ..style = PaintingStyle.stroke
          ..color = color.withValues(alpha: (0.34 * strength).clamp(0.0, 1.0))
          ..strokeWidth = bandW * 1.45,
      );
      canvas.drawRRect(
        rrect,
        Paint()
          ..style = PaintingStyle.stroke
          ..color = Colors.white.withValues(
            alpha: (0.68 * strength).clamp(0.0, 1.0),
          )
          ..strokeWidth = math.max(0.65, bandW * 0.45),
      );
    } else {
      final center = Offset(shape.cx, shape.cy);
      final rad = shape.radius + expand;
      final outerR = rad + bandW;
      final innerRatio = math.max(0.0, (rad - bandW) / outerR);
      double stop(double f) => innerRatio + (1.0 - innerRatio) * f;
      final gradient = RadialGradient(
        colors: [
          color.withValues(alpha: 0.0),
          color.withValues(alpha: (0.24 * strength).clamp(0.0, 1.0)),
          Colors.white.withValues(alpha: (0.74 * strength).clamp(0.0, 1.0)),
          color.withValues(alpha: (0.58 * strength).clamp(0.0, 1.0)),
          color.withValues(alpha: 0.0),
        ],
        stops: [stop(0.0), stop(0.35), stop(0.60), stop(0.82), 1.0],
      );
      final bounds = Rect.fromCircle(center: center, radius: outerR);
      canvas.drawCircle(
        center,
        outerR,
        Paint()..shader = gradient.createShader(bounds),
      );
    }
  }

  void _drawStations(Canvas canvas) {
    final isDark = appPalette.isDark;
    for (final s in shuttleTopologyStations) {
      final isDimmed =
          (filter == ShuttleLineFilter.peak && !s.isPeakStop) ||
          (filter == ShuttleLineFilter.regular && !s.isRegularStop);
      final alpha = isDimmed ? _kDimmedAlpha : 1.0;
      final isSel = s.id == selectedStationId;
      final st = stationStates[s.id]!;
      final dockP = isDimmed ? 0.0 : st.dockP;
      final clampedP = dockP.clamp(0.0, 1.0);
      final shape = _stationShape(s, dockP, st.dualDocked);

      final strokeColor = isSel
          ? mtrPalette.innerRingInk
          : Color.lerp(mtrPalette.stationStroke, st.inkColor, _ramp(clampedP))!;
      final strokeWidth = isSel ? 2.35 : (2.10 + 0.10 * clampedP);

      if (shape.isCapsule) {
        final rrect = shape.toRRect();
        canvas.drawRRect(
          rrect,
          Paint()..color = mtrPalette.stationFill.withValues(alpha: alpha),
        );

        // 双车同时停靠时在胶囊正中绘制 1dp 极轻分隔微线，视觉均衡对称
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

  /// 绘制行驶态车辆的轨内弯曲微尾流（位于轨道表面、车站标记下方，严控在 11dp 轨宽内）。
  void _drawTrackWakes(Canvas canvas) {
    final pulse = reduceMotion ? 0.85 : (0.76 + 0.24 * math.sin(nowSec * 4.4));
    for (final item in vehicles) {
      final pts = item.wakePoints;
      if (pts.length < 2) continue;
      final effectiveK =
          item.kineticP * (1.0 - item.inStationP.clamp(0.0, 1.0));
      if (effectiveK <= 0.04) continue;
      final ringColor = mtrPalette.ringColorFor(item.shuttle.direction);
      final segCount = pts.length - 1;
      for (var i = 0; i < segCount; i++) {
        final frac = i / segCount;
        final fade = math.pow(1.0 - frac, 1.75).toDouble() * effectiveK * pulse;
        if (fade <= 0.01) continue;
        final width = 4.8 + (1.1 - 4.8) * frac;
        canvas.drawLine(
          pts[i],
          pts[i + 1],
          Paint()
            ..color = ringColor.withValues(alpha: (0.34 * fade).clamp(0.0, 1.0))
            ..strokeWidth = width
            ..strokeCap = StrokeCap.round,
        );
        canvas.drawLine(
          pts[i],
          pts[i + 1],
          Paint()
            ..color = Colors.white.withValues(
              alpha: (0.50 * fade).clamp(0.0, 1.0),
            )
            ..strokeWidth = math.max(0.6, width * 0.34)
            ..strokeCap = StrokeCap.round,
        );
      }
    }
  }

  void _drawVehicles(Canvas canvas) {
    for (final item in vehicles) {
      _drawEnamelVehicleRing(canvas, item);
    }
  }

  /// 紧扣态在白/暗底上的高对比珐琅色（浅色外环黄提纯为琥珀金，避免白底泛淡）。
  Color _cradleRingColor(ShuttleLoopDirection direction) {
    if (appPalette.isDark) {
      return switch (direction) {
        ShuttleLoopDirection.inner => const Color(0xFF38BDF8),
        ShuttleLoopDirection.outer => const Color(0xFFFACC15),
        ShuttleLoopDirection.unknown => mtrPalette.unknownRing,
      };
    }
    return switch (direction) {
      ShuttleLoopDirection.inner => const Color(0xFF0284C7),
      ShuttleLoopDirection.outer => const Color(0xFFD97706),
      ShuttleLoopDirection.unknown => mtrPalette.unknownRing,
    };
  }

  /// ② 珐琅光学透镜环（支持正圆 ↔ 同心椭圆胶囊环平滑形变，行驶态叠加前缘航向迎光月牙弧）。
  void _drawEnamelVehicleRing(Canvas canvas, _RenderedVehicle item) {
    final isDark = appPalette.isDark;
    final p = item.inStationP.clamp(0.0, 1.0);
    final k = item.kineticP.clamp(0.0, 1.0) * (1.0 - p);
    final speedNorm = (item.shuttle.speedKmh / 18.0).clamp(0.0, 1.0).toDouble();
    final breathFreq = 1.15 + (2.05 - 1.15) * k * speedNorm;
    final breathe = reduceMotion
        ? 0.5
        : 0.5 + 0.5 * math.sin(nowSec * math.pi * breathFreq);

    final trackColor = mtrPalette.ringColorFor(item.shuttle.direction);
    final cradleColor = _cradleRingColor(item.shuttle.direction);
    final ringColor = Color.lerp(trackColor, cradleColor, p)!;

    final halfSpan = (item.rightCx - item.leftCx).abs() / 2.0;
    const outerR = _kBusOuterRadius;
    final strokeW = 2.05 + 0.15 * p;
    final strokeR = outerR - strokeW * 0.5;

    RRect stadium(double rad) => RRect.fromRectAndRadius(
      Rect.fromLTRB(-halfSpan - rad, -rad, halfSpan + rad, rad),
      Radius.circular(rad),
    );

    canvas.save();
    canvas.translate(item.drawPoint.dx, item.drawPoint.dy);

    if (item.isSelected) {
      canvas.drawRRect(
        stadium(outerR + 3.0),
        Paint()
          ..style = PaintingStyle.stroke
          ..color = ringColor.withValues(alpha: 0.92)
          ..strokeWidth = 1.4,
      );
    }

    // 1. 轨面暗底护垫：进站进入纯白/纯暗套环后完全褪去，消除灰边
    final backingAlpha = (isDark ? 0.28 : 0.25) * (1.0 - p);
    if (backingAlpha > 0.008) {
      canvas.drawRRect(
        stadium(outerR),
        Paint()
          ..color = const Color(0xFF0C101C).withValues(alpha: backingAlpha),
      );
    }

    // 2. 清透玻璃内芯
    final coreTrackAlpha = 0.15 + 0.10 * breathe;
    final coreCradleAlpha = isDark
        ? (0.18 + 0.08 * breathe)
        : (0.12 + 0.07 * breathe);
    final coreAlpha = coreTrackAlpha + (coreCradleAlpha - coreTrackAlpha) * p;
    canvas.drawRRect(
      stadium(strokeR),
      Paint()..color = ringColor.withValues(alpha: coreAlpha),
    );

    // 3. 主体清透釉环（外缘 = 5.00dp，与 5.60dp 站框内壁精准留白 0.60dp）
    final strokeAlpha =
        (0.84 + 0.14 * breathe) +
        ((0.96 + 0.04 * breathe) - (0.84 + 0.14 * breathe)) * p;
    canvas.drawRRect(
      stadium(strokeR),
      Paint()
        ..style = PaintingStyle.stroke
        ..color = ringColor.withValues(alpha: strokeAlpha.clamp(0.0, 1.0))
        ..strokeWidth = strokeW,
    );

    // 4. 4 段对角高光釉边（顺行驶方向轻柔扫光，内收于 outerR 内不侵占扣缝）
    final sweepFreq = 2.0 + (3.6 - 2.0) * k;
    final sweepA =
        item.headingAngle -
        0.8 +
        (reduceMotion ? 0.0 : math.sin(nowSec * sweepFreq) * 0.45);
    final gradR = outerR + halfSpan;
    final lx = math.cos(sweepA) * gradR;
    final ly = math.sin(sweepA) * outerR;
    final hiAlpha = 0.76 + ((isDark ? 0.80 : 0.60) - 0.76) * p;
    final lipShader = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        Colors.white.withValues(alpha: 0.14 * hiAlpha),
        Colors.white.withValues(alpha: hiAlpha),
        Colors.white.withValues(alpha: 0.04),
        const Color(0xFF0F172A).withValues(alpha: 0.16),
        Colors.white.withValues(alpha: 0.32 * hiAlpha),
      ],
      stops: const [0.0, 0.28, 0.55, 0.84, 1.0],
    ).createShader(Rect.fromPoints(Offset(-lx, -ly), Offset(lx, ly)));
    canvas.drawRRect(
      stadium(outerR - 0.42),
      Paint()
        ..style = PaintingStyle.stroke
        ..shader = lipShader
        ..strokeWidth = 0.78,
    );

    // 5. 行驶态前缘航向迎光月牙弧与车头微流光点（严控 outerR 内，明确指示行进方向与活力）
    if (k > 0.04 && halfSpan < 0.5) {
      final arcSpan = 0.55 + (0.92 - 0.55) * speedNorm;
      final shimmer = reduceMotion
          ? 0.85
          : (0.68 + 0.32 * math.sin(nowSec * 4.4));
      final leadR = outerR - 0.58;
      canvas.drawArc(
        Rect.fromCircle(center: Offset.zero, radius: leadR),
        item.headingAngle - arcSpan,
        arcSpan * 2.0,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..color = Colors.white.withValues(
            alpha: (0.92 * k * shimmer).clamp(0.0, 1.0),
          )
          ..strokeWidth = 1.25
          ..strokeCap = StrokeCap.round,
      );
      final noseR = outerR - 1.0;
      canvas.drawCircle(
        Offset(
          math.cos(item.headingAngle) * noseR,
          math.sin(item.headingAngle) * noseR,
        ),
        0.95,
        Paint()
          ..color = Colors.white.withValues(alpha: (0.96 * k).clamp(0.0, 1.0)),
      );
    }

    // 6. 进站中央光学芯标（单站为圆点，胶囊舒展时同步拉伸为对称短光条）
    if (p > 0.04) {
      final coreHalfSpan = halfSpan * 0.38;
      final dotR = (1.35 + 0.18 * breathe) * _ramp(p);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(-coreHalfSpan - dotR, -dotR, coreHalfSpan + dotR, dotR),
          Radius.circular(dotR),
        ),
        Paint()
          ..color = (isDark ? Colors.white : cradleColor).withValues(
            alpha: 0.92 * p,
          ),
      );
    }

    canvas.restore();
  }

  void _paintCenteredText(
    Canvas canvas, {
    required String text,
    required TextStyle style,
    required Offset center,
  }) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    painter.paint(
      canvas,
      Offset(center.dx - painter.width / 2, center.dy - painter.height / 2),
    );
  }

  @override
  bool shouldRepaint(covariant _ShuttleTopologyPainter oldDelegate) =>
      oldDelegate.nowSec != nowSec ||
      oldDelegate.filter != filter ||
      oldDelegate.selectedStationId != selectedStationId ||
      oldDelegate.vehicles != vehicles ||
      oldDelegate.stationStates != stationStates ||
      oldDelegate.appPalette != appPalette ||
      oldDelegate.mtrPalette != mtrPalette ||
      oldDelegate.reduceMotion != reduceMotion;
}
