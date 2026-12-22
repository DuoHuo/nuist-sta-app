import 'package:flutter/material.dart';

import '../../core/app_manifest.dart';
import 'pu_card.dart';
import 'windows/pu_card.dart';
import 'pu_controller.dart';
import 'pu_page.dart';

/// 第二课堂 PU 的入口与学习卡片注册信息。
final puManifest = AppManifest(
  windowsTile: (
    order: 110,
    icon: Icons.school_outlined,
    color: const Color(0xffff9138),
  ),
  id: 'pu',
  label: '第二课堂 PU',
  color: const Color(0xFFC2642A),
  icon: Icons.school_outlined,
  entry: (_) => const PuPage(),
  windowsBuilder: (_) => const WindowsPuPage(),
  entryNotice: EntryNotice(
    title: 'PU 登录',
    message: '首次使用需登录 PU，账号为学号。',
    shouldShow: PuController.instance.needsLogin,
  ),
  studyCard: StudyCardContribution(
    order: 60,
    builder: (_) => const PuStudyCard(),
    windowsBuilder: (_) => const WindowsPuStudyCard(),
    onRefresh: PuController.instance.refreshHours,
  ),
);
