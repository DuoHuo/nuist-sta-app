import 'package:flutter/material.dart';

import '../../core/app_manifest.dart';
import '../../core/app_registry.dart';
import '../../core/colors.dart';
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
    final apps = all.studyApps;
    if (AppNavigationScope.desktopOf(context)) {
      const summary = {
        'academic',
        'scores',
        'innovation-credit',
        'labor-score',
      };
      final p = AppPalette.of(context);
      final bulletin = all.byId['bulletin']?.effectiveHomeCard;
      Widget card(AppManifest app) => DeferredWhileHidden(
        key: ValueKey(app.id),
        delay: Duration(milliseconds: 2000 + apps.indexOf(app) * 200),
        builder: app.studyCard!.builder,
      );
      return Scaffold(
        body: ListView(
          padding: const EdgeInsets.fromLTRB(0, 0, 24, 24),
          children: [
            for (final app in apps.where((a) => a.id == 'student-info'))
              card(app),
            if (apps.any((a) => summary.contains(a.id))) ...[
              const SizedBox(height: 14),
              Material(
                color: p.surface,
                clipBehavior: Clip.antiAlias,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(13),
                  side: BorderSide(color: p.divider),
                ),
                child: Column(
                  children: [
                    for (final app in apps.where((a) => summary.contains(a.id)))
                      card(app),
                  ],
                ),
              ),
            ],
            if (bulletin != null) ...[
              const SizedBox(height: 14),
              DeferredWhileHidden(
                delay: const Duration(milliseconds: 1200),
                builder: (context) =>
                    bulletin.builder(context, HomeCardSize.full),
              ),
            ],
            for (final app in apps)
              if (app.id != 'student-info' && !summary.contains(app.id)) ...[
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
  }
}
