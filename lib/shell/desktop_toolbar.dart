import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/app_info.dart';
import '../core/app_registry.dart';
import '../core/colors.dart';
import '../core/layout/app_pane_layout.dart';
import '../core/navigation/app_navigation.dart';
import '../core/refresh/refresh_feedback.dart';
import '../core/refresh/silent_refresh.dart';
import '../core/theme_mode.dart';
import '../core/weather/weather_controller.dart';
import '../core/weather/weather_home_banner.dart';
import '../mini_apps/timetable/timetable_controller.dart';
import 'announcement/announcement_controller.dart';
import 'announcement/announcement_overlay.dart';
import 'update/update_controller.dart';

/// Windows 桌面共用导航和概览工具栏。详情返回仍交给原分支导航器。
class DesktopToolbar extends StatefulWidget {
  const DesktopToolbar({
    super.key,
    required this.registry,
    required this.navigation,
    required this.current,
    required this.overview,
    required this.updates,
    this.announcements,
  });

  final AppRegistry registry;
  final AppNavigationController navigation;
  final int current;
  final bool overview;
  final UpdateController updates;
  final AnnouncementController? announcements;

  /// 为大字号保留足够的标题空间。
  static double heightOf(BuildContext context, {required bool overview}) {
    final scale = MediaQuery.textScalerOf(context);
    return math.max(60.0, scale.scale(19) * 1.5 + 18) +
        (overview ? math.max(64.0, scale.scale(21) * 1.5 + 20) : 0);
  }

  @override
  State<DesktopToolbar> createState() => _DesktopToolbarState();
}

class _DesktopToolbarState extends State<DesktopToolbar> {
  bool _refreshing = false;

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    try {
      final apps = widget.registry.apps;
      final batch = await SilentRefresh.runAll(
        'shell.desktop',
        {
          'weather': () => WeatherController.instance.refresh(force: true),
          for (final app in apps) 'home.${app.id}': ?app.onHomeRefresh,
          for (final app in apps) 'study.${app.id}': ?app.studyCard?.onRefresh,
        },
        labels: {
          'weather': '天气',
          for (final app in apps) 'home.${app.id}': app.label,
          for (final app in apps) 'study.${app.id}': app.label,
        },
      );
      if (mounted) {
        showRefreshBatch(context, batch, onRetry: _refresh);
      }
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Widget _tab(int index, String label) {
    final palette = AppPalette.of(context);
    final selected = (widget.current == 2 ? 2 : 0) == index;
    return Semantics(
      selected: selected,
      child: TextButton(
        style: TextButton.styleFrom(
          foregroundColor: selected ? palette.accent : palette.labelText,
          backgroundColor: selected
              ? palette.accent.withValues(alpha: 0.1)
              : null,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
        onPressed: () {
          if (selected && widget.navigation.hasDetails(widget.current)) {
            unawaited(widget.navigation.handleBack());
          } else {
            widget.navigation.showBranch(index);
          }
        },
        child: Text(label),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final navHeight = DesktopToolbar.heightOf(context, overview: false);
    return Column(
      children: [
        Container(
          height: navHeight,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: p.surface,
            border: Border(bottom: BorderSide(color: p.divider)),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: AppPaneLayout.desktopMaxWidth,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.asset(
                      'assets/images/app_icon.png',
                      width: 32,
                      height: 32,
                      cacheWidth: 96,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    kAppName,
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                      color: p.titleText,
                    ),
                  ),
                  const SizedBox(width: 28),
                  _tab(0, '概览'),
                  const SizedBox(width: 6),
                  _tab(2, '我的'),
                  const Spacer(),
                  IconButton(
                    tooltip: '刷新概览',
                    onPressed: _refreshing ? null : _refresh,
                    icon: _refreshing
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh_rounded),
                  ),
                  IconButton(
                    tooltip: dark ? '切换浅色' : '切换深色',
                    onPressed: () => AppThemeMode.instance.set(
                      dark ? ThemeMode.light : ThemeMode.dark,
                    ),
                    icon: Icon(
                      dark
                          ? Icons.light_mode_outlined
                          : Icons.dark_mode_outlined,
                      size: 21,
                    ),
                  ),
                  AnnouncementBell(
                    controller: widget.announcements,
                    updates: widget.updates,
                  ),
                ],
              ),
            ),
          ),
        ),
        if (widget.overview)
          Expanded(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: AppPaneLayout.desktopMaxWidth,
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Row(
                  children: [
                    Text(
                      '校园概览',
                      style: TextStyle(
                        fontSize: 21,
                        fontWeight: FontWeight.w700,
                        color: p.titleText,
                      ),
                    ),
                    const SizedBox(width: 14),
                    const _CampusDate(),
                    const SizedBox(width: 16),
                    const Expanded(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: WeatherHomeBanner(compact: true),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// 日期跟随课表的校园时间，在跨日和从后台恢复时同步更新。
class _CampusDate extends StatelessWidget {
  const _CampusDate();

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: TimetableController.instance.todayViewListenable,
    builder: (context, snapshot, _) {
      final date = snapshot.today;
      final weekday = '一二三四五六日'[date.weekday - 1];
      return Text(
        '${date.month} 月 ${date.day} 日  周$weekday',
        style: TextStyle(fontSize: 13, color: AppPalette.of(context).labelText),
      );
    },
  );
}
