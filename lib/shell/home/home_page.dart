import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/navigation/app_navigation.dart';
import '../../core/app_info.dart';
import '../../core/app_manifest.dart';
import '../../core/app_registry.dart';
import '../../core/colors.dart';
import '../../core/layout/adaptive_card_grid.dart';
import '../../core/pull_to_refresh.dart';
import '../../core/refresh/silent_refresh.dart';
import '../../core/ui/miuix_dialog.dart';
import '../../core/weather/weather_alert_banner.dart';
import '../../core/weather/weather_controller.dart';
import '../../core/weather/weather_home_banner.dart';
import '../../mini_apps/registry.dart';
import '../announcement/announcement_overlay.dart';
import '../announcement/announcement_controller.dart';
import '../deferred_while_hidden.dart';
import '../update/update_controller.dart';
import 'app_grid_item.dart';

/// 首页：小程序信息卡片（[AppManifest.homeCard]）+ 启动宫格，数据源都是
/// 全量注册表 [appRegistry]。
class HomePage extends StatelessWidget {
  const HomePage({
    super.key,
    this.updates,
    this.announcements,
    this.registry,
    this.weather,
  });

  /// 测试和宿主可注入同一更新控制器；默认使用应用单例。
  final UpdateController? updates;
  final AnnouncementController? announcements;
  final AppRegistry? registry;
  final WeatherController? weather;

  /// 天气与首页卡片并行刷新，所有来源结束后再反馈一次。
  Future<RefreshBatch> _refreshAll() {
    final apps = (registry ?? appRegistry).apps;
    return SilentRefresh.runAll(
      'shell.home',
      {
        'weather': () =>
            (weather ?? WeatherController.instance).refresh(force: true),
        for (final app in apps) app.id: ?app.onHomeRefresh,
      },
      labels: {'weather': '天气', for (final app in apps) app.id: app.label},
    );
  }

  /// 构造单个首页宫格入口。
  Widget _buildGridItem(BuildContext context, AppManifest app) => AppGridItem(
    app: app,
    // 必须 push 而非 go：go 会把小程序页替换成栈底，
    // 导致顶栏无返回按钮、系统返回键也退不回宫格。
    onTap: () => _openApp(context, app),
  );

  /// 进入小程序；声明了 [AppManifest.entryNotice] 时先弹确认，点「继续」才进入。
  Future<void> _openApp(BuildContext context, AppManifest app) async {
    if (app.entryNotice case final notice?) {
      final shouldShow = await notice.shouldShow?.call() ?? true;
      if (!context.mounted) return;
      if (shouldShow) {
        final proceed = await showMiuixConfirmDialog(
          context,
          title: notice.title,
          message: notice.message,
          confirmLabel: '继续',
          // 首页在页签的子 Navigator 里，底栏在它外面；挂到根 Navigator 才能盖住底栏。
          useRootNavigator: true,
        );
        if (!proceed || !context.mounted) return;
      }
    }
    AppNavigation.push(context, '/apps/${app.id}');
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final apps = registry ?? appRegistry;
    final homeCardApps = [
      for (final app in apps.apps)
        if (app.homeCard != null) app,
    ];
    final updateController = updates ?? UpdateController.instance;
    final weatherController = weather ?? WeatherController.instance;
    final wide = AppNavigationScope.maybeOf(context)?.wide ?? false;
    final desktop = AppNavigationScope.desktopOf(context);
    return Scaffold(
      appBar: desktop
          ? null
          : AppBar(
              title: const Text(kAppName),
              actions: [
                if (!wide)
                  AnnouncementBell(
                    updates: updateController,
                    controller: announcements,
                  ),
              ],
            ),
      body: ListenableBuilder(
        listenable: weatherController,
        builder: (context, child) => AnnouncementOverlay(
          controller: announcements,
          updates: updateController,
          priorityBanner: weatherController.topBannerAlert == null
              ? null
              : WeatherAlertBanner(controller: weatherController),
          child: child!,
        ),
        child: desktop
            ? _desktopHome(context, apps, homeCardApps)
            : PullToRefresh.batch(
                onRefresh: _refreshAll,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(
                    16,
                    8,
                    16,
                    16 + MediaQuery.paddingOf(context).bottom,
                  ),
                  children: [
                    WeatherHomeBanner(controller: weather),
                    for (final (index, app) in homeCardApps.indexed) ...[
                      // 小组件直达课表时首页在下层：卡片稍后逐张构建，不与课表首屏抢帧。
                      DeferredWhileHidden(
                        key: ValueKey(app.id),
                        delay: Duration(milliseconds: 1200 + index * 150),
                        builder: app.homeCard!,
                      ),
                      // 设计师 10/20：首页卡片间距 12→8。
                      const SizedBox(height: 8),
                    ],
                    Container(
                      padding: const EdgeInsets.symmetric(
                        vertical: 18,
                        horizontal: 14,
                      ),
                      decoration: BoxDecoration(
                        color: palette.surface,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final labelSize = MediaQuery.textScalerOf(context)
                              .scale(12);
                          final columns =
                              (constraints.maxWidth /
                                      math.max(46, labelSize * 3))
                                  .floor()
                                  .clamp(1, 4);
                          final gridApps = apps.homeGridApps;
                          final rowHeight = 46 + 7 + labelSize * 2.5 + 8;
                          final rowCount =
                              (gridApps.length + columns - 1) ~/ columns;
                          return Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (var row = 0; row < rowCount; row++) ...[
                                if (row > 0) const SizedBox(height: 14),
                                SizedBox(
                                  height: rowHeight,
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      for (var col = 0; col < columns; col++)
                                        if (row * columns + col <
                                            gridApps.length)
                                          Expanded(
                                            child: _buildGridItem(
                                              context,
                                              gridApps[row * columns + col],
                                            ),
                                          )
                                        else
                                          const Spacer(),
                                    ],
                                  ),
                                ),
                              ],
                            ],
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _desktopHome(
    BuildContext context,
    AppRegistry apps,
    List<AppManifest> cards,
  ) {
    final palette = AppPalette.of(context);
    const priority = [
      'free-classroom',
      'library',
      'electricity',
      'campus-map',
      'timetable',
      'exam-schedule',
      'sunshine-run',
      'bulletin',
    ];
    final services = {for (final app in apps.homeGridApps) app.id: app};
    final ordered = [
      for (final id in priority) ?services.remove(id),
      ...services.values,
    ];
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 0, 0, 24),
      children: [
        for (final app in cards.where((app) => app.id == 'timetable'))
          DeferredWhileHidden(
            key: ValueKey(app.id),
            delay: const Duration(milliseconds: 1200),
            builder: app.homeCard!,
          ),
        if (ordered.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: Material(
              color: palette.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(13),
                side: BorderSide(color: palette.divider),
              ),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '校园服务',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: palette.titleText,
                      ),
                    ),
                    const SizedBox(height: 12),
                    AdaptiveCardGrid(
                      maxColumns: 4,
                      minItemWidth:
                          56 + MediaQuery.textScalerOf(context).scale(65),
                      spacing: 4,
                      runSpacing: 5,
                      children: [
                        for (final app in ordered) _buildGridItem(context, app),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        // 订阅公告放在学习栏，保留电费、近期考试和后续注册的首页卡片。
        for (final (i, app) in cards.indexed)
          if (app.id != 'timetable' && app.id != 'bulletin')
            Padding(
              key: ValueKey(app.id),
              padding: const EdgeInsets.only(top: 14),
              child: DeferredWhileHidden(
                delay: Duration(milliseconds: 1200 + i * 150),
                builder: app.homeCard!,
              ),
            ),
      ],
    );
  }
}
