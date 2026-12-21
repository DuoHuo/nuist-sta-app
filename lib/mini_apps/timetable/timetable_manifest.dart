import 'package:flutter/material.dart';

import '../../core/app_manifest.dart';
import '../../core/refresh/silent_refresh.dart';
import 'timetable_controller.dart';
import 'timetable_home_card.dart';
import 'timetable_page.dart';
import 'timetable_tile_icon.dart';

/// 实时课表小程序注册信息。
const timetableManifest = AppManifest(
  id: 'timetable',
  label: '课表',
  color: Color(0xFF0082EF),
  iconWidget: _tileIcon,
  entry: _entry,
  homeCard: _homeCard,
  homeCardContribution: HomeCardContribution(
    builder: _homeCardSized,
    supportedSizes: {HomeCardSize.compact, HomeCardSize.full},
    defaultSize: HomeCardSize.full,
    defaultOrder: 30,
    onRefresh: _homeRefresh,
  ),
  onHomeRefresh: _homeRefresh,
  onPortalBindingChanged: _portalBindingChanged,
);

Widget _tileIcon(BuildContext context) => const TimetableTileIcon();

Widget _entry(BuildContext context) => const TimetablePage();

Widget _homeCard(BuildContext context) => const TimetableHomeCard();

Widget _homeCardSized(BuildContext context, HomeCardSize size) =>
    TimetableHomeCard(size: size);

/// 本地重读不计为远程更新。课程、考试、PU 由考试卡片合并上报。
Future<void> _homeRefresh() async {
  if (await TimetableController.instance.refreshLocal()) {
    SilentRefresh.reportParts(RefreshBatch({}));
  } else {
    SilentRefresh.reportParts(RefreshBatch({'本地课表': RefreshStatus.failure}));
  }
}

Future<void> _portalBindingChanged(bool bound) =>
    TimetableController.instance.onPortalBindingChanged(bound);
