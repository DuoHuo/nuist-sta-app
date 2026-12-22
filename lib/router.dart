import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'core/app_manifest.dart';
import 'core/app_registry.dart';
import 'core/debug/debug_environment.dart';
import 'core/home/home_card_layout_store.dart';
import 'core/navigation/app_navigation.dart';
import 'core/navigation/app_page.dart';
import 'core/platform_capabilities.dart';
import 'mini_apps/campus_map/campus_place_detail_page.dart';
import 'mini_apps/registry.dart';
import 'mini_apps/timetable/timetable_exam_settings_page.dart';
import 'mini_apps/timetable/timetable_launch.dart';
import 'mini_apps/web/mini_web_view_page.dart';
import 'shell/announcement/announcement_controller.dart';
import 'shell/announcement/announcement_overlay.dart';
import 'shell/home/home_page.dart';
import 'shell/privacy/privacy_policy_page.dart';
import 'shell/profile/about/about_page.dart';
import 'shell/profile/about/licenses_page.dart';
import 'shell/profile/portal_bind/portal_bind_page.dart';
import 'shell/profile/portal_bind/portal_export_page.dart';
import 'shell/profile/portal_bind/portal_import_page.dart';
import 'shell/profile/portal_bind/portal_scan_page.dart';
import 'shell/profile/portal_bind/portal_status_page.dart';
import 'shell/profile/profile_page.dart';
import 'shell/profile/settings/app_icon_page.dart';
import 'shell/profile/settings/debug_environment_page.dart';
import 'shell/profile/settings/settings_page.dart';
import 'shell/root_page.dart';
import 'shell/study/study_page.dart';
import 'shell/update/update_controller.dart';
import 'shell/windows/home_page.dart';
import 'shell/windows/profile_page.dart';
import 'shell/windows/windows_board.dart';

export 'mini_apps/timetable/timetable_launch.dart';

/// 创建一次固定的三分支路由树；宽窄变化仅由壳改变导航器的布局。
///
/// AppNavigation 将公开详情路径放入所属分支；无来源深链进入首页分支。
/// 所有分支复用同一份详情构建逻辑，保留 [AppManifest.entry]、查询参数和 extra。
GoRouter buildRouter({
  UpdateController? updateController,
  AnnouncementController? announcementController,
  AppNavigationController? navigation,
  AppRegistry? registry,
  bool ignorePlatformInitialRoute = false,
}) {
  final panes = navigation ?? AppNavigationController();
  final apps = registry ?? appRegistry;
  final windows = PlatformCapabilities.isDesktop;
  List<GoRoute> details(String prefix, {bool public = false}) => _detailRoutes(
    prefix: prefix,
    public: public,
    navigation: panes,
    registry: apps,
    updateController: updateController,
  );
  final router = GoRouter(
    initialLocation: ignorePlatformInitialRoute ? '/' : null,
    overridePlatformDefaultLocation: ignorePlatformInitialRoute,
    navigatorKey: panes.rootNavigatorKey,
    observers: [panes.rootObserver],
    redirect: (_, state) =>
        state.uri.path == '/today' &&
            state.uri.queryParameters['focus'] == 'tomorrow'
        ? '/'
        : null,
    errorBuilder: (context, _) => const _RouteNotFoundPage(),
    routes: [
      StatefulShellRoute(
        notifyRootObserver: false,
        navigatorContainerBuilder: (context, navigationShell, children) =>
            windows
            ? WindowsRootPage(
                registry: apps,
                navigationShell: navigationShell,
                navigation: panes,
                updates: updateController,
                announcements: announcementController,
                children: children,
              )
            : RootPage(
                navigationShell: navigationShell,
                navigation: panes,
                updates: updateController,
                announcements: announcementController,
                children: children,
              ),
        pageBuilder: (context, state, navigationShell) => AppPage<void>(
          key: state.pageKey,
          navigation: panes,
          isShellRoot: true,
          child: Builder(
            builder: (context) => AnnouncementRouteScope(
              isCurrent: ModalRoute.isCurrentOf(context) ?? true,
              child: navigationShell,
            ),
          ),
        ),
        branches: [
          StatefulShellBranch(
            navigatorKey: panes.branchNavigatorKeys[0],
            observers: [panes.branchObservers[0]],
            preload: true,
            routes: [
              GoRoute(
                path: '/',
                pageBuilder: (_, state) => AppPage<void>(
                  key: state.pageKey,
                  navigation: panes,
                  child: windows
                      ? WindowsHomePage(
                          registry: apps,
                          updates: updateController,
                          announcements: announcementController,
                        )
                      : AppBranchRootPage(
                          child: HomePage(
                            updates: updateController,
                            announcements: announcementController,
                            registry: apps,
                          ),
                        ),
                ),
                routes: details('home/'),
              ),
            ],
          ),
          StatefulShellBranch(
            navigatorKey: panes.branchNavigatorKeys[1],
            observers: [panes.branchObservers[1]],
            preload: true,
            routes: [
              GoRoute(
                path: '/study',
                pageBuilder: (_, state) => AppPage<void>(
                  key: state.pageKey,
                  navigation: panes,
                  child: windows
                      ? Scaffold(
                          body: WindowsBoardPane(
                            registry: apps,
                            store: HomeCardLayoutStore.windows,
                            right: true,
                          ),
                        )
                      : AppBranchRootPage(child: StudyPage(registry: apps)),
                ),
                routes: details(''),
              ),
            ],
          ),
          StatefulShellBranch(
            navigatorKey: panes.branchNavigatorKeys[2],
            observers: [panes.branchObservers[2]],
            routes: [
              GoRoute(
                path: '/profile',
                pageBuilder: (_, state) => AppPage<void>(
                  key: state.pageKey,
                  navigation: panes,
                  child: windows
                      ? WindowsProfilePage(registry: apps)
                      : const AppBranchRootPage(child: ProfilePage()),
                ),
                routes: details(''),
              ),
            ],
          ),
        ],
      ),
      // 保留原公开路径；深链和没有面板 scope 的入口统一落在首页栈。
      ...details('/', public: true),
    ],
  );
  panes.attach(router);
  return router;
}

