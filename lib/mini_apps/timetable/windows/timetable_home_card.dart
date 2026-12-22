import 'package:flutter/material.dart';

import '../../../core/navigation/app_navigation.dart';
import '../timetable_controller.dart';
import '../timetable_desktop_agenda.dart';

/// 桌面日程在半宽和全宽下共用同一周选择器，切换宽度不重置日期。
class WindowsTimetableHomeCard extends StatefulWidget {
  const WindowsTimetableHomeCard({super.key});
  @override
  State<WindowsTimetableHomeCard> createState() =>
      _WindowsTimetableHomeCardState();
}

class _WindowsTimetableHomeCardState extends State<WindowsTimetableHomeCard> {
  final _controller = TimetableController.instance;

  @override
  void initState() {
    super.initState();
    _controller.ensureStarted();
  }

  void _openTimetable() => AppNavigation.push(context, '/apps/timetable');

  /// 登录：回来后只刷新绑定状态（UI）。绑定成功的同步由注册表统一分发。
  Future<void> _openLogin() async {
    await AppNavigation.push(context, '/portal-bind');
    if (!mounted) return;
    await _controller.refreshPortalBound();
  }

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<TodayViewSnapshot>(
        valueListenable: _controller.todayViewListenable,
        builder: (context, _, _) => ValueListenableBuilder(
          valueListenable: _controller.appearanceListenable,
          builder: (context, appearance, _) => TimetableDesktopAgenda(
            snapshot: _controller.todayViewSnapshot(),
            controller: _controller,
            mondayFirst: appearance.weekStartsOnMonday,
            open: _openTimetable,
            login: _openLogin,
          ),
        ),
      );
}
