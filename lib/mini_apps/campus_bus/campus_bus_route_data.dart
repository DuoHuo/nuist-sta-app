import 'package:flutter/material.dart';

import '../../core/shuttle/shuttle_models.dart';
import '../../core/shuttle/shuttle_stations.dart';

/// 拓扑图顶部线路筛选模式。
enum CampusBusLineFilter {
  /// 同屏展示普通环线与高峰线。
  all('全部'),

  /// 聚焦普通环线（14 站完整环路）。
  regular('普通环线'),

  /// 聚焦高峰线（11 站经风云剧场双向线）。
  peak('高峰线');

  const CampusBusLineFilter(this.label);

  /// 筛选条展示文案。
  final String label;
}

/// 拓扑图展示方向（默认贴合校园东西走向的横版，可一键切换竖版）。
enum CampusBusTopologyOrientation {
  /// 横版布局：西·滨江在左、东·行政楼在右，中央竖桥为风云剧场。
  horizontal,

  /// 竖版布局：东·行政楼在上、西·滨江在下，竖屏一屏纵览全线。
  vertical,
}

/// 小公交运行方向标识。
///
/// - 普通环线上：[inner] 为顺时针内环（蓝色圆环），[outer] 为逆时针外环（黄色圆环）；
/// - 高峰线上：[inner] 为行政楼南 → 滨江食堂方向（蓝色圆环），[outer] 为滨江食堂 → 行政楼南方向（黄色圆环）；
/// - [unknown]：首帧静止且航向歧义等暂无法确判的情况。
enum CampusBusLoopDirection {
  inner('内环', '顺时针'),
  outer('外环', '逆时针'),
  unknown('待判定', '方向识别中');

  const CampusBusLoopDirection(this.label, this.shortHint);

  /// 方向中文名。
  final String label;

  /// 普通环线方向的简短补充说明。
  final String shortHint;

  /// 结合线路类型返回方向补充说明（高峰线为往返终点提示，普通环线为顺/逆时针）。
  String hintFor({required bool onPeakTrack}) {
    if (!onPeakTrack) return shortHint;
    return switch (this) {
      CampusBusLoopDirection.inner => '往滨江食堂',
      CampusBusLoopDirection.outer => '往行政楼南',
      CampusBusLoopDirection.unknown => shortHint,
    };
  }
}

/// 线路运行分类与辅助推断结果。
///
/// 服务端状态接口不直接下发班次/线路字段；车辆驶入风云剧场高峰联络道时可直接判定为高峰线，
/// 其余路段结合时段与巡航轨迹做透明辅助提示。
enum CampusBusLineKind {
  /// 常规普通环线。
  regular('普通环线', 'Regular Loop'),

  /// 当前处于高峰时段，可能为普通环线或高峰线班次。
  peakWindowCandidate('普通环线（高峰时段）', 'Regular / Peak Window'),

  /// 车辆经行风云剧场联络道或呈现高峰线巡航特征。
  suspectedPeak('高峰线', 'Peak Line');

  const CampusBusLineKind(this.zhName, this.enName);

  /// 中文线路名称。
  final String zhName;

  /// 港铁样式英文线路名称。
  final String enName;
}

/// 站点在方案 B 竖向对称拓扑图上的轨道位置。
///
/// 东端「行政楼北—行政楼南」在上、西端「滨江食堂—滨江楼」在下：
/// - 左侧北路 7 站与右侧南路 7 站严格水平对齐；
/// - 高峰线经中央水平联络桥穿过「风云剧场」。
enum CampusBusTopologySide {
  /// 左侧北路 7 站（自上而下：行政楼北 → 气象楼北 → 文德楼 → 明德楼 → 人才公寓新南门 → 人才公寓南门 → 滨江食堂）。
  leftNorthRoad,

  /// 右侧南路 7 站（自上而下：行政楼南 → 气象楼南 → 气象谷 → 中苑老食堂 → 图书馆 → 逸夫楼 → 滨江楼）。
  rightSouthRoad,

  /// 中央高峰联络桥（明德楼 ↔ 风云剧场 ↔ 中苑老食堂）。
  centerPeakBridge,
}

/// 港铁 MTR + Stringers Ink & Stone 风格配色令牌，随系统深浅色切换以保证对比度。
@immutable
class CampusBusMtrPalette {
  const CampusBusMtrPalette({
    required this.regularLine,
    required this.peakLine,
    required this.innerRing,
    required this.outerRing,
    required this.innerRingInk,
    required this.outerRingInk,
    required this.unknownRing,
    required this.stationFill,
    required this.stationStroke,
    required this.mtrPrimaryText,
    required this.mtrSecondaryText,
    required this.trackHalo,
  });

