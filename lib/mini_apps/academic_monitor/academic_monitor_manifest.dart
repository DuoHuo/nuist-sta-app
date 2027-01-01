import 'package:flutter/material.dart';

import '../../core/app_manifest.dart';
import 'academic_monitor_card.dart';
import 'academic_monitor_controller.dart';
import 'academic_monitor_page.dart';

/// 学业监测小程序：学习页学分进度卡片（位于成绩查询下方）与全屏监测详情。
const academicMonitorManifest = AppManifest(
  id: 'academic-monitor',
  label: '学业监测',
  color: kAcademicMonitorColor,
  icon: Icons.track_changes_outlined,
  entry: _entry,
  showInHomeGrid: false,
  onPortalBindingChanged: _portalBindingChanged,
  studyCard: StudyCardContribution(
    builder: _studyCard,
    order: 35,
    group: StudyCardGroup.academicSummary,
    onRefresh: _studyRefresh,
  ),
);

Widget _entry(BuildContext context) => const AcademicMonitorPage();

Widget _studyCard(BuildContext context) => const AcademicMonitorCard();

Future<void> _studyRefresh() => AcademicMonitorController.instance.refresh();

Future<void> _portalBindingChanged(bool bound) =>
    AcademicMonitorController.instance.onPortalBindingChanged(bound);
