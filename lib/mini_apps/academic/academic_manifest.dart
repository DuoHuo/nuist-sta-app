import 'package:flutter/material.dart';

import '../../core/app_manifest.dart';
import '../../core/colors.dart';
import 'academic_controller.dart';
import 'academic_monitor_controller.dart';
import 'academic_monitor_page.dart';
import 'academic_summary_card.dart';

/// 学业概览模块：学习页汇总卡片（融合门户）与按需拉取的学业监测详情页（教务）。
const academicManifest = AppManifest(
  id: 'academic',
  label: '学业概览',
  color: AppColors.accent,
  icon: Icons.school,
  entry: _entry,
  showInHomeGrid: false,
  onPortalBindingChanged: _portalBindingChanged,
  studyCard: StudyCardContribution(
    builder: _studyCard,
    order: 20,
    group: StudyCardGroup.academicSummary,
    onRefresh: _studyRefresh,
  ),
);

Widget _entry(BuildContext context) => const AcademicMonitorPage();

Widget _studyCard(BuildContext context) => const AcademicSummaryCard();

Future<void> _studyRefresh() => AcademicController.instance.refresh();

Future<void> _portalBindingChanged(bool bound) => Future.wait([
  AcademicController.instance.onPortalBindingChanged(bound),
  AcademicMonitorController.instance.onPortalBindingChanged(bound),
]);