  /// 普通环线主色：港铁荃湾线红（Tsuen Wan Line）。
  final Color regularLine;

  /// 高峰线主色：港铁将军澳线紫（Tseung Kwan O Line）。
  final Color peakLine;

  /// 内环车辆轨道内嵌珐琅圆环色：清透天蓝（在红/紫轨道上高辨识）。
  final Color innerRing;

  /// 外环车辆轨道内嵌珐琅圆环色：清透明黄（在红/紫轨道上高辨识）。
  final Color outerRing;

  /// 内环方向在浅/深底面文字与图例上的高对比主色。
  final Color innerRingInk;

  /// 外环方向在浅/深底面文字与图例上的高对比主色。
  final Color outerRingInk;

  /// 方向暂未确认车辆圆环色：中性灰。
  final Color unknownRing;

  /// 站点圆圈及换乘胶囊内部填充色。
  final Color stationFill;

  /// 站点圆圈及换乘胶囊外框描边色。
  final Color stationStroke;

  /// 港铁站名主色。
  final Color mtrPrimaryText;

  /// 英文站名与次级标注色。
  final Color mtrSecondaryText;

  /// 车辆标记与选中焦点的底色光晕。
  final Color trackHalo;

  /// 浅色主题色板。
  static const light = CampusBusMtrPalette(
    regularLine: Color(0xFFD9231E),
    peakLine: Color(0xFF7C4D9B),
    innerRing: Color(0xFF38BDF8),
    outerRing: Color(0xFFFDE047),
    innerRingInk: Color(0xFF0284C7),
    outerRingInk: Color(0xFFB45309),
    unknownRing: Color(0xFF64748B),
    stationFill: Color(0xFFFFFFFF),
    stationStroke: Color(0xFF171A1F),
    mtrPrimaryText: Color(0xFF171A1F),
    mtrSecondaryText: Color(0xFF5F6472),
    trackHalo: Color(0xFFFFFFFF),
  );

  /// 深色主题色板（保持色相并提亮，确保暗底清晰易读）。
  static const dark = CampusBusMtrPalette(
    regularLine: Color(0xFFEF4444),
    peakLine: Color(0xFFA774CE),
    innerRing: Color(0xFF38BDF8),
    outerRing: Color(0xFFFDE047),
    innerRingInk: Color(0xFF38BDF8),
    outerRingInk: Color(0xFFFACC15),
    unknownRing: Color(0xFF94A3B8),
    stationFill: Color(0xFF1C1D21),
    stationStroke: Color(0xFFE8EAEE),
    mtrPrimaryText: Color(0xFFF2F3F5),
    mtrSecondaryText: Color(0xFFA6AAB5),
    trackHalo: Color(0xFF1C1D21),
  );

  /// 按当前上下文主题明暗取得对应色板。
  static CampusBusMtrPalette of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? dark : light;

  /// 按行驶方向返回轨道内嵌车辆圆环色。
  Color directionColorFor(CampusBusLoopDirection direction) =>
      switch (direction) {
        CampusBusLoopDirection.inner => innerRing,
        CampusBusLoopDirection.outer => outerRing,
        CampusBusLoopDirection.unknown => unknownRing,
      };

  /// 按行驶方向返回底面文字、图例与波纹描边用的高对比色。
  Color directionInkFor(CampusBusLoopDirection direction) =>
      switch (direction) {
        CampusBusLoopDirection.inner => innerRingInk,
        CampusBusLoopDirection.outer => outerRingInk,
        CampusBusLoopDirection.unknown => unknownRing,
      };
}

/// 高峰线 11 座停靠站的官方顺序（自东端行政楼南经风云剧场至西端滨江食堂）。
const List<String> kPeakLineStationSequence = [
  'nuist-bus-stop-01', // 行政楼南
  'nuist-bus-stop-13', // 行政楼北
  'nuist-bus-stop-12', // 气象楼北
  'nuist-bus-stop-11', // 文德楼
  'nuist-bus-stop-10', // 明德楼
  'nuist-bus-stop-15', // 风云剧场（高峰线停靠）
  'nuist-bus-stop-04', // 中苑老食堂
  'nuist-bus-stop-05', // 图书馆
  'nuist-bus-stop-06', // 逸夫楼
  'nuist-bus-stop-07', // 滨江楼
  'nuist-bus-stop-08', // 滨江食堂
];

