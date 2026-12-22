import 'package:flutter/material.dart';

import '../../core/app_manifest.dart';
import 'campus_bus_page.dart';

/// 「小公交」小程序的注册信息。
///
/// 首页宫格展示港铁荃湾线红底巴士图标，点击进入全屏类港铁 MTR 风格线路拓扑页；
/// 车辆位置轮询、站点坐标与双线追踪均在小程序内部独立实现。
const campusBusManifest = AppManifest(
  id: 'campus-bus',
  label: '小公交',
  color: Color(0xFFE2231A),
  icon: Icons.directions_bus_rounded,
  entry: _campusBusEntry,
  windowsBuilder: _windowsBusEntry,
);

Widget _campusBusEntry(BuildContext context) => const CampusBusPage();

Widget _windowsBusEntry(BuildContext context) => const WindowsCampusBusPage();
