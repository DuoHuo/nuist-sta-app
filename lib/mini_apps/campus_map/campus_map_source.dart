import 'campus_map_data.dart';

class CampusMapSnapshot {
  const CampusMapSnapshot({
    this.places = const [],
    this.buildingGeoJson,
    this.featuresGeoJson,
    this.streetCoverageGeoJson,
    this.styleString,
    this.attribution,
    this.bounds,
    this.warning,
  });

  final String? styleString;
  final String? attribution;
  final List<double>? bounds;
  final String? warning;

  final List<CampusPlace> places;
  final Map<String, dynamic>? buildingGeoJson;

  /// 本地缓存序列化（校园快照整进整出）。
  Map<String, dynamic> toJson() => {
    'places': [for (final place in places) place.toJson()],
    'buildingGeoJson': buildingGeoJson,
    'featuresGeoJson': featuresGeoJson,
    'streetCoverageGeoJson': streetCoverageGeoJson,
    'styleString': styleString,
    'attribution': attribution,
    'bounds': bounds,
    'warning': warning,
  };

  factory CampusMapSnapshot.fromJson(Map<String, dynamic> json) {
    Map<String, dynamic>? map(dynamic value) =>
        value is Map ? Map<String, dynamic>.from(value) : null;
    return CampusMapSnapshot(
      places: [
        for (final place in (json['places'] as List? ?? const []))
          CampusPlace.fromJson(Map<String, dynamic>.from(place as Map)),
      ],
      buildingGeoJson: map(json['buildingGeoJson']),
      featuresGeoJson: map(json['featuresGeoJson']),
      streetCoverageGeoJson: map(json['streetCoverageGeoJson']),
      styleString: json['styleString'] as String?,
      attribution: json['attribution'] as String?,
      bounds: (json['bounds'] as List?)
          ?.whereType<num>()
          .map((v) => v.toDouble())
          .toList(),
      warning: json['warning'] as String?,
    );
  }

  /// 通用地物（道路/绿地/广场等）的轮廓，由 App 自建图层渲染。
  /// 底图瓦片是派生产物，新提交的地物不会立刻进瓦片，因此业务地物必须自绘。
  final Map<String, dynamic>? featuresGeoJson;

  final Map<String, dynamic>? streetCoverageGeoJson;
}

class CampusFloorSnapshot {
  const CampusFloorSnapshot({this.rooms = const [], this.geoJson});
  final List<CampusRoom> rooms;
  final Map<String, dynamic>? geoJson;
}

class CampusRouteRequest {
  const CampusRouteRequest({
    this.originPlaceId,
    this.originPoint,
    required this.destinationPlaceId,
    this.destinationFloorId,
    this.destinationRoomId,
    this.accessible = false,
  }) : assert(originPlaceId != null || originPoint != null, '起点必须是地点或坐标之一');

  /// 起点地点编号；以「我的位置」为起点时为 null，由 [originPoint] 提供坐标。
  final String? originPlaceId;

  /// 起点坐标（如我的位置）；与 originPlaceId 二选一。
  final GeoPoint? originPoint;
  final String destinationPlaceId;
  final String? destinationFloorId;
  final String? destinationRoomId;
  final bool accessible;
}

class CampusRouteResult {
  const CampusRouteResult({
    required this.geoJson,
    required this.instructions,
    this.summary,
  });
  final Map<String, dynamic> geoJson;
  final List<String> instructions;
  final String? summary;
}

/// 实现方负责对接实际 API，并把返回数据转换为地图模块模型。
abstract interface class CampusMapSource {
  bool get isConfigured;
  Future<CampusMapSnapshot> loadCampus();
  Future<CampusFloorSnapshot> loadFloor(String buildingId, String floorId);
  Future<CampusRouteResult?> planRoute(CampusRouteRequest request);
}

abstract interface class CampusMapRemoteSource {
  Future<CampusPlace> loadPlace(CampusPlace place);
  Future<List<CampusPlace>> searchPlaces(String query);
  Future<Map<String, dynamic>> locateWifi(
    List<Map<String, dynamic>> observations,
  );
  Future<Map<String, dynamic>> loadFingerprints({
    String? buildingId,
    String? floorId,
  });
  Future<Map<String, dynamic>> submitFingerprint(
    Map<String, dynamic> sample, {
    String? collectToken,
  });
}

/// 可将地图静态资源（底图瓦片、字形、精灵图、实拍图片、三维模型页）通过本地代理
/// 路由到校园传输层（含内置 VPN）的能力接口。
abstract interface class CampusMapResourceProxySource {
  /// 启动（或复用已启动的）本地代理，返回代理根地址（如 `http://127.0.0.1:54321`）。
  /// 未配置或当前平台不支持时返回 null。
  Future<Uri?> ensureResourceProxy();

  /// 将与地图后端同源的单个地址改写为本地代理地址；非同源或代理未就绪时原样返回。
  Uri rewriteResourceUri(Uri uri, {Uri? proxyOrigin});

  /// 将 MapLibre 样式 JSON 中同源的 tiles/sprite/glyphs/data 地址改写为本地代理地址。
  /// 代理未就绪或 JSON 无法解析时原样返回。
  String rewriteStyleForProxy(String styleString, {Uri? proxyOrigin});
}

class UnconfiguredCampusMapSource implements CampusMapSource {
  const UnconfiguredCampusMapSource();
  @override
  bool get isConfigured => false;
  @override
  Future<CampusMapSnapshot> loadCampus() async => const CampusMapSnapshot();
  @override
  Future<CampusFloorSnapshot> loadFloor(
    String buildingId,
    String floorId,
  ) async => const CampusFloorSnapshot();
  @override
  Future<CampusRouteResult?> planRoute(CampusRouteRequest request) async =>
      null;
}