/// 高峰线停靠站点 ID 集合（11 座站点）。
final Set<String> kPeakLineStationIds = Set.unmodifiable(
  kPeakLineStationSequence,
);

/// 风云剧场站点 ID（仅高峰线停靠）。
const String kFengyunTheaterStationId = 'nuist-bus-stop-15';

/// 判定车辆仍在校园线网上的最大允许垂直偏离距离（米）。
const double kCampusBusMaxOffLoopMeters = 180.0;

/// 判定车辆即将进站的站前捕获距离阈值（米）。
const double kCampusBusStationCaptureMeters = 20.0;

/// 判定车辆已离站的站后释放距离阈值（米），超过后立刻恢复在轨滑行。
const double kCampusBusStationReleaseMeters = 14.0;

/// 车辆经过站点前方时判定为高速直过（不触发进站锁停）的车速阈值（km/h）。
const double kCampusBusStationPassThroughKmh = 16.5;

/// 车辆已驶过站心时判定为加速离站（立即释放站框）的车速阈值（km/h）。
const double kCampusBusStationDepartReleaseKmh = 12.0;

/// 校园小公交典型巡航速度基准（km/h），用于停站时稳定预测到站时间。
const double kCampusBusDefaultCruiseKmh = 15.0;

/// 预测到站时间时，每途经一座中间站叠加的平均停靠耗时（秒）。
const int kCampusBusStopDwellSeconds = 18;

/// 高峰线运营时段（本地时间闭区间）。
class CampusBusPeakWindow {
  const CampusBusPeakWindow({
    required this.startHour,
    required this.startMinute,
    required this.endHour,
    required this.endMinute,
    required this.label,
  });

  final int startHour;
  final int startMinute;
  final int endHour;
  final int endMinute;
  final String label;

  /// 判断给定本地时间是否落在该高峰窗口内。
  bool contains(DateTime time) {
    final minutes = time.hour * 60 + time.minute;
    final start = startHour * 60 + startMinute;
    final end = endHour * 60 + endMinute;
    return minutes >= start && minutes <= end;
  }
}

/// 2026 年 3 月校园小公交官方 6 个上下课高峰时段。
const List<CampusBusPeakWindow> kCampusBusPeakWindows = [
  CampusBusPeakWindow(
    startHour: 7,
    startMinute: 20,
    endHour: 8,
    endMinute: 10,
    label: '早高峰',
  ),
  CampusBusPeakWindow(
    startHour: 9,
    startMinute: 20,
    endHour: 10,
    endMinute: 10,
    label: '上午课间高峰',
  ),
  CampusBusPeakWindow(
    startHour: 11,
    startMinute: 20,
    endHour: 12,
    endMinute: 10,
    label: '午高峰',
  ),
  CampusBusPeakWindow(
    startHour: 13,
    startMinute: 20,
    endHour: 14,
    endMinute: 10,
    label: '午后高峰',
  ),
  CampusBusPeakWindow(
    startHour: 15,
    startMinute: 20,
    endHour: 16,
    endMinute: 10,
    label: '下午课间高峰',
  ),
  CampusBusPeakWindow(
    startHour: 17,
    startMinute: 20,
    endHour: 19,
    endMinute: 10,
    label: '晚高峰',
  ),
];

/// 判断给定本地时间是否处于校园高峰时段。
bool isCampusBusPeakWindow(DateTime time) =>
    kCampusBusPeakWindows.any((w) => w.contains(time));

/// 拓扑图上的单座站点元数据。
///
/// 索引 `0..13` 对应普通环线 14 站（顺时针），索引 `14` 为高峰线风云剧场站。
class CampusBusTopologyStation {
  const CampusBusTopologyStation({
    required this.index,
    required this.station,
    required this.enName,
    required this.isPeakStop,
    required this.side,
    required this.sideOrder,
    required this.sideCount,
    this.isRegularStop = true,
  });

  /// 在 [campusBusTopologyStations] 中的索引（0..13 为普通环线顺时针序，14 为风云剧场）。
  final int index;

  /// 底层核心站点模型（含 ID、中文名及双向 WGS84 坐标）。
  final ShuttleStation station;

  /// 港铁样式英文站名。
  final String enName;

  /// 是否为普通环线停靠站。
  final bool isRegularStop;

