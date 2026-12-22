import 'package:flutter/material.dart';

import '../../core/academic_mode.dart';
import '../../core/app_manifest.dart';
import '../../core/app_registry.dart';
import '../../core/colors.dart';
import '../../core/layout/study_card_density.dart';
import '../../core/navigation/app_navigation.dart';
import '../../core/pull_to_refresh.dart';
import '../../core/refresh/silent_refresh.dart';
import '../../mini_apps/registry.dart';
import '../deferred_while_hidden.dart';

/// 按注册表排列学习卡片，并在下拉时并发刷新这些卡片。
/// 各卡自己负责启动及未绑定、加载、失败等状态的展示。
class StudyPage extends StatelessWidget {
  const StudyPage({super.key, this.registry});

  /// 可覆盖注册表；未指定时使用应用的全量注册信息。
  final AppRegistry? registry;

  static Future<RefreshBatch> _refreshAll(List<AppManifest> apps) {
    return SilentRefresh.runAll(
      'shell.study',
      {for (final app in apps) app.id: ?app.studyCard?.onRefresh},
      labels: {for (final app in apps) app.id: app.label},
    );
  }

  @override
  Widget build(BuildContext context) {
    final all = registry ?? appRegistry;
    return ValueListenableBuilder<AcademicTrack>(
      valueListenable: AppAcademicTrack.instance,
      builder: (context, track, _) {
        final apps = all.studyAppsFor(track);
        if (AppNavigationScope.desktopChromeOf(context)) {
          final p = AppPalette.of(context);
          final wide = AppNavigationScope.wideOf(context);
          final headerApps = [
            for (final app in apps)
              if (app.studyCard!.group == StudyCardGroup.header) app,
          ];
          final summaryApps = [
            for (final app in apps)
              if (app.studyCard!.group == StudyCardGroup.academicSummary) app,
          ];
          final standardApps = [
            for (final app in apps)
              if (app.studyCard!.group == StudyCardGroup.standard) app,
          ];
          Widget card(AppManifest app) => DeferredWhileHidden(
            key: ValueKey(app.id),
            delay: Duration(milliseconds: 2000 + apps.indexOf(app) * 200),
            builder: app.studyCard!.builder,
          );
          return Scaffold(
            body: ListView(
              padding: EdgeInsets.fromLTRB(
                wide ? 0 : 24,
                wide ? 0 : 14,
                24,
                24,
              ),
              children: [
                if (headerApps.isNotEmpty)
                  StudyCardDensityScope(
                    compact: true,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final (index, app) in headerApps.indexed) ...[
                          if (index > 0) const SizedBox(height: 14),
                          card(app),
                        ],
                      ],
                    ),
                  ),
                if (summaryApps.isNotEmpty) ...[
                  if (headerApps.isNotEmpty) const SizedBox(height: 14),
                  Material(
                    color: p.surface,
                    clipBehavior: Clip.antiAlias,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(13),
                      side: BorderSide(color: p.divider),
                    ),
                    child: StudyCardDensityScope(
                      compact: true,
                      child: Column(
                        children: [for (final app in summaryApps) card(app)],
                      ),
                    ),
                  ),
                ],
                for (final (index, app) in standardApps.indexed) ...[
                  if (index > 0 ||
                      headerApps.isNotEmpty ||
                      summaryApps.isNotEmpty)
                    const SizedBox(height: 14),
                  card(app),
                ],
              ],
            ),
          );
        }
        return Scaffold(
          appBar: AppBar(title: const Text('学习')),
          body: PullToRefresh.batch(
            onRefresh: () => _refreshAll(apps),
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(
                16,
                8,
                16,
                16 + MediaQuery.paddingOf(context).bottom,
              ),
              children: [
                for (final (index, app) in apps.indexed) ...[
                  if (index > 0) const SizedBox(height: 12),
                  // 页签在后台预加载：卡片空闲时逐张构建并仅读本地缓存，进入可见态再按需远端刷新。
                  DeferredWhileHidden(
                    key: ValueKey(app.id),
                    delay: Duration(milliseconds: 2000 + index * 200),
                    builder: app.studyCard!.builder,
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}
