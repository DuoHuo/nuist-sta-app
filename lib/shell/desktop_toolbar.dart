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
import 'windows/windows_board_controller.dart';

/// Windows 桌面共用导航和概览工具栏。
///
/// 无论窗口宽窄都保持桌面顶栏形态：双栏时展示「概览 / 我的」，窄单栏时平滑切换为
/// 「首页 / 学习 / 我的」，进入详情页时提供显式返回按钮。
class DesktopToolbar extends StatefulWidget {
  const DesktopToolbar({
    super.key,
    required this.registry,
    required this.navigation,
    required this.current,
    required this.wide,
    required this.overview,
    required this.updates,
    this.announcements,
  });

  final AppRegistry registry;
  final AppNavigationController navigation;
  final int current;
  final bool wide;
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
      final board = WindowsBoardScope.of(context);
      final slots = board
          ?.resolve(BoardCard.catalog(widget.registry, board.current))
          .slots;
      final visible = slots?.where(
        (slot) =>
            !slot.hidden &&
            (widget.overview || slot.right == (widget.current == 1)),
      );
      final includeHome =
          widget.overview ||
          widget.current == 0 ||
          visible?.any((slot) => slot.id.startsWith('home:')) == true;
      final includeStudy =
          widget.overview ||
          widget.current == 1 ||
          visible?.any(
                (slot) =>
                    slot.id.startsWith('study:') ||
                    slot.id == BoardCard.summaryId,
              ) ==
              true;
      final batch = await SilentRefresh.runAll(
        'shell.desktop',
        {
          if (includeHome)
            'weather': () => WeatherController.instance.refresh(force: true),
          if (includeHome)
            for (final app in apps)
              'home.${app.id}':
                  ?(app.effectiveHomeCard?.onRefresh ?? app.onHomeRefresh),
          if (includeStudy)
            for (final app in apps)
              'study.${app.id}': ?app.studyCard?.onRefresh,
        },
        labels: {
          if (includeHome) 'weather': '天气',
          if (includeHome)
            for (final app in apps) 'home.${app.id}': app.label,
          if (includeStudy)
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
    final selected = widget.wide
        ? (widget.current == 2 ? 2 : 0) == index
        : widget.current == index;
    return Semantics(
      selected: selected,
      child: TextButton(
        style: TextButton.styleFrom(
          foregroundColor: selected ? palette.accent : palette.labelText,
          backgroundColor: selected
              ? palette.accent.withValues(alpha: 0.1)
              : null,
          padding: EdgeInsets.symmetric(
            horizontal: widget.wide ? 12 : 10,
            vertical: 8,
          ),
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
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
    final hasDetail = widget.navigation.hasDetails(widget.current);
    final showRefresh = widget.overview || (!hasDetail && widget.current != 2);
    final board = WindowsBoardScope.of(context);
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
            child: LayoutBuilder(
              builder: (context, constraints) {
                final textScale =
                    (MediaQuery.textScalerOf(context).scale(14) / 14).clamp(
                      1.0,
                      double.infinity,
                    );
                final compactNav = constraints.maxWidth < 560 * textScale;
                final hideLogo = constraints.maxWidth < 400 * textScale;
                return Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: widget.wide ? 24 : 12,
                  ),
                  child: Row(
                    children: [
                      if (hasDetail) ...[
                        IconButton(
                          key: const Key('desktop_toolbar_back'),
                          tooltip: '返回',
                          onPressed: () =>
                              unawaited(widget.navigation.handleBack()),
                          icon: const Icon(Icons.arrow_back_rounded),
                        ),
                        const SizedBox(width: 4),
                      ],
                      if (!hideLogo)
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: Image.asset(
                            'assets/images/app_icon_mascot_color.png',
                            width: 32,
                            height: 32,
                            cacheWidth: 96,
                          ),
                        ),
                      if (!compactNav) ...[
                        const SizedBox(width: 10),
                        Text(
                          kAppName,
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w700,
                            color: p.titleText,
                          ),
                        ),
                      ],
                      SizedBox(width: widget.wide ? 28 : (hideLogo ? 4 : 10)),
                      Expanded(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (widget.wide) ...[
                                _tab(0, '概览'),
                                const SizedBox(width: 6),
                                _tab(2, '我的'),
                              ] else ...[
                                _tab(0, '首页'),
                                const SizedBox(width: 4),
                                _tab(1, '学习'),
                                const SizedBox(width: 4),
                                _tab(2, '我的'),
                              ],
                            ],
                          ),
                        ),
                      ),
                      if (board != null && showRefresh && !compactNav)
                        ListenableBuilder(
                          listenable: board,
                          builder: (context, _) => board.editing
                              ? const SizedBox.shrink()
                              : IconButton(
                                  tooltip: '整理卡片',
                                  icon: const Icon(
                                    Icons.tune_rounded,
                                    size: 20,
                                  ),
                                  onPressed: () => board.begin(widget.registry),
                                ),
                        ),
                      if (showRefresh)
                        IconButton(
                          key: const Key('desktop_toolbar_refresh'),
                          tooltip: widget.overview ? '刷新概览' : '刷新',
                          onPressed: _refreshing ? null : _refresh,
                          icon: _refreshing
                              ? const SizedBox.square(
                                  dimension: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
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
                );
              },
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