  /// 是否为高峰线停靠站（双线共站显示换乘胶囊，仅高峰停靠站显示高峰标签）。
  final bool isPeakStop;

  /// 在竖向对称拓扑图上所处轨道侧别。
  final CampusBusTopologySide side;

  /// 所在侧轨道上自上而下的排序序号（从 0 起；中央桥站为 3 与明德楼/中苑老食堂齐平）。
  final int sideOrder;

  /// 所在侧轨道的站点总数（左侧北路 7 站，右侧南路 7 站）。
  final int sideCount;

  /// 是否为普通环线与高峰线共用的换乘站点。
  bool get isInterchange => isRegularStop && isPeakStop;

  /// 站点唯一 ID。
  String get id => station.id;

  /// 站点中文名。
  String get zhName => station.name;
}

/// 普通环线 14 座站点的拓扑元数据（按地理顺时针顺序 `0..13`）。
final List<CampusBusTopologyStation>
campusBusRegularTopologyStations = List.unmodifiable([
  _regularStop(0, 'Admin Bldg. S', CampusBusTopologySide.rightSouthRoad, 0),
  _regularStop(1, 'Qixiang Bldg. S', CampusBusTopologySide.rightSouthRoad, 1),
  _regularStop(2, 'Qixiang Valley', CampusBusTopologySide.rightSouthRoad, 2),
  _regularStop(3, 'Old Canteen', CampusBusTopologySide.rightSouthRoad, 3),
  _regularStop(4, 'Library', CampusBusTopologySide.rightSouthRoad, 4),
  _regularStop(5, 'Yifu Bldg.', CampusBusTopologySide.rightSouthRoad, 5),
  _regularStop(6, 'Binjiang Bldg.', CampusBusTopologySide.rightSouthRoad, 6),
  _regularStop(7, 'Binjiang Canteen', CampusBusTopologySide.leftNorthRoad, 6),
  _regularStop(8, 'Talent Apt. S', CampusBusTopologySide.leftNorthRoad, 5),
  _regularStop(9, 'Talent Apt. New S', CampusBusTopologySide.leftNorthRoad, 4),
  _regularStop(10, 'Mingde Bldg.', CampusBusTopologySide.leftNorthRoad, 3),
  _regularStop(11, 'Wende Bldg.', CampusBusTopologySide.leftNorthRoad, 2),
  _regularStop(12, 'Qixiang Bldg. N', CampusBusTopologySide.leftNorthRoad, 1),
  _regularStop(13, 'Admin Bldg. N', CampusBusTopologySide.leftNorthRoad, 0),
]);

/// 高峰线风云剧场站拓扑元数据（位于中央联络桥，与明德楼、中苑老食堂齐平）。
final CampusBusTopologyStation campusBusFengyunTopologyStation =
    CampusBusTopologyStation(
      index: 14,
      station: shuttleFengyunTheaterStation,
      enName: 'Fengyun Theater',
      isRegularStop: false,
      isPeakStop: true,
      side: CampusBusTopologySide.centerPeakBridge,
      sideOrder: 3,
      sideCount: 7,
    );

/// 全部 15 座站点的完整拓扑元数据列表（前 14 座普通环线 + 末座风云剧场）。
final List<CampusBusTopologyStation> campusBusTopologyStations =
    List.unmodifiable([
      ...campusBusRegularTopologyStations,
      campusBusFengyunTopologyStation,
    ]);

/// 按官方顺序排列的高峰线 11 座站点拓扑元数据。
final List<CampusBusTopologyStation> campusBusPeakTopologyStations =
    List.unmodifiable([
      for (final id in kPeakLineStationSequence)
        findCampusBusTopologyStation(id)!,
    ]);

/// 按站点 ID 快速查找拓扑站点；未知 ID 返回 null。
CampusBusTopologyStation? findCampusBusTopologyStation(String id) {
  for (final item in campusBusTopologyStations) {
    if (item.id == id) return item;
  }
  return null;
}

CampusBusTopologyStation _regularStop(
  int index,
  String enName,
  CampusBusTopologySide side,
  int sideOrder,
) {
  final station = shuttleRegularLoopStations[index];
  return CampusBusTopologyStation(
    index: index,
    station: station,
    enName: enName,
    isRegularStop: true,
    isPeakStop: kPeakLineStationIds.contains(station.id),
    side: side,
    sideOrder: sideOrder,
    sideCount: 7,
  );
}
