import 'dart:math' as math;

/// 小公交模块内部使用的 WGS84 地理坐标。
class CampusBusGeoPoint {
  const CampusBusGeoPoint({required this.longitude, required this.latitude});

  final double longitude;
  final double latitude;

  /// 序列化为经纬度映射。
  Map<String, dynamic> toJson() => {'lng': longitude, 'lat': latitude};

  /// 从经纬度映射反序列化。
  factory CampusBusGeoPoint.fromJson(Map<String, dynamic> json) =>
      CampusBusGeoPoint(
        longitude: (json['lng'] as num).toDouble(),
        latitude: (json['lat'] as num).toDouble(),
      );

  /// 坐标是否为合法有限经纬度值。
  bool get isValid =>
      longitude.isFinite &&
      latitude.isFinite &&
      longitude >= -180 &&
      longitude <= 180 &&
      latitude >= -90 &&
      latitude <= 90;
}

/// 两点的近似距离（米）。校园尺度下等距投影足够准确。
double metersBetweenCampusBusPoints(CampusBusGeoPoint a, CampusBusGeoPoint b) {
  const metersPerDegree = 111320.0;
  final dLat = (a.latitude - b.latitude) * metersPerDegree;
  final dLng =
      (a.longitude - b.longitude) *
      metersPerDegree *
      math.cos(a.latitude * math.pi / 180);
  return math.sqrt(dLat * dLat + dLng * dLng);
}

/// 一辆小公交当前的服务端状态；在线标志直接来自网页使用的 `ol` 字段。
class CampusBusVehicle {
  const CampusBusVehicle({
    required this.id,
    required this.point,
    required this.heading,
    required this.online,
    this.speedKmh,
    this.gpsTime,
  });

  final String id;
  final CampusBusGeoPoint point;
  final double heading;
  final bool online;

  /// 接口回报车速（km/h）；通天星协议 `sp` 字段单位为 0.1 km/h，无效或超界时为 null。
  final double? speedKmh;

  /// 接口回报定位时间（`gt` 字段）；仅用于速度估算与展示，不参与在线判定。
  final DateTime? gpsTime;

  /// 解析网页采用的高德显示坐标并转为 WGS84；无效记录不参与显示。
  static CampusBusVehicle? parse(Map<String, dynamic> row) {
    double? number(Object? v) =>
        v is num ? v.toDouble() : double.tryParse('$v');
    DateTime? parseTime(Object? v) {
      if (v is! String) return null;
      final trimmed = v.trim();
      if (trimmed.isEmpty) return null;
      return DateTime.tryParse(trimmed.replaceFirst(' ', 'T'));
    }

    final id = row['vid']?.toString().trim() ?? '';
    final lng = number(row['mlng']);
    final lat = number(row['mlat']);
    final heading = number(row['hx']);
    if (id.isEmpty ||
        lng == null ||
        lat == null ||
        heading == null ||
        !heading.isFinite ||
        !lng.isFinite ||
        !lat.isFinite ||
        lng <= 0 ||
        lng > 180 ||
        lat <= 0 ||
        lat > 90) {
      return null;
    }
    final rawSpeed = number(row['sp']);
    final speedKmh =
        rawSpeed != null &&
            rawSpeed.isFinite &&
            rawSpeed >= 0 &&
            rawSpeed <= 1200
        ? rawSpeed / 10.0
        : null;
    return CampusBusVehicle(
      id: id,
      point: campusBusGcjToWgs84(lng, lat),
      heading: heading,
      online: number(row['ol']) == 1,
      speedKmh: speedKmh,
      gpsTime: parseTime(row['gt']),
    );
  }
}

/// 已标注的双向上车点，坐标为最终 WGS84。
class CampusBusStation {
  const CampusBusStation({
    required this.id,
    required this.name,
    required this.first,
    required this.second,
  });

  final String id;
  final String name;
  final CampusBusGeoPoint first;
  final CampusBusGeoPoint second;

  /// 取双向上车点的中点作为拓扑投影与站心参考点。
  CampusBusGeoPoint unifiedPoint() => CampusBusGeoPoint(
    longitude: (first.longitude + second.longitude) / 2,
    latitude: (first.latitude + second.latitude) / 2,
  );
}

/// 五次迭代 GCJ-02 逆变换至 WGS84，保留完整精度。
CampusBusGeoPoint campusBusGcjToWgs84(double longitude, double latitude) {
  var lng = longitude;
  var lat = latitude;
  for (var i = 0; i < 5; i++) {
    final x = lng - 105;
    final y = lat - 35;
    var a =
        -100 +
        2 * x +
        3 * y +
        .2 * y * y +
        .1 * x * y +
        .2 * math.sqrt(x.abs());
    a +=
        (20 * math.sin(6 * x * math.pi) + 20 * math.sin(2 * x * math.pi)) *
        2 /
        3;
    a += (20 * math.sin(y * math.pi) + 40 * math.sin(y / 3 * math.pi)) * 2 / 3;
    a +=
        (160 * math.sin(y / 12 * math.pi) + 320 * math.sin(y * math.pi / 30)) *
        2 /
        3;
    var b = 300 + x + 2 * y + .1 * x * x + .1 * x * y + .1 * math.sqrt(x.abs());
    b +=
        (20 * math.sin(6 * x * math.pi) + 20 * math.sin(2 * x * math.pi)) *
        2 /
        3;
    b += (20 * math.sin(x * math.pi) + 40 * math.sin(x / 3 * math.pi)) * 2 / 3;
    b +=
        (150 * math.sin(x / 12 * math.pi) + 300 * math.sin(x / 30 * math.pi)) *
        2 /
        3;
    final sinLat = math.sin(lat * math.pi / 180);
    final m = 1 - .006693421622965943 * sinLat * sinLat;
    final deltaLng =
        b *
        180 /
        (6378245 / math.sqrt(m) * math.cos(lat * math.pi / 180) * math.pi);
    final deltaLat =
        a *
        180 /
        (6378245 * (1 - .006693421622965943) / (m * math.sqrt(m)) * math.pi);
    lng -= lng + deltaLng - longitude;
    lat -= lat + deltaLat - latitude;
  }
  return CampusBusGeoPoint(longitude: lng, latitude: lat);
}
