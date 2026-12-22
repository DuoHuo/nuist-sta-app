import 'package:flutter/material.dart';

import '../../core/app_manifest.dart';
import 'electricity_controller.dart';
import 'electricity_home_card.dart';
import 'windows/electricity_home_card.dart';
import 'electricity_page.dart';

/// 宿舍电费小程序：首页顶部常驻余额卡片，点进去看历史折线与换宿舍。
const electricityManifest = AppManifest(
  windowsTile: (order: 30, icon: Icons.bolt_outlined, color: Color(0xffff9138)),
  id: 'electricity',
  label: '宿舍电费',
  color: Color(0xFFFF7D00),
  icon: Icons.bolt,
  entry: _entry,
  windowsBuilder: _windowsEntry,
  homeCard: _homeCard,
  homeCardContribution: HomeCardContribution(
    builder: _homeCardSized,
    windowsBuilder: _windowsCard,
    windowsQuarter: true,
    supportedSizes: {HomeCardSize.compact, HomeCardSize.full},
    defaultSize: HomeCardSize.compact,
    defaultOrder: 10,
    onRefresh: _homeRefresh,
  ),
  onHomeRefresh: _homeRefresh,
  onPortalBindingChanged: _portalBindingChanged,
);

Widget _entry(BuildContext context) => const ElectricityPage();

Widget _homeCard(BuildContext context) => const ElectricityHomeCard();

Widget _homeCardSized(BuildContext context, HomeCardSize size) =>
    ElectricityHomeCard(size: size);

Future<void> _homeRefresh() => ElectricityController.instance.refresh();

Future<void> _portalBindingChanged(bool bound) =>
    ElectricityController.instance.onPortalBindingChanged(bound);

Widget _windowsCard(BuildContext context, HomeCardSize size) =>
    const WindowsElectricityHomeCard();

Widget _windowsEntry(BuildContext context) => const WindowsElectricityPage();
