import 'package:flutter/material.dart';

import '../../core/app_manifest.dart';
import 'fitness_calculator_page.dart';

/// 在首页提供独立的体测成绩计算入口。
const fitnessCalculatorManifest = AppManifest(
  id: 'fitness-calculator',
  label: '体测计算器',
  color: Color(0xFF008577),
  icon: Icons.monitor_heart_outlined,
  entry: _entry,
);

Widget _entry(BuildContext context) => const FitnessCalculatorPage();