List<GoRoute> _detailRoutes({
  required String prefix,
  required bool public,
  required AppNavigationController navigation,
  required AppRegistry registry,
  UpdateController? updateController,
}) {
  final windows = PlatformCapabilities.isDesktop;
  AppPage<void> page(GoRouterState state, Widget child) =>
      AppPage<void>(key: state.pageKey, navigation: navigation, child: child);
  String? redirect(BuildContext context, GoRouterState state) =>
      public ? AppNavigation.locationInBranch(state.uri.toString(), 0) : null;
  return [
    GoRoute(
      path: '${prefix}apps/:appId',
      redirect: redirect,
      pageBuilder: (context, state) {
        final id = state.pathParameters['appId']!;
        final manifest = registry.byId[id];
        if (manifest == null) {
          return page(state, _MiniAppNotFoundPage(appId: id));
        }
        if (DebugEnvironment.enabled && id == 'campus-map') {
          return page(state, _RealServiceNotice(manifest.label));
        }
        final launchExtra = state.extra;
        final child = manifest.isWeb
            ? windows
                  ? WindowsMiniWebViewPage(manifest: manifest)
                  : MiniWebViewPage(manifest: manifest)
            : Builder(builder: manifest.pageBuilder(windows: windows)!);
        return AppPage<void>(
          key: state.pageKey,
          navigation: navigation,
          directLaunch:
              id == 'timetable' && isTimetableDirectLaunch(launchExtra),
          child: child,
        );
      },
      routes: [
        GoRoute(
          path: 'settings',
          pageBuilder: (_, state) => page(
            state,
            state.pathParameters['appId'] == 'exam-schedule'
                ? windows
                      ? const WindowsTimetableExamSettingsPage()
                      : const TimetableExamSettingsPage()
                : const _RouteNotFoundPage(),
          ),
        ),
      ],
    ),
    GoRoute(
      path: '${prefix}place/:placeId',
      redirect: redirect,
      pageBuilder: (_, state) => page(
        state,
        DebugEnvironment.enabled
            ? const _RealServiceNotice('校园地图')
            : windows
            ? WindowsCampusPlaceDetailPage(
                placeId: state.pathParameters['placeId']!,
              )
            : CampusPlaceDetailPage(placeId: state.pathParameters['placeId']!),
      ),
    ),
    GoRoute(
      path: '${prefix}portal-bind',
      redirect: redirect,
      pageBuilder: (_, state) => page(
        state,
        windows ? const WindowsPortalStatusPage() : const PortalStatusPage(),
      ),
      routes: [
        GoRoute(
          path: 'register',
          pageBuilder: (_, state) => page(
            state,
            windows ? const WindowsPortalBindPage() : const PortalBindPage(),
          ),
        ),
        GoRoute(
          path: 'export',
          pageBuilder: (_, state) => page(
            state,
            windows
                ? const WindowsPortalExportPage()
                : const PortalExportPage(),
          ),
        ),
        GoRoute(
          path: 'import',
          pageBuilder: (_, state) => page(
            state,
            windows
                ? const WindowsPortalImportPage()
                : const PortalImportPage(),
          ),
          routes: [
            GoRoute(
              path: 'scan',
              pageBuilder: (_, state) => page(
                state,
                PlatformCapabilities.cameraScan
                    ? const PortalScanPage()
                    : const MobileOnlyPage('扫描二维码'),
              ),
            ),
          ],
        ),
      ],
    ),
    GoRoute(
      path: '${prefix}about',
      redirect: redirect,
      pageBuilder: (_, state) => page(
        state,
        windows
            ? WindowsAboutPage(updates: updateController)
            : AboutPage(updates: updateController),
      ),
    ),
    GoRoute(
      path: '${prefix}privacy',
      redirect: redirect,
      pageBuilder: (_, state) => page(
        state,
        windows ? const WindowsPrivacyPolicyPage() : const PrivacyPolicyPage(),
      ),
    ),
    GoRoute(
      path: '${prefix}licenses',
      redirect: redirect,
      pageBuilder: (_, state) => page(
        state,
        windows ? const WindowsLicensesPage() : const LicensesPage(),
      ),
    ),
    GoRoute(
      path: '${prefix}settings',
      redirect: redirect,
      pageBuilder: (_, state) => page(
        state,
        windows ? const WindowsSettingsPage() : const SettingsPage(),
      ),
      routes: [
        if (kDebugMode)
          GoRoute(
            path: 'debug',
            pageBuilder: (_, state) => page(
              state,
              windows
                  ? const WindowsDebugEnvironmentPage()
                  : const DebugEnvironmentPage(),
            ),
          ),
        if (!windows)
          GoRoute(
            path: 'app-icon',
            pageBuilder: (_, state) => page(state, const AppIconPage()),
          ),
      ],
    ),
  ];
}

/// 地图不提供模拟数据，避免从模拟会话使用真实网络和登录状态。
class _RealServiceNotice extends StatelessWidget {
  const _RealServiceNotice(this.label);
  final String label;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(label)),
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('$label仅在真实环境可用。'),
            TextButton(
              onPressed: () => AppNavigation.push(context, '/settings/debug'),
              child: const Text('调试环境'),
            ),
          ],
        ),
      ),
    ),
  );
}

/// 访问了注册表中不存在的小程序 id 时的兜底页。
class _MiniAppNotFoundPage extends StatelessWidget {
  const _MiniAppNotFoundPage({required this.appId});

  final String appId;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('小程序')),
      body: Center(child: Text('小程序「$appId」不存在或已下线')),
    );
  }
}

/// 未知路由兜底页，避免展示 GoRouter 原始报错页。
class _RouteNotFoundPage extends StatelessWidget {
  const _RouteNotFoundPage();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('页面不存在')),
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('页面不存在或已失效'),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => context.go('/'),
              child: const Text('返回首页'),
            ),
          ],
        ),
      ),
    );
  }
}
