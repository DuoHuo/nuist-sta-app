import 'package:flutter/material.dart';

import '../../core/app_manifest.dart';
import 'sunshine_run_controller.dart';
import 'sunshine_run_home_card.dart';
import 'sunshine_run_page.dart';

/// 阳光跑原生计算器：首页宫格入口、双尺寸只读首页卡片与门户年级识别联动。
const sunshineRunManifest = AppManifest(
  id: 'sunshine-run',
  label: '阳光跑',
  color: Color(0xFFFF7D00),
  icon: Icons.directions_run_rounded,
  entry: _entry,
  homeCardContribution: HomeCardContribution(
    builder: _homeCardSized,
    supportedSizes: {HomeCardSize.compact, HomeCardSize.full},
    defaultSize: HomeCardSize.compact,
    defaultOrder: 40,
    defaultVisible: false,
  ),
  onPortalBindingChanged: _bindingChanged,
);

Widget _entry(BuildContext context) => const SunshineRunPage();

Widget _homeCardSized(BuildContext context, HomeCardSize size) =>
    SunshineRunHomeCard(size: size);

Future<void> _bindingChanged(bool bound) =>
    SunshineRunController.instance.onPortalBindingChanged(bound);
