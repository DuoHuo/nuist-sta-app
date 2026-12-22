import 'package:flutter/material.dart';

import '../../core/app_manifest.dart';
import 'campus_map_api.dart';
import 'campus_map_page.dart';

const campusMapManifest = AppManifest(
  windowsTile: (order: 40, icon: Icons.map_outlined, color: Color(0xff9774ef)),
  id: 'campus-map',
  label: '校园地图',
  color: Color(0xFF00B578),
  icon: Icons.map,
  entry: _campusMapEntry,
  windowsBuilder: _windowsEntry,
);

Widget _campusMapEntry(BuildContext context) => const _ConnectedCampusMap();
Widget _windowsEntry(BuildContext context) => const _WindowsCampusMap();

/// 两端共用地图数据源的创建与释放，不复用对方的页面。
abstract class _ConnectedMapState<T extends StatefulWidget> extends State<T> {
  late final CampusMapApi api = CampusMapApi();
  @override
  void dispose() {
    api.close();
    super.dispose();
  }
}

class _ConnectedCampusMap extends StatefulWidget {
  const _ConnectedCampusMap();
  @override
  State<_ConnectedCampusMap> createState() => _MobileMapState();
}

class _MobileMapState extends _ConnectedMapState<_ConnectedCampusMap> {
  @override
  Widget build(BuildContext context) => CampusMapPage(source: api);
}

class _WindowsCampusMap extends StatefulWidget {
  const _WindowsCampusMap();
  @override
  State<_WindowsCampusMap> createState() => _WindowsMapState();
}

class _WindowsMapState extends _ConnectedMapState<_WindowsCampusMap> {
  @override
  Widget build(BuildContext context) => WindowsCampusMapPage(source: api);
}
