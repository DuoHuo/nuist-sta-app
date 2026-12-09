import 'package:flutter/material.dart';

import '../../core/app_manifest.dart';
import '../../core/app_registry.dart';
import '../../core/pull_to_refresh.dart';
import '../../core/refresh/silent_refresh.dart';
import '../../mini_apps/registry.dart';
import '../deferred_while_hidden.dart';
import '../shell_bottom_bar.dart';

/// 按注册表排列学习卡片，并在下拉时并发刷新这些卡片。
/// 各卡自己负责启动及未绑定、加载、失败等状态的展示。
class StudyPage extends StatelessWidget {
  const StudyPage({super.key, this.registry});

  /// 可覆盖注册表；未指定时使用应用的全量注册信息。
  final AppRegistry? registry;

  static Future<void> _refreshAll(List<AppManifest> apps) =>
      SilentRefresh.runAll('shell.study', {
        for (final app in apps) app.id: ?app.studyCard?.onRefresh,
      });

  @override
  Widget build(BuildContext context) {
    final apps = (registry ?? appRegistry).studyApps;
    return Scaffold(
      bottomNavigationBar: ShellBottomBar.maybeForRootTab(context),
      appBar: AppBar(title: const Text('学习')),
      body: PullToRefresh(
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
