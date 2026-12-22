import '../../core/shuttle/shuttle_models.dart';
import 'campus_bus_route_data.dart';

/// 车辆坐标投影到普通环线 14 站校园闭环折线后的几何结果。
class CampusBusLoopProjection {
  const CampusBusLoopProjection({
    required this.loopMeters,
    required this.loopTotalMeters,
    required this.segmentIndex,
    required this.segmentFraction,
    required this.crossTrackMeters,
    required this.clockwiseTangentDeg,
  });

  /// 从 0 号站（行政楼南）沿顺时针环路计起的累计弧长（米），范围 `[0, loopTotalMeters)`。
  final double loopMeters;

  /// 普通环线闭环折线总周长（米）。
  final double loopTotalMeters;

  /// 所在顺时针区间索引（0..13），对应 `station[segmentIndex] -> station[(segmentIndex + 1) % N]`。
  final int segmentIndex;

  /// 所在区间内的归一化比例 `[0.0, 1.0)`，可直接映射到拓扑图相邻站点间的轨道位置。
  final double segmentFraction;

  /// 车辆位置到闭环折线的最短垂直距离（米）。
  final double crossTrackMeters;

  /// 该处环路顺时针切线方位角（度，正北为 0，顺时针增加）。
  final double clockwiseTangentDeg;

  /// 归一化闭环弧长进度 `[0.0, 1.0)`。
  double get normalizedProgress =>
      loopTotalMeters <= 0 ? 0 : (loopMeters / loopTotalMeters) % 1.0;

  /// 是否位于校园环路有效容差范围内。
  bool get isOnLoop => crossTrackMeters <= kCampusBusMaxOffLoopMeters;
}

/// 预测车辆到达某座站点的时间与距离结果。
class CampusBusStationEta {
  const CampusBusStationEta({
    required this.station,
    required this.distanceMeters,
    required this.intermediateStops,
    required this.eta,
    required this.arriving,
  });

  /// 目标站点元数据。
  final CampusBusTopologyStation station;

  /// 沿当前行驶方向到目标站点的顺行距离（米）。
  final double distanceMeters;

  /// 车辆与目标站点之间途经的中间站数（不含目标站本身）。
  final int intermediateStops;

  /// 预测到站耗时；[arriving] 为 true 时为 [Duration.zero]。
  final Duration eta;

  /// 是否已进入站点不对称捕获区（站前 <= 20m 非高速直过，或站后 <= 14m 尚未加速离站）。
  final bool arriving;

  /// 格式化友好的中文预计到站文案，例如「进站中」「约 1 分钟」「约 4 分钟」。
  String formatEtaLabel() {
    if (arriving) return '进站中';
    final minutes = (eta.inSeconds / 60).ceil().clamp(1, 99);
    return '约 $minutes 分钟';
  }

  /// 格式化剩余距离文案，例如「约 120m」「约 1.2km」。
  String formatDistanceLabel() {
    if (distanceMeters < 1000) {
      final rounded = (distanceMeters / 10).round() * 10;
      return '约 ${rounded < 10 ? 10 : rounded}m';
    }
    return '约 ${(distanceMeters / 1000).toStringAsFixed(1)}km';
  }
}

/// 一辆正在校园线网上投入运行的追踪车辆完整快照。
class TrackedCampusBus {
  const TrackedCampusBus({
    required this.vehicle,
    required this.projection,
    required this.direction,
    required this.lineKind,
    required this.speedKmh,
    required this.speedEstimated,
    required this.isMoving,
    required this.currentSegmentLabel,
    required this.upcomingStations,
    this.isOnPeakTrack = false,
    this.peakTopologyPosition,
    this.currentSegmentLengthMeters = 274.0,
  });

  /// 原始服务端车辆状态。
  final ShuttleVehicle vehicle;

  /// 环路折线投影结果。
  final CampusBusLoopProjection projection;

  /// 综合轨迹与航向判定出的运行方向（内环蓝 / 外环黄）。
  final CampusBusLoopDirection direction;

  /// 线路分类与辅助推断类型。
  final CampusBusLineKind lineKind;

  /// 当前有效车速（km/h，非负有限值）。
  final double speedKmh;

  /// 为 true 表示车速由连续 GPS 位移估算（接口未返回有效 `sp`）。
  final bool speedEstimated;

  /// 是否处于行驶状态（否则为停靠或候客）。
  final bool isMoving;

  /// 当前区段描述，例如「正停靠 图书馆」或「明德楼 → 风云剧场」。
  final String currentSegmentLabel;

  /// 按当前行驶方向排布的前方站点预测到站列表（首项为下一站）。
  final List<CampusBusStationEta> upcomingStations;

  /// 车辆当前是否判定行驶在经由风云剧场的 S 形高峰线轨道上。
  final bool isOnPeakTrack;

  /// 位于高峰线时的连续站序位置 `[0.0, 10.0]`（0 = 行政楼南，5 = 风云剧场，10 = 滨江食堂）。
  final double? peakTopologyPosition;

  /// 当前所在轨道区间的真实地理长度（米），用于前端按物理速度进行限幅航位推算。
  final double currentSegmentLengthMeters;

  /// 车号（例如 `NXD12`）。
  String get id => vehicle.id;

  /// 下一站预测；方向未知或列表为空时为 null。
  CampusBusStationEta? get nextStation =>
      upcomingStations.isEmpty ? null : upcomingStations.first;

  /// 是否正处于站点捕获半径内（进站停靠 / 即将进站），用于触发拓扑图进站交互动效。
  bool get isArrivingAtStation => nextStation?.arriving ?? false;

  /// 当前进站捕获的站点 ID；未进站时为 null。
  String? get dockedStationId =>
      isArrivingAtStation ? nextStation?.station.id : null;

  /// 拓扑图普通环线上的连续顺时针位置索引 `segmentIndex + segmentFraction`（范围 `[0, N)`）。
  double get topologyStationPosition =>
      projection.segmentIndex + projection.segmentFraction;
}

/// 某座站点即将到站的单个班车条目。
class CampusBusStationArrivalItem {
  const CampusBusStationArrivalItem({required this.shuttle, required this.eta});

  /// 对应的运行车辆快照。
  final TrackedCampusBus shuttle;

  /// 该车到达目标站点的预测信息。
  final CampusBusStationEta eta;
}

/// 某座站点的分方向到站预测汇总（用于站点底部弹层）。
class CampusBusStationArrivalSummary {
  const CampusBusStationArrivalSummary({
    required this.station,
    required this.innerArrivals,
    required this.outerArrivals,
    required this.nextInnerStation,
    required this.nextOuterStation,
  });

  /// 被查询的站点。
  final CampusBusTopologyStation station;

  /// 内环方向（蓝色圆环）按预计到站时间升序排列的在线车辆。
  final List<CampusBusStationArrivalItem> innerArrivals;

  /// 外环方向（黄色圆环）按预计到站时间升序排列的在线车辆。
  final List<CampusBusStationArrivalItem> outerArrivals;

  /// 内环方向离开本站后的下一座站。
  final CampusBusTopologyStation nextInnerStation;

  /// 外环方向离开本站后的下一座站。
  final CampusBusTopologyStation nextOuterStation;
}
