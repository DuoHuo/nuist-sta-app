import 'package:flutter/material.dart';

import '../../core/app_manifest.dart';
import 'score_card.dart';
import 'windows/score_card.dart';
import 'score_controller.dart';
import 'score_page.dart';

/// 成绩查询小程序：学习页概况卡片与全屏成绩详情。
const scoreManifest = AppManifest(
  id: 'scores',
  label: '成绩查询',
  color: kScoreColor,
  icon: Icons.assessment_outlined,
  entry: _entry,
  windowsBuilder: _windowsEntry,
  showInHomeGrid: false,
  onPortalBindingChanged: _portalBindingChanged,
  studyCard: StudyCardContribution(
    builder: _studyCard,
    windowsBuilder: _windowsCard,
    order: 30,
    group: StudyCardGroup.academicSummary,
    onRefresh: _studyRefresh,
  ),
);

Widget _entry(BuildContext context) => const ScorePage();

Widget _studyCard(BuildContext context) => const ScoreCard();

Future<void> _studyRefresh() => ScoreController.instance.refresh();

Future<void> _portalBindingChanged(bool bound) =>
    ScoreController.instance.onPortalBindingChanged(bound);

Widget _windowsCard(BuildContext context) => const WindowsScoreCard();

Widget _windowsEntry(BuildContext context) => const WindowsScorePage();
