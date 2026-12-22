import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../core/app_manifest.dart';
import '../../core/refresh/silent_refresh.dart';
import 'timetable_controller.dart';
import 'timetable_home_card.dart';
import 'timetable_launch.dart';
import 'timetable_page.dart';
import 'timetable_schedule_event.dart';
import 'timetable_tile_icon.dart';
import 'windows/timetable_home_card.dart';

/// 实时课表小程序注册信息。
const timetableManifest = AppManifest(
  windowsTile: (
    order: 50,
    icon: Icons.calendar_month_outlined,
    color: Color(0xffed558b),
  ),
  id: 'timetable',
  label: '课表',
  color: Color(0xFF0082EF),
  iconWidget: _tileIcon,
  entry: _entry,
  windowsBuilder: _windowsEntry,
  homeCard: _homeCard,
  homeCardContribution: HomeCardContribution(
    builder: _homeCardSized,
    windowsBuilder: _windowsCard,
    windowsPosition: WindowsCardPosition.agenda,
    supportedSizes: {HomeCardSize.compact, HomeCardSize.full},
    defaultSize: HomeCardSize.full,
    defaultOrder: 30,
    onRefresh: _homeRefresh,
  ),
  onHomeRefresh: _homeRefresh,
  onPortalBindingChanged: _portalBindingChanged,
);

Widget _tileIcon(BuildContext context) => const TimetableTileIcon();

Widget _entry(BuildContext context) => _page(context, TimetablePage.new);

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

Widget _windowsCard(BuildContext context, HomeCardSize size) =>
    const WindowsTimetableHomeCard();

Widget _windowsEntry(BuildContext context) =>
    _page(context, WindowsTimetablePage.new);

/// 通知、组件和考试定位共用路由参数。平台只决定实例化哪个视图。
Widget _page(
  BuildContext context,
  Widget Function({
    bool focusTomorrow,
    bool focusNextWeek,
    int? focusTomorrowToken,
    bool openWidgetSettings,
    Object? widgetLaunchRequest,
    ScheduleEvent? focusEvent,
  })
  build,
) {
  final state = GoRouter.maybeOf(context) == null
      ? null
      : GoRouterState.of(context);
  final extra = state?.extra;
  final query = state?.uri.queryParameters;
  return build(
    focusTomorrow: query?['focus'] == 'tomorrow',
    focusTomorrowToken: extra is TimetableLaunchExtra ? extra.focusToken : null,
    focusNextWeek: query?['week'] == 'next',
    openWidgetSettings: query?['open'] == 'widgetSettings',
    widgetLaunchRequest: extra is TimetableWidgetLaunchRequest ? extra : null,
    focusEvent: extra is ScheduleEvent ? extra : null,
  );
}
