import 'dart:math';

/// WGS84 地理坐标，独立于具体地图或拓扑渲染引擎。
class GeoPoint {
  const GeoPoint({required this.longitude, required this.latitude});

  final double longitude;
  final double latitude;

  Map<String, dynamic> toJson() => {'lng': longitude, 'lat': latitude};

  factory GeoPoint.fromJson(Map<String, dynamic> json) => GeoPoint(
    longitude: (json['lng'] as num).toDouble(),
    latitude: (json['lat'] as num).toDouble(),
  );

  bool get isValid =>
      longitude.isFinite &&
      latitude.isFinite &&
      longitude >= -180 &&
      longitude <= 180 &&
      latitude >= -90 &&
      latitude <= 90;
}

/// 两点的近似距离（米）。校园尺度下等距投影足够准确。
double metersBetween(GeoPoint a, GeoPoint b) {
  const metersPerDegree = 111320.0;
  final dLat = (a.latitude - b.latitude) * metersPerDegree;
  final dLng =
      (a.longitude - b.longitude) *
      metersPerDegree *
      cos(a.latitude * pi / 180);
  return sqrt(dLat * dLat + dLng * dLng);
}
