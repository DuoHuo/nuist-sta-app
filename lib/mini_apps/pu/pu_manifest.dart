import 'package:flutter/material.dart';

import '../../core/academic_mode.dart';
import '../../core/app_manifest.dart';
import 'pu_card.dart';
import 'pu_controller.dart';
import 'pu_page.dart';

/// 第二课堂 PU 的入口与学习卡片注册信息。
final puManifest = AppManifest(
  id: 'pu',
  label: '第二课堂 PU',
  color: const Color(0xFFC2642A),
  icon: Icons.school_outlined,
  entry: (_) => const PuPage(),
  supportedTracks: AcademicTrack.undergraduateOnly,
  entryNotice: EntryNotice(
    title: 'PU 登录',
    message: '首次使用需登录 PU，账号为学号。',
    shouldShow: PuController.instance.needsLogin,
  ),
  studyCard: StudyCardContribution(
    order: 60,
    builder: (_) => const PuStudyCard(),
    onRefresh: PuController.instance.refreshHours,
  ),
);
