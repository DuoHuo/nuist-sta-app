import 'package:flutter/material.dart';

import '../../core/app_manifest.dart';
import 'sunshine_run_controller.dart';
import 'sunshine_run_page.dart';

/// 阳光跑原生计算器：首页宫格入口与门户年级识别联动。
const sunshineRunManifest = AppManifest(
  windowsTile: (
    order: 70,
    icon: Icons.directions_run_rounded,
    color: Color(0xff51af7b),
  ),
  id: 'sunshine-run',
  label: '阳光跑',
  color: Color(0xFFFF7D00),
  icon: Icons.directions_run_rounded,
  entry: _entry,
  windowsBuilder: _windowsEntry,
  onPortalBindingChanged: _bindingChanged,
);

Widget _entry(BuildContext context) => const SunshineRunPage();

Future<void> _bindingChanged(bool bound) =>
    SunshineRunController.instance.onPortalBindingChanged(bound);

Widget _windowsEntry(BuildContext context) => const WindowsSunshineRunPage();
