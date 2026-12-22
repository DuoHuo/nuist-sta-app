import 'package:flutter/material.dart';

import '../../core/app_manifest.dart';
import '../../core/refresh/silent_refresh.dart';
import 'timetable_controller.dart';
import 'timetable_exams_card.dart';
import 'windows/timetable_exams_card.dart';
import 'timetable_exams_page.dart';

/// 「考试安排」小程序注册信息（issue #30）。
///
/// 这是课表考试数据在主页的直观入口：数据复用课表已同步的考试，
/// 本小程序只新增展示（卡片 + 全屏列表），不修改课表任何已有实现。
/// 颜色取考试默认色 [kDefaultExamColor] 同款红，与课表里的考试格一致。
const examScheduleManifest = AppManifest(
  windowsTile: (
    order: 60,
    icon: Icons.assignment_outlined,
    color: Color(0xff259dff),
  ),
  id: 'exam-schedule',
  label: '考试安排',
  color: Color(0xFFC62828),
  glyph: '考',
  entry: _entry,
  windowsBuilder: _windowsEntry,
  homeCard: _homeCard,
  homeCardContribution: HomeCardContribution(
    builder: _homeCardSized,
    windowsBuilder: _windowsCard,
    windowsQuarter: true,
    supportedSizes: {HomeCardSize.compact, HomeCardSize.full},
    defaultSize: HomeCardSize.compact,
    defaultOrder: 20,
    onRefresh: _homeRefresh,
  ),
  onHomeRefresh: _homeRefresh,
  onPortalBindingChanged: _portalBindingChanged,
);

Widget _entry(BuildContext context) => const TimetableExamsPage();

Widget _homeCard(BuildContext context) => const TimetableExamsCard();

Widget _homeCardSized(BuildContext context, HomeCardSize size) =>
    TimetableExamsCard(size: size);

/// 首页下拉等同课表手动同步（考试随课表一起拉取）；未绑定门户时不发请求。
Future<void> _homeRefresh() async {
  final result = await TimetableController.instance.manualSync();
  SilentRefresh.reportParts(result.batch);
}

/// 绑定变更由课表模块统一处理；考试共享其状态，不重复同步或清理。
Future<void> _portalBindingChanged(bool bound) async {}

Widget _windowsCard(BuildContext context, HomeCardSize size) =>
    const WindowsTimetableExamsCard();

Widget _windowsEntry(BuildContext context) => const WindowsTimetableExamsPage();
