import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/shuttle/shuttle_models.dart';
import 'campus_map_data.dart';
import 'campus_map_native.dart';
import 'campus_map_windows.dart';

/// A renderer for the unified basemap and backend-owned campus overlays.
///
/// No default style, places, geometry, routing or street imagery is generated.
/// Tests can explicitly set [useNativeMap] to false.
class CampusMapCanvas extends StatelessWidget {
  const CampusMapCanvas({
    super.key,
    required this.styleUrl,
    this.proxyOrigin,
    required this.selectedPlace,
    required this.floor,
    required this.selectedRoom,
    required this.onPlaceSelected,
    required this.onRoomSelected,
    this.places = const [],
    this.shuttleVehicles = const [],
    this.shuttleDirections = const {},
    this.rooms = const [],
    this.buildingGeoJson,
    this.featuresGeoJson,
    this.floorGeoJson,
    this.ghostFloorsGeoJson = const {},
    this.routeGeoJson,
    this.streetCoverageGeoJson,
    this.onStreetEntry,
    this.streetCoverage = false,
    this.showRoute = false,
    this.category,
    this.mapLayer = CampusMapLayer.standard,
    this.resetToken = 0,
    this.zoomDelta = 0,
    this.useNativeMap = true,
    this.userPoint,
    this.userHeading,
    this.focusToken = 0,
    this.viewportInsets = EdgeInsets.zero,
    this.markerPlaces = const [],
    this.routePassedGeoJson,
    this.navigating = false,
    this.navPoint,
    this.navBearing,
    this.fitRoute = true,
  });

  /// 当前完整车辆列表，仅由公共交通图层消费。
  final List<ShuttleVehicle> shuttleVehicles;

  /// 已应用迟滞的四向车头方向。
  final Map<String, ShuttleDirection> shuttleDirections;

  final String styleUrl;
  final Uri? proxyOrigin;
  final CampusPlace? selectedPlace;
  final CampusFloor? floor;
  final CampusRoom? selectedRoom;
  final ValueChanged<CampusPlace> onPlaceSelected;
  final ValueChanged<CampusRoom> onRoomSelected;
  final List<CampusPlace> places;
  final List<CampusRoom> rooms;
  final Map<String, dynamic>? buildingGeoJson;

  /// 通用地物（道路/绿地/广场等）几何；视觉由底图瓦片渲染，App 仅挂近透明命中层供点击查询。
  final Map<String, dynamic>? featuresGeoJson;

  final Map<String, dynamic>? floorGeoJson;

  /// 整栋楼各层几何（按楼层 id）。当前层上色，其余层作为半透明楼板叠放，
  /// 形成「就地分层」的 2.5D 效果。
  final Map<String, Map<String, dynamic>> ghostFloorsGeoJson;
  final Map<String, dynamic>? routeGeoJson;
  final Map<String, dynamic>? streetCoverageGeoJson;
  final ValueChanged<CampusPlace>? onStreetEntry;
  final bool streetCoverage;
  final bool showRoute;
  final PlaceCategory? category;

  /// 当前底图图层模式（标准 / 3D 城市 / 公交地铁 / 街景；卫星图预留未接入）。
  final CampusMapLayer mapLayer;
  final int resetToken;
  final int zoomDelta;
  final bool useNativeMap;
  final GeoPoint? userPoint;

  /// 手机朝向（度，0 = 正北，顺时针）；为空时蓝点不画朝向光束。
  final double? userHeading;
  final int focusToken;

  /// 被面板/卡片遮挡的区域（逻辑像素）。选中楼宇时相机按此内缩，
  /// 让目标落在未被遮挡区域的正中，而不是整屏中心。
  final EdgeInsets viewportInsets;

  /// 需要在地图上标注的地点（分类筛选或搜索结果），点击标注即选中。
  /// 调用方应保持列表引用稳定：图层按引用判断是否需要重建。
  final List<CampusPlace> markerPlaces;

  /// 导航中已走过的路线（画成灰色）。只更新数据源，不重建图层。
  final Map<String, dynamic>? routePassedGeoJson;

  /// 导航中：相机锁定在 [navPoint]，按 [navBearing]（前进方向）旋转并倾斜，
  /// 随定位持续跟随；不再按选中地点取景。
  final bool navigating;
  final GeoPoint? navPoint;
  final double? navBearing;

  /// 有路线且不在跟随时，是否把相机取景到整条路线（预览、导航「全览」）。
  /// 为 false 时保留用户手动拖动后的视角（导航中拖动了地图）。
  final bool fitRoute;

  @override
  Widget build(BuildContext context) {
    if (!kIsWeb &&
        defaultTargetPlatform == TargetPlatform.windows &&
        useNativeMap &&
        styleUrl.isNotEmpty) {
      final origin = proxyOrigin;
      if (origin == null ||
          origin.host != '127.0.0.1' ||
          origin.scheme != 'http') {
        return const Center(child: Text('地图本地服务不可用，请重新打开校园地图'));
      }
      return CampusMapWindows(
        key: ValueKey((origin, styleUrl)),
        configuration: this,
        origin: origin,
      );
    }
    final mobile =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS);
    if (styleUrl.trim().isEmpty || !useNativeMap || !mobile) {
      // Deliberately a plain surface, not an invented map or a map screenshot.
      // The containing page owns empty/configuration/unavailable messaging.
      return const ColoredBox(color: Color(0xFFF1F3F5));
    }
    // 不按样式串加 key：样式变化由原生端原地 setStyle，避免整张地图销毁重建。
    return CampusMapNative(configuration: this);
  }
}
