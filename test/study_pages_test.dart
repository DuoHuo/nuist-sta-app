import 'dart:async';

import 'package:dio/dio.dart' show HttpClientAdapter;
import 'package:nuist_sta_app/core/debug/debug_server_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nuist_sta_app/core/app_manifest.dart';
import 'package:nuist_sta_app/core/app_registry.dart';
import 'package:nuist_sta_app/core/app_select.dart';
import 'package:nuist_sta_app/core/auth/portal_exceptions.dart';
import 'package:nuist_sta_app/core/debug/debug_environment.dart';
import 'package:nuist_sta_app/core/navigation/app_navigation.dart';
import 'package:nuist_sta_app/core/refresh/silent_refresh.dart';
import 'package:nuist_sta_app/core/theme.dart';
import 'package:nuist_sta_app/shell/study/study_page.dart';
import 'package:nuist_sta_app/mini_apps/academic/academic_controller.dart';
import 'package:nuist_sta_app/mini_apps/academic/academic_models.dart';
import 'package:nuist_sta_app/mini_apps/academic/academic_summary_card.dart';
import 'package:nuist_sta_app/mini_apps/free_classroom/free_classroom_controller.dart';
import 'package:nuist_sta_app/mini_apps/free_classroom/free_classroom_models.dart';
import 'package:nuist_sta_app/mini_apps/free_classroom/free_classroom_page.dart';
import 'package:nuist_sta_app/mini_apps/free_classroom/free_classroom_sheets.dart';
import 'package:nuist_sta_app/mini_apps/innovation_credit/innovation_credit_card.dart';
import 'package:nuist_sta_app/mini_apps/innovation_credit/innovation_credit_controller.dart';
import 'package:nuist_sta_app/mini_apps/innovation_credit/innovation_credit_models.dart';
import 'package:nuist_sta_app/mini_apps/innovation_credit/innovation_credit_page.dart';
import 'package:nuist_sta_app/mini_apps/labor_score/labor_score_card.dart';
import 'package:nuist_sta_app/mini_apps/labor_score/labor_score_controller.dart';
import 'package:nuist_sta_app/mini_apps/labor_score/labor_score_models.dart';
import 'package:nuist_sta_app/mini_apps/score/score_card.dart';
import 'package:nuist_sta_app/mini_apps/score/score_controller.dart';
import 'package:nuist_sta_app/mini_apps/score/score_models.dart';
import 'package:nuist_sta_app/mini_apps/score/score_page.dart';
import 'package:nuist_sta_app/mini_apps/student_info/student_info_card.dart';
import 'package:nuist_sta_app/mini_apps/student_info/student_info_controller.dart';
import 'package:nuist_sta_app/mini_apps/student_info/student_info_models.dart';
import 'package:nuist_sta_app/mini_apps/pu/pu_api.dart';
import 'package:nuist_sta_app/mini_apps/pu/pu_card.dart';
import 'package:nuist_sta_app/mini_apps/pu/pu_controller.dart';
import 'package:nuist_sta_app/mini_apps/pu/pu_models.dart';
import 'package:nuist_sta_app/mini_apps/pu/pu_hours_page.dart';
import 'package:nuist_sta_app/mini_apps/pu/pu_page.dart';
import 'package:nuist_sta_app/router.dart';
import 'package:nuist_sta_app/shell/announcement/announcement_api.dart';
import 'package:nuist_sta_app/shell/announcement/announcement_controller.dart';
import 'package:nuist_sta_app/shell/deferred_while_hidden.dart';

void main() {
  setUpAll(() async {
    await PuController.instance.ensureStarted();
  });

  testWidgets('学习页下拉等待错峰完成的卡片，只展示一次批次反馈', (tester) async {
    final gate = Completer<void>();
    var calls = 0;
    final registry = AppRegistry([
      for (final id in ['first', 'last'])
        AppManifest.cardOnly(
          id: id,
          label: id,
          studyCard: StudyCardContribution(
            order: 1,
            builder: (_) => Text(id),
            onRefresh: () => SilentRefresh.run(
              'test.study',
              userInitiated: true,
              action: () async {
                calls++;
                if (id == 'last') await gate.future;
              },
            ),
          ),
        ),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        theme: appLightTheme(),
        home: StudyPage(registry: registry),
      ),
    );
    await tester.drag(find.byType(ListView), const Offset(0, 300));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(calls, 2);
    expect(find.text('已更新'), findsNothing);
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('已更新'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('已更新'), findsNothing);
  });

  testWidgets('学习页部分失败时单项点名、多项只报数量，全部失败可整页重试', (tester) async {
    final failures = {'第二课堂 PU'};
    var requests = 0;
    final registry = AppRegistry([
      for (final label in ['学业概览', '成绩查询', '第二课堂 PU'])
        AppManifest.cardOnly(
          id: label,
          label: label,
          studyCard: StudyCardContribution(
            order: 1,
            builder: (_) => Text(label),
            onRefresh: () async {
              requests++;
              if (failures.contains(label)) SilentRefresh.failCurrent();
            },
          ),
        ),
    ]);
    await tester.pumpWidget(
      MaterialApp(
        theme: appLightTheme(),
        home: StudyPage(registry: registry),
      ),
    );
    await tester.drag(find.byType(ListView), const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(find.text('第二课堂 PU 更新失败'), findsOneWidget);
    expect(find.textContaining('已更新'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    failures.add('成绩查询');
    await tester.drag(find.byType(ListView), const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(find.text('有 2 项数据更新失败'), findsOneWidget);
    expect(find.text('查看详情'), findsNothing);
    expect(find.text('重试'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();

    failures.add('学业概览');
    await tester.drag(find.byType(ListView), const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(find.text('更新失败，请稍后再试'), findsOneWidget);
    failures.clear();
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(requests, 12);
    expect(find.text('已更新'), findsOneWidget);
  });

  testWidgets('PU 桌面活动在窗口缩窄后仍可查看完整时间和地点', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1600, 850);
    addTearDown(tester.view.reset);
    DebugEnvironment.configureForTesting(
      const DebugSettings(sources: {DebugModule.pu: DebugMode.server}),
      client: DebugServerClient.forTesting(HttpClientAdapter()..close()),
    );
    addTearDown(DebugEnvironment.resetForTesting);
    final controller = PuController.instance;
    final previousGroups = controller.groups;
    final navigation = AppNavigationController();
    addTearDown(() {
      controller.session.value = null;
      controller.groups = previousGroups;
      navigation.dispose();
    });
    controller.session.value = const PuSession('test-token', '223825283317760');
    const title = '面向全校同学的校园志愿服务培训与社团交流分享活动';
    controller.groups = {
      PuActivityStatus.pending: [
        PuActivity.fromJson({
          'name': title,
          'categoryName': '志愿服务',
          'credit': 2,
          'address': '测试讲堂',
          'startTime': '2026-03-01 13:30:00',
          'endTime': '2026-03-01 14:30:00',
        }),
      ],
    };
    await tester.pumpWidget(
      MaterialApp(
        theme: appDarkTheme(),
        home: AppNavigationScope(
          navigation: navigation,
          branch: 0,
          visible: true,
          wide: true,
          desktopChrome: true,
          child: const WindowsPuPage(),
        ),
      ),
    );
    await tester.runAsync(() => controller.ensureStarted());
    await tester.pumpAndSettle();
    expect(find.text('2026-03-01 13:30 ～ 14:30'), findsOneWidget);
    tester.view.physicalSize = const Size(1060, 800);
    await tester.pumpAndSettle();
    await tester.tap(find.text(title));
    await tester.pumpAndSettle();
    expect(
      find.text('2026-03-01 13:30:00 ～ 2026-03-01 14:30:00'),
      findsOneWidget,
    );
    expect(find.text('活动地点'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('学习页 PU 大卡片窄屏显示学时并可整卡进入明细', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 800);
    addTearDown(tester.view.reset);
    DebugEnvironment.configureForTesting(
      const DebugSettings(sources: {DebugModule.pu: DebugMode.server}),
      client: DebugServerClient.forTesting(HttpClientAdapter()..close()),
    );
    addTearDown(DebugEnvironment.resetForTesting);
    final controller = PuController.instance;
    controller.session.value = const PuSession('test-token', '223825283317760');
    controller.hours.value = PuHours.fromJson({
      'totalCredit': 6,
      'activityCredit': 4,
      'applyCredit': 2,
    });
    addTearDown(() {
      controller.session.value = null;
      controller.hours.value = null;
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: appLightTheme(),
        home: const Scaffold(
          body: Padding(padding: EdgeInsets.all(16), child: PuStudyCard()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('6'), findsOneWidget);
    expect(find.text('4'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    await tester.tap(find.text('总学时'));
    await tester.pumpAndSettle();
    expect(find.byType(PuHoursPage), findsOneWidget);
    expect(find.text('PU 学时明细'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('PU 学时明细刷新保留内容、合并请求，失败后可再次刷新', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    var count = 0;
    Completer<void>? gate;
    var fail = false;
    final api = PuApi(
      (uri) async {
        if (uri.path.endsWith('/index')) {
          count++;
          await gate?.future;
          if (fail) throw StateError('查询失败');
          return {
            'code': 0,
            'data': {
              'totalCredit': count * 3,
              'activityCredit': count * 3,
              'applyCredit': 0,
            },
          };
        }
        return {
          'code': 0,
          'data': {'list': <Object>[]},
        };
      },
      (uri, body) async => {
        'code': 0,
        'data': {
          'list': [
            {'id': 7, 'name': '示例活动', 'credit': 3, 'finishStatus': '已完结发分'},
          ],
          'pageInfo': {'total': 1},
        },
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: appLightTheme(),
        home: PuHoursPage(
          session: const PuSession('test-token', '223825283317760'),
          api: api,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(count, 1);
    expect(find.text('示例活动'), findsOneWidget);
    await tester.tap(find.text('示例活动'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsNothing);
    expect(find.text('示例活动'), findsOneWidget);
    gate = Completer<void>();
    fail = true;
    await tester.tap(find.byTooltip('刷新学时明细'));
    await tester.pump();
    expect(find.text('示例活动'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 300));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(count, 2);
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.text('刷新失败，请稍后再试'), findsOneWidget);
    expect(find.text('示例活动'), findsOneWidget);
    gate = null;
    fail = false;
    await tester.tap(find.byTooltip('刷新学时明细'));
    await tester.pumpAndSettle();
    expect(count, 3);
    expect(find.text('刷新失败，请稍后再试'), findsNothing);
    expect(find.text('9'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('PU 学时明细首屏失败可重试并切换实践明细', (tester) async {
    var fail = true;
    final api = PuApi(
      (uri) async {
        if (fail) throw StateError('查询失败');
        if (uri.path.endsWith('/index')) {
          return {
            'code': 0,
            'data': {'totalCredit': 0},
          };
        }
        return {
          'code': 0,
          'data': {'list': <Object>[]},
        };
      },
      (uri, body) async => {
        'code': 0,
        'data': {
          'list': <Object>[],
          'pageInfo': {'total': 0},
        },
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: appDarkTheme(),
        home: PuHoursPage(
          session: const PuSession('test-token', '223825283317760'),
          api: api,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('暂无学时数据'), findsOneWidget);
    fail = false;
    await tester.tap(find.text('暂无学时数据'));
    await tester.pumpAndSettle();
    expect(find.text('暂无已获学时的活动'), findsOneWidget);
    await tester.tap(find.text('活动学时').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('实践学时').last);
    await tester.pumpAndSettle();
    expect(find.text('暂无已获实践学时明细'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('PU 实践分类窄屏可展开、重试并复用明细请求', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 800);
    addTearDown(tester.view.reset);
    var recordRequests = 0;
    var fail = true;
    final recordResponse = Completer<void>();
    final api = PuApi(
      (uri) async => {
        'code': 0,
        'data': uri.path.endsWith('/index')
            ? {'totalCredit': 6, 'activityCredit': 4, 'applyCredit': 2}
            : {
                'list': [
                  {
                    'name': '实践分类',
                    'credit': 2,
                    'children': [
                      {
                        'name': '实践子分类',
                        'credit': 2,
                        'ids': [7],
                      },
                    ],
                  },
                ],
              },
      },
      (uri, body) async {
        if (uri.path.endsWith('/applyList')) {
          recordRequests++;
          await recordResponse.future;
          if (fail) throw StateError('查询失败');
          return {
            'code': 0,
            'data': {
              'list': [
                {
                  'name': '示例实践记录',
                  'credit': 2,
                  'auditTime': '2026-12-01 10:30:00',
                },
              ],
              'pageInfo': {'total': 1},
            },
          };
        }
        return {
          'code': 0,
          'data': {
            'list': [
              {'id': 7, 'name': '示例活动', 'credit': 4, 'finishStatus': '已完结发分'},
            ],
            'pageInfo': {'total': 1},
          },
        };
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: appDarkTheme(),
        home: PuHoursPage(
          session: const PuSession('test-token', '223825283317760'),
          api: api,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('活动学时').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('实践学时').last);
    await tester.pumpAndSettle();
    expect(find.text('示例活动'), findsNothing);
    expect(recordRequests, 0);
    await tester.tap(find.text('实践分类'));
    await tester.pumpAndSettle();
    expect(recordRequests, 0);
    await tester.tap(find.text('实践子分类'));
    await tester.pump();
    recordResponse.complete();
    await tester.pumpAndSettle();
    expect(recordRequests, 1);
    expect(find.text('获取失败，点击重试'), findsOneWidget);
    fail = false;
    await tester.tap(find.text('获取失败，点击重试'));
    await tester.pumpAndSettle();
    expect(recordRequests, 2);
    expect(find.text('示例实践记录'), findsOneWidget);
    expect(find.text('审核时间　2026-12-01 10:30:00'), findsOneWidget);
    await tester.tap(find.text('实践子分类'));
    await tester.pumpAndSettle();
    expect(find.text('示例实践记录'), findsNothing);
    await tester.tap(find.text('实践子分类'));
    await tester.pumpAndSettle();
    expect(find.text('示例实践记录'), findsOneWidget);
    expect(recordRequests, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('PU 活动与实践明细按标题自然高度布局，在常规屏、窄屏与大字号下无溢出', (tester) async {
    const singleActivity = '单行活动';
    const singleActivityTime = '2026-10-01 09:00:00';
    const doubleActivity = '第二课堂创新创业与社会实践综合素养提升专题系列培训课程活动';
    const doubleActivityTime = '2026-10-02 14:30:00';
    const anchorActivity = '锚点活动';
    const anchorActivityTime = '2026-10-03 16:00:00';
    const timelessActivity = '无时活动';

    const singlePractice = '单行实践';
    const singlePracticeTime = '2026-12-01 10:30:00';
    const doublePractice = '全国大学生暑期三下乡社会实践优秀团队成果汇报总结展示评比活动';
    const doublePracticeTime = '2026-12-02 15:45:00';
    const anchorPractice = '锚点实践';
    const anchorPracticeTime = '2026-12-03 18:00:00';
    const timelessPractice = '无时实践';

    PuApi buildApi() => PuApi(
      (uri) async => {
        'code': 0,
        'data': uri.path.endsWith('/index')
            ? {'totalCredit': 14, 'activityCredit': 8, 'applyCredit': 6}
            : {
                'list': [
                  {
                    'name': '实践分类',
                    'credit': 6,
                    'children': [
                      {
                        'name': '实践子分类',
                        'credit': 6,
                        'ids': [7],
                      },
                    ],
                  },
                ],
              },
      },
      (uri, body) async {
        if (uri.path.endsWith('/applyList')) {
          return {
            'code': 0,
            'data': {
              'list': [
                {
                  'name': singlePractice,
                  'credit': 1.5,
                  'auditTime': singlePracticeTime,
                },
                {
                  'name': doublePractice,
                  'credit': 2,
                  'auditTime': doublePracticeTime,
                },
                {
                  'name': anchorPractice,
                  'credit': 1.5,
                  'auditTime': anchorPracticeTime,
                },
                {'name': timelessPractice, 'credit': 1},
              ],
              'pageInfo': {'total': 1},
            },
          };
        }
        return {
          'code': 0,
          'data': {
            'list': [
              {
                'id': 1,
                'name': singleActivity,
                'credit': 2,
                'startTime': singleActivityTime,
                'finishStatus': '已完结发分',
              },
              {
                'id': 2,
                'name': doubleActivity,
                'credit': 2,
                'startTime': doubleActivityTime,
                'finishStatus': '已完结发分',
              },
              {
                'id': 3,
                'name': anchorActivity,
                'credit': 2,
                'startTime': anchorActivityTime,
                'finishStatus': '已完结发分',
              },
              {
                'id': 4,
                'name': timelessActivity,
                'credit': 2,
                'finishStatus': '已完结发分',
              },
            ],
            'pageInfo': {'total': 1},
          },
        };
      },
    );

    Future<void> verifyViewport({
      required Size size,
      TextScaler textScaler = TextScaler.noScaling,
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        MaterialApp(
          theme: appLightTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: textScaler),
            child: child!,
          ),
          home: PuHoursPage(
            session: const PuSession('test-token', '223825283317760'),
            api: buildApi(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(singleActivity), findsOneWidget);
      expect(find.text(singleActivityTime), findsOneWidget);
      expect(find.text(doubleActivity), findsOneWidget);
      expect(find.text(doubleActivityTime), findsOneWidget);
      expect(find.text(timelessActivity), findsOneWidget);

      final singleActivityRowHeight =
          tester.getRect(find.text(doubleActivity)).top -
          tester.getRect(find.text(singleActivity)).top;
      final doubleActivityRowHeight =
          tester.getRect(find.text(anchorActivity)).top -
          tester.getRect(find.text(doubleActivity)).top;
      expect(singleActivityRowHeight, lessThan(doubleActivityRowHeight));
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('活动学时').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('实践学时').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('实践分类'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('实践子分类'));
      await tester.pumpAndSettle();

      expect(find.text(singlePractice), findsOneWidget);
      expect(find.text('审核时间　$singlePracticeTime'), findsOneWidget);
      expect(find.text(doublePractice), findsOneWidget);
      expect(find.text('审核时间　$doublePracticeTime'), findsOneWidget);
      expect(find.text(timelessPractice), findsOneWidget);

      final singlePracticeRowHeight =
          tester.getRect(find.text(doublePractice)).top -
          tester.getRect(find.text(singlePractice)).top;
      final doublePracticeRowHeight =
          tester.getRect(find.text(anchorPractice)).top -
          tester.getRect(find.text(doublePractice)).top;
      expect(singlePracticeRowHeight, lessThan(doublePracticeRowHeight));
      expect(tester.takeException(), isNull);
    }

    addTearDown(tester.view.reset);
    await verifyViewport(size: const Size(390, 960));
    await verifyViewport(
      size: const Size(320, 960),
      textScaler: const TextScaler.linear(1.3),
    );
  });

  group('学习页懒加载与状态恢复', () {
    testWidgets('根壳键盘与无障碍更新透传隐藏分支，切到双栏保留输入', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 900);
      addTearDown(tester.view.reset);
      final observed = <String, MediaQueryData>{};
      Widget probe(String branch) => Builder(
        builder: (context) {
          observed[branch] = MediaQuery.of(context);
          return branch == 'home'
              ? const TextField(key: Key('pane-input'))
              : const Text('学习配置探针');
        },
      );
      final navigation = AppNavigationController();
      final announcements = AnnouncementController.test(
        fetch: ({etag, lastModified}) async =>
            const AnnouncementFetchResult(notModified: false, items: []),
      );
      final router = buildRouter(
        navigation: navigation,
        announcementController: announcements,
        ignorePlatformInitialRoute: true,
        registry: AppRegistry([
          AppManifest(
            id: 'pane-probe',
            label: '面板测试',
            color: Colors.blue,
            showInHomeGrid: false,
            entry: (_) => const SizedBox.shrink(),
            homeCard: (_) => probe('home'),
            studyCard: StudyCardContribution(
              builder: (_) => probe('study'),
              order: 0,
            ),
          ),
        ]),
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        navigation.dispose();
        router.dispose();
        announcements.dispose();
      });
      await tester.pumpWidget(
        MaterialApp.router(
          theme: appLightTheme(),
          routerConfig: router,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(1.5),
              accessibleNavigation: true,
              disableAnimations: true,
            ),
            child: child!,
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('pane-input')), '保留输入');
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pumpAndSettle();
      // Scaffold 会消耗键盘边距；在真实分支导航器处验证面板收到完整配置。
      expect(
        MediaQuery.viewInsetsOf(
          navigation.branchNavigatorKeys[0].currentContext!,
        ).bottom,
        greaterThan(0),
      );
      expect(
        MediaQuery.viewInsetsOf(
          navigation.branchNavigatorKeys[1].currentContext!,
        ).bottom,
        greaterThan(0),
      );
      expect(observed['study']!.accessibleNavigation, isTrue);
      expect(observed['study']!.disableAnimations, isTrue);
      expect(observed['study']!.textScaler.scale(10), 15);
      tester.view.physicalSize = const Size(800, 900);
      await tester.pumpAndSettle();
      expect(find.text('学习配置探针'), findsOneWidget);
      expect(find.text('保留输入'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('窄屏冷启动停留在首页仅预挂载学习缓存且 0 次远端请求，切到学习页签后触发 5 路刷新', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 1800);
      addTearDown(tester.view.reset);

      final fixture = _StudyFixture();
      final navigation = AppNavigationController();
      final announcements = AnnouncementController.test(
        fetch: ({etag, lastModified}) async =>
            const AnnouncementFetchResult(notModified: false, items: []),
      );
      final router = buildRouter(
        navigation: navigation,
        registry: fixture.registry,
        announcementController: announcements,
        ignorePlatformInitialRoute: true,
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        navigation.dispose();
        router.dispose();
        announcements.dispose();
        fixture.dispose();
      });

      await tester.pumpWidget(
        MaterialApp.router(theme: appLightTheme(), routerConfig: router),
      );
      await tester.pump();
      expect(fixture.totalReads, 0);
      expect(fixture.totalFetches, 0);

      await tester.pump(const Duration(seconds: 4));
      await tester.pump();
      expect(fixture.reads, {
        'student-info': 1,
        'academic': 1,
        'scores': 1,
        'innovation-credit': 1,
        'labor-score': 1,
      });
      expect(fixture.totalFetches, 0);
      for (final text in _StudyFixture.cachedTexts) {
        expect(find.text(text, skipOffstage: false), findsOneWidget);
      }

      await tester.tap(find.text('学习'));
      await tester.pumpAndSettle();

      expect(fixture.reads, {
        'student-info': 1,
        'academic': 1,
        'scores': 1,
        'innovation-credit': 1,
        'labor-score': 1,
      });
      expect(fixture.fetches, {
        'student-info': 1,
        'academic': 1,
        'scores': 1,
        'innovation-credit': 1,
        'labor-score': 1,
      });
      for (final text in _StudyFixture.freshTexts) {
        expect(find.text(text), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('无缓存卡片切到可见后失败可重试恢复，DeferredWhileHidden 与零数据进度状态正确', (
      tester,
    ) async {
      var fetches = 0;
      var failFirst = true;
      final fresh = AcademicSummary.fromJson({
        'XH': '202512340001',
        'GPA': '3.880',
        'PJJD': '4.120',
        'PJF': '91.5',
      }, fetchedAt: DateTime.now());
      final controller = AcademicController.forTesting(
        readCache: () async => null,
        saveCache: (_) async {},
        fetch: () async {
          fetches++;
          if (failFirst) {
            failFirst = false;
            throw const PortalCredentialError('登录凭据已失效');
          }
          return fresh;
        },
        bindingCheck: () async => true,
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        controller.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          theme: appLightTheme(),
          home: TickerMode(
            enabled: false,
            child: Scaffold(body: AcademicSummaryCard(controller: controller)),
          ),
        ),
      );
      await tester.pump();
      expect(fetches, 0);

      await tester.pumpWidget(
        MaterialApp(
          theme: appLightTheme(),
          home: TickerMode(
            enabled: true,
            child: Scaffold(body: AcademicSummaryCard(controller: controller)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(fetches, 1);
      expect(find.text('登录凭据已失效'), findsOneWidget);

      await tester.tap(find.text('重试'));
      await tester.pumpAndSettle();
      expect(fetches, 2);
      expect(find.text('3.880'), findsOneWidget);

      var builds = 0;
      Widget deferredHost({required bool visible}) => Directionality(
        textDirection: TextDirection.ltr,
        child: TickerMode(
          enabled: visible,
          child: DeferredWhileHidden(
            delay: const Duration(seconds: 1),
            builder: (_) {
              builds++;
              return const Text('延迟卡片');
            },
          ),
        ),
      );
      await tester.pumpWidget(deferredHost(visible: false));
      expect(builds, 0);
      await tester.pump(const Duration(milliseconds: 900));
      expect(builds, 0);
      await tester.pump(const Duration(milliseconds: 200));
      expect(builds, 1);
      await tester.pumpWidget(deferredHost(visible: false));
      expect(find.text('延迟卡片', skipOffstage: false), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());

      final empty = AcademicSummary.fromJson({
        'XH': '202512340001',
      }, fetchedAt: DateTime(2025, 9, 1));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: AcademicSummaryBody(summary: empty)),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        0,
      );
      expect(find.text('已获 -- / 应修 --　0%'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('DeferredWhileHidden 初始可见时不因 TickerMode 翻转重建，动画期间避让空闲预构建', (
      tester,
    ) async {
      var visibleBuilds = 0;
      final stableChild = DeferredWhileHidden(
        delay: const Duration(seconds: 1),
        builder: (_) {
          visibleBuilds++;
          return const Text('立即可见卡片');
        },
      );
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: TickerMode(enabled: true, child: stableChild),
        ),
      );
      expect(visibleBuilds, 1);

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: TickerMode(enabled: false, child: stableChild),
        ),
      );
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: TickerMode(enabled: true, child: stableChild),
        ),
      );
      expect(visibleBuilds, 1);
      await tester.pumpWidget(const SizedBox.shrink());

      var idleBuilds = 0;
      final anim = AnimationController(
        vsync: tester,
        duration: const Duration(seconds: 2),
      );
      addTearDown(anim.dispose);
      anim.forward();

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: TickerMode(
            enabled: false,
            child: DeferredWhileHidden(
              delay: const Duration(milliseconds: 500),
              builder: (_) {
                idleBuilds++;
                return const Text('空闲延迟卡片');
              },
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 600));
      // 动画进行期间，后台预构建以有界退避让出前台动画帧预算。
      expect(idleBuilds, 0);

      anim.stop();
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump();
      expect(idleBuilds, 1);
      await tester.pumpWidget(const SizedBox.shrink());

      // 初始不可见的卡片变为可见后立即同帧构建，且立即解绑 TickerMode 监听。
      var hiddenThenVisibleBuilds = 0;
      final hiddenChild = DeferredWhileHidden(
        delay: const Duration(seconds: 5),
        builder: (_) {
          hiddenThenVisibleBuilds++;
          return const Text('切入后立即构建');
        },
      );
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: TickerMode(enabled: false, child: hiddenChild),
        ),
      );
      expect(hiddenThenVisibleBuilds, 0);

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: TickerMode(enabled: true, child: hiddenChild),
        ),
      );
      expect(hiddenThenVisibleBuilds, 1);
      expect(find.text('切入后立即构建'), findsOneWidget);

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: TickerMode(enabled: false, child: hiddenChild),
        ),
      );
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: TickerMode(enabled: true, child: hiddenChild),
        ),
      );
      expect(hiddenThenVisibleBuilds, 1);
      await tester.pumpWidget(const SizedBox.shrink());

      // 持续动画不应永久饿死后台预构建：超过退避上限后仍会完成构建。
      var boundedBuilds = 0;
      final loopAnim = AnimationController(
        vsync: tester,
        duration: const Duration(milliseconds: 400),
      );
      addTearDown(loopAnim.dispose);
      loopAnim.repeat();

      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: TickerMode(
            enabled: false,
            child: DeferredWhileHidden(
              delay: const Duration(milliseconds: 200),
              builder: (_) {
                boundedBuilds++;
                return const Text('有界退避卡片');
              },
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(boundedBuilds, 0);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(boundedBuilds, 1);
      loopAnim.stop();
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  group('成绩与双创页面', () {
    testWidgets('深色模式下无课程缓存仍可从学习页查体测并返回', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final score = ScoreController.forTesting(
        readCache: () async => null,
        saveCache: (_) async {},
        fetch: () async => throw StateError('合成课程查询失败'),
        bindingCheck: () async => true,
      );
      final navigation = AppNavigationController();
      final announcements = AnnouncementController.test(
        fetch: ({etag, lastModified}) async =>
            const AnnouncementFetchResult(notModified: false, items: []),
      );
      final router = buildRouter(
        navigation: navigation,
        registry: AppRegistry([
          AppManifest(
            id: 'scores',
            label: '成绩查询',
            color: kScoreColor,
            entry: (_) => ScorePage(controller: score),
            showInHomeGrid: false,
            studyCard: StudyCardContribution(
              builder: (_) => ScoreCard(controller: score),
              order: 30,
            ),
          ),
        ]),
        announcementController: announcements,
        ignorePlatformInitialRoute: true,
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox.shrink());
        router.dispose();
        navigation.dispose();
        announcements.dispose();
        score.dispose();
      });
      await tester.pumpWidget(
        MaterialApp.router(theme: appDarkTheme(), routerConfig: router),
      );
      await tester.tap(find.text('学习'));
      await tester.pumpAndSettle();
      expect(score.report, isNull);
      expect(score.portalBound, isTrue);
      await tester.tap(find.widgetWithText(ScoreCard, '成绩查询'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(AppSelectField<Object>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('体测成绩'));
      await tester.pumpAndSettle();
      expect(find.text('暂无体测成绩'), findsOneWidget);
      expect(find.text('成绩概览'), findsNothing);
      final context = tester.element(find.byType(ScorePage));
      expect(Theme.of(context).brightness, Brightness.dark);
      final route = ModalRoute.of(context)! as PageRoute;

      Future<void> gesture(String method, [double progress = 0]) async {
        const codec = StandardMethodCodec();
        ByteData? response;
        await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'flutter/backgesture',
          codec.encodeMethodCall(
            MethodCall(method, {
              'touchOffset': [5.0, 300.0],
              'progress': progress,
              'swipeEdge': 0,
            }),
          ),
          (data) => response = data,
        );
        if (method == 'startBackGesture') {
          expect(codec.decodeEnvelope(response!), isTrue);
        }
        await tester.pumpAndSettle();
      }

      await gesture('startBackGesture');
      await gesture('updateBackGestureProgress', 0.4);
      expect(route.animation!.value, lessThan(1));
      await gesture('cancelBackGesture');
      expect(find.text('暂无体测成绩'), findsOneWidget);

      await gesture('startBackGesture');
      await gesture('updateBackGestureProgress', 0.4);
      await gesture('commitBackGesture');
      expect(find.byType(ScorePage), findsNothing);
      expect(find.byType(ScoreCard).hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));

    testWidgets('从历史课程切换到体测时展示最近学期概览并逐批显示成绩', (tester) async {
      final score = _scoreController(
        ScoreReport(
          records: [
            ScoreRecord.fromRow({
              'XNXQDM_DISPLAY': '2026-2027-1学期',
              'KCM': '当期课程',
              'ZCJ': '86',
              'XF': '3',
            }),
            ScoreRecord.fromRow({
              'XNXQDM_DISPLAY': '2025-2026-2学期',
              'KCM': '历史课程',
              'ZCJ': '49',
              'XF': '1',
            }),
          ],
          fetchedAt: DateTime.now(),
        ),
        batches: FitnessScoreBatch.fromRows([
          {'PC': '2025年2025级第一次体测成绩', 'ZCJ': 60},
          {'PC': '2026年2025级第二次体测成绩', 'ZCJ': 59.9},
        ]),
      );
      addTearDown(score.dispose);
      await _pumpNarrowPage(tester, ScorePage(controller: score));
      final picker = find.byType(AppSelectField<Object>);

      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(find.text('2025-2026-2学期'));
      await tester.pumpAndSettle();
      expect(find.text('49.0'), findsOneWidget);

      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(find.text('体测成绩'));
      await tester.pumpAndSettle();

      expect(find.text('成绩概览'), findsOneWidget);
      expect(find.text('2026-2027-1学期'), findsOneWidget);
      expect(find.text('86.0'), findsOneWidget);
      expect(find.text('49.0'), findsNothing);
      expect(find.text('2025级第一次体测'), findsOneWidget);
      expect(find.text('2025级第二次体测'), findsOneWidget);

      final semantics = tester.ensureSemantics();
      try {
        await tester.pump();
        expect(tester.getSemantics(find.text('60')).label, contains('60，及格'));
        expect(
          tester.getSemantics(find.text('59.9')).label,
          contains('59.9，未及格'),
        );
      } finally {
        semantics.dispose();
      }
    });

    testWidgets('窄屏初始态布局与成绩/双创空记录卡片正确渲染', (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(theme: appLightTheme(), home: const ScorePage()),
      );
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, '成绩查询'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Text &&
              const {'未绑定统一门户', '暂无成绩数据', '正在获取成绩…'}.contains(widget.data),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      final score = _scoreController(
        ScoreReport(records: const [], fetchedAt: DateTime.now()),
      );
      final innovation = _innovationController(
        InnovationCredit(
          total: '0',
          grade: '',
          items: const [],
          fetchedAt: DateTime.now(),
        ),
      );
      addTearDown(score.dispose);
      addTearDown(innovation.dispose);

      await _pumpNarrowPage(tester, ScorePage(controller: score));
      expect(find.text('这个学期还没有成绩记录'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await _pumpNarrowPage(
        tester,
        InnovationCreditPage(controller: innovation),
      );
      expect(find.text('暂无已认定的双创学分'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('200 门成绩与 200 项双创学分按可视范围懒加载并可滚动至末行', (tester) async {
      final report = ScoreReport(
        records: [
          for (var index = 0; index < 200; index++)
            ScoreRecord.fromJson({
              'term': '2026-2027-1',
              'courseName': '测试课程 $index',
              'score': '80',
              'credit': '1',
            }),
        ],
        fetchedAt: DateTime.now(),
      );
      final scoreController = _scoreController(report);
      addTearDown(scoreController.dispose);
      await _pumpNarrowPage(tester, ScorePage(controller: scoreController));
      expect(find.text('200 门'), findsNWidgets(2));
      await _expectLazyRows(tester, '测试课程');
      expect(tester.takeException(), isNull);

      final credit = InnovationCredit(
        total: '200',
        grade: '合格',
        items: [
          for (var index = 0; index < 200; index++)
            InnovationCreditItem.fromJson({
              'name': '测试项目 $index',
              'score': '1',
              'date': '2026-10-01',
              'status': '审核通过',
            }),
        ],
        fetchedAt: DateTime.now(),
      );
      final innovationController = _innovationController(credit);
      addTearDown(innovationController.dispose);
      await _pumpNarrowPage(
        tester,
        InnovationCreditPage(controller: innovationController),
      );
      await _expectLazyRows(tester, '测试项目');
      expect(tester.takeException(), isNull);
    });
  });

  group('空教室页面与筛选交互', () {
    testWidgets('360 宽布局、吸顶滚动、时段点击、分区筛选与单选面板交互无溢出', (tester) async {
      const options = [
        SheetOption<String>(value: null, label: '全部教室'),
        SheetOption<String>(value: '实验室', label: '实验室', hint: '3 间'),
      ];
      SheetOption<String>? picked;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  picked = await showOptionSheet<String>(
                    context,
                    title: '房间类型',
                    options: options,
                    current: '实验室',
                  );
                },
                child: const Text('选择类型'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('选择类型'));
      await tester.pumpAndSettle();
      expect(find.text('3 间'), findsOneWidget);
      await tester.tap(find.text('全部教室'));
      await tester.pumpAndSettle();
      expect(picked, same(options.first));

      await tester.tap(find.text('选择类型'));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(picked, isNull);
      expect(tester.takeException(), isNull);

      await _pumpFreeClassroomPage(tester);
      expect(tester.takeException(), isNull);

      expect(find.text('文德楼'), findsOneWidget);
      expect(find.text('今天'), findsOneWidget);
      for (final label in ['1-2', '3-4', '5-6', '7-8', '9-11']) {
        expect(find.text(label), findsOneWidget);
      }
      expect(find.text('所选时段全部空闲'), findsOneWidget);
      expect(find.text('文德S401'), findsNothing);
      expect(find.textContaining('间可用'), findsOneWidget);

      expect(find.text('N 区'), findsOneWidget);
      expect(find.text('C 区'), findsOneWidget);
      expect(find.text('S 区'), findsOneWidget);
      await tester.tap(find.text('C 区'));
      await tester.pumpAndSettle();
      expect(find.text('文德C104'), findsOneWidget);
      expect(find.text('文德N201'), findsNothing);
      expect(find.text('文德N101A'), findsNothing);

      await tester.tap(find.text('C 区'));
      await tester.pumpAndSettle();
      final list = find.byType(CustomScrollView);
      await tester.drag(list, const Offset(0, -900));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.textContaining('间可用'), findsOneWidget);
      expect(find.text('1-2').hitTestable(), findsOneWidget);

      await tester.tap(find.text('1-2'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('全占用的教室默认折叠在最底部，点段标题可展开与收起', (tester) async {
      await _pumpFreeClassroomPage(tester);
      final list = find.byType(CustomScrollView);
      await tester.drag(list, const Offset(0, -2000));
      await tester.pumpAndSettle();
      final busyHeader = find.text('所选时段全部占用');
      expect(busyHeader, findsOneWidget);
      expect(find.text('文德N203'), findsNothing);

      await tester.tap(busyHeader);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.drag(list, const Offset(0, -2000));
      await tester.pumpAndSettle();
      expect(find.text('文德N203'), findsOneWidget);

      await tester.drag(list, const Offset(0, 4000));
      await tester.pumpAndSettle();
      await tester.tap(find.text('所选时段全部空闲'));
      await tester.pumpAndSettle();
      expect(find.text('文德N201'), findsNothing);
    });
  });
}

ScoreController _scoreController(
  ScoreReport report, {
  List<FitnessScoreBatch>? batches,
}) => ScoreController.forTesting(
  readCache: () async => report,
  saveCache: (_) async {},
  fetch: () async => report,
  bindingCheck: () async => true,
  fetchFitness: batches == null ? null : () async => batches,
);

InnovationCreditController _innovationController(InnovationCredit credit) =>
    InnovationCreditController.forTesting(
      readCache: () async => credit,
      saveCache: (_) async {},
      fetch: () async => credit,
      bindingCheck: () async => true,
    );

Future<void> _pumpNarrowPage(WidgetTester tester, Widget page) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpWidget(MaterialApp(theme: appLightTheme(), home: page));
  await tester.pumpAndSettle();
}

Future<void> _expectLazyRows(WidgetTester tester, String prefix) async {
  expect(find.text('$prefix 0'), findsOneWidget);
  expect(find.text('$prefix 199', skipOffstage: false), findsNothing);
  expect(
    find
        .byWidgetPredicate(
          (widget) =>
              widget is Text && (widget.data?.startsWith(prefix) ?? false),
          skipOffstage: false,
        )
        .evaluate()
        .length,
    lessThan(30),
  );
  await tester.scrollUntilVisible(
    find.text('$prefix 199'),
    600,
    scrollable: find.byType(Scrollable),
    maxScrolls: 80,
  );
  await tester.pumpAndSettle();
  expect(find.text('$prefix 199').hitTestable(), findsOneWidget);
  expect(find.text('$prefix 0', skipOffstage: false), findsNothing);
}

Future<void> _pumpFreeClassroomPage(WidgetTester tester) async {
  tester.view.physicalSize = const Size(360, 780);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(const SizedBox.shrink());
  final day = _fakeClassroomDay();
  final c = FreeClassroomController.instance;
  c.debugSetResult(
    day,
    buildings: [
      day.building,
      const Building(code: '1-202', name: '明德楼'),
    ],
  );
  c.setZone(null);
  c.setFloor(null);
  c.setType(null);
  c.setMinSeats(0);
  await tester.pumpWidget(const MaterialApp(home: FreeClassroomPage()));
  await tester.pumpAndSettle();
}

ClassroomDay _fakeClassroomDay() {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  const building = Building(code: '1-120', name: '文德楼');
  final calendar = TermCalendar(
    termCode: '2026-2027-1',
    week: 4,
    weekday: today.weekday,
    groups: PeriodGroup.defaults,
  );
  Map<String, dynamic> row(
    String name,
    String type,
    int floor,
    int seats,
    List<String?> jc,
  ) => {
    'JASMC': name,
    'JASLXDM_DISPLAY': type,
    'LC': floor,
    'SKZWS': seats,
    for (var i = 0; i < jc.length; i++) 'JC${i + 1}': jc[i],
  };
  const free = <String?>[
    null,
    null,
    null,
    null,
    null,
    null,
    null,
    null,
    null,
    null,
    null,
  ];
  final rows = <Map<String, dynamic>>[
    row('文德N101A', '多媒体教室', 1, 180, [
      '0_01',
      '0_01',
      '0_01',
      '0_01',
      '1_01',
      '1_01',
      '1_01',
      '1_01',
      '1_01',
      '1_01',
      '0_01',
    ]),
    row('文德N102', '多媒体教室', 1, 120, [
      '1_01',
      '1_01',
      null,
      null,
      null,
      null,
      '1_04',
      '1_04',
      null,
      null,
      null,
    ]),
    row('文德C104', '实验室', 1, 36, free),
    row('文德N201', '多媒体教室', 2, 90, free),
    row('文德N202', '考研自习室', 2, 60, [
      null,
      null,
      null,
      null,
      null,
      '1_01',
      null,
      null,
      null,
      null,
      null,
    ]),
    row('文德N203', '多媒体教室', 2, 90, List<String?>.filled(11, '1_02')),
    row('文德N301', '大外部语音室', 3, 48, free),
    row('文德N302', '多媒体教室', 3, 150, [
      null,
      null,
      '1_01',
      '1_01',
      null,
      null,
      null,
      null,
      null,
      null,
      null,
    ]),
    row('文德S401', '教师办公室', 4, 0, free),
    row('室外教室-雷丁', '实验室', 0, 0, free),
    for (var i = 1; i <= 12; i++)
      row('文德N5${i.toString().padLeft(2, '0')}', '多媒体教室', 5, 60, free),
  ];
  return ClassroomDay(
    date: today,
    building: building,
    calendar: calendar,
    rooms: [for (final r in rows) Classroom.fromRow(r, 11)],
    fetchedAt: now,
  );
}

class _StudyFixture {
  _StudyFixture() {
    final now = DateTime.now();
    final staleAt = now.subtract(const Duration(days: 1));

    studentInfo = StudentInfoController.forTesting(
      readCache: () async {
        reads['student-info'] = (reads['student-info'] ?? 0) + 1;
        return _studentInfo(2025, '1', staleAt);
      },
      saveCache: (_) async {},
      fetch: () async {
        fetches['student-info'] = (fetches['student-info'] ?? 0) + 1;
        return _studentInfo(2026, '2', DateTime.now());
      },
      bindingCheck: () async => true,
    );
    academic = AcademicController.forTesting(
      readCache: () async {
        reads['academic'] = (reads['academic'] ?? 0) + 1;
        return _academicSummary('3.500', staleAt);
      },
      saveCache: (_) async {},
      fetch: () async {
        fetches['academic'] = (fetches['academic'] ?? 0) + 1;
        return _academicSummary('3.950', DateTime.now());
      },
      bindingCheck: () async => true,
    );
    score = ScoreController.forTesting(
      readCache: () async {
        reads['scores'] = (reads['scores'] ?? 0) + 1;
        return _scoreReport('2025-2026-2', '缓存课程', staleAt);
      },
      saveCache: (_) async {},
      fetch: () async {
        fetches['scores'] = (fetches['scores'] ?? 0) + 1;
        return _scoreReport('2026-2027-1', '最新课程', DateTime.now());
      },
      bindingCheck: () async => true,
    );
    innovation = InnovationCreditController.forTesting(
      readCache: () async {
        reads['innovation-credit'] = (reads['innovation-credit'] ?? 0) + 1;
        return _innovationCredit('12.0', '缓存双创项目', staleAt);
      },
      saveCache: (_) async {},
      fetch: () async {
        fetches['innovation-credit'] = (fetches['innovation-credit'] ?? 0) + 1;
        return _innovationCredit('18.5', '最新双创项目', DateTime.now());
      },
      bindingCheck: () async => true,
    );
    labor = LaborScoreController.forTesting(
      readCache: () async {
        reads['labor-score'] = (reads['labor-score'] ?? 0) + 1;
        return _laborScore('88', '2026-10-01', staleAt);
      },
      saveCache: (_) async {},
      fetch: () async {
        fetches['labor-score'] = (fetches['labor-score'] ?? 0) + 1;
        return _laborScore('96', '2026-11-20', DateTime.now());
      },
      bindingCheck: () async => true,
    );

    registry = AppRegistry([
      AppManifest.cardOnly(
        id: 'student-info',
        label: '本学期',
        studyCard: StudyCardContribution(
          builder: (_) => StudentInfoCard(controller: studentInfo),
          order: 10,
          onRefresh: studentInfo.refresh,
        ),
      ),
      AppManifest.cardOnly(
        id: 'academic',
        label: '学业概览',
        studyCard: StudyCardContribution(
          builder: (_) => AcademicSummaryCard(controller: academic),
          order: 20,
          onRefresh: academic.refresh,
        ),
      ),
      AppManifest(
        id: 'scores',
        label: '成绩查询',
        color: kScoreColor,
        icon: Icons.assessment_outlined,
        entry: (_) => ScorePage(controller: score),
        showInHomeGrid: false,
        studyCard: StudyCardContribution(
          builder: (_) => ScoreCard(controller: score),
          order: 30,
          onRefresh: score.refresh,
        ),
      ),
      AppManifest(
        id: 'innovation-credit',
        label: '双创学分',
        color: kInnovationColor,
        icon: Icons.lightbulb_outline,
        entry: (_) => InnovationCreditPage(controller: innovation),
        showInHomeGrid: false,
        studyCard: StudyCardContribution(
          builder: (_) => InnovationCreditCard(controller: innovation),
          order: 40,
          onRefresh: innovation.refresh,
        ),
      ),
      AppManifest(
        id: 'labor-score',
        label: '劳动积分',
        color: kLaborColor,
        icon: Icons.volunteer_activism_outlined,
        entry: (_) => const SizedBox.shrink(),
        showInHomeGrid: false,
        studyCard: StudyCardContribution(
          builder: (_) => LaborScoreCard(controller: labor),
          order: 50,
          onRefresh: labor.refresh,
        ),
      ),
    ]);
  }

  static const cachedTexts = [
    '2025-2026-1',
    '3.500',
    '2025-2026-2',
    '缓存双创项目',
    '核算于 10-01',
  ];

  static const freshTexts = [
    '2026-2027-2',
    '3.950',
    '2026-2027-1',
    '最新双创项目',
    '核算于 11-20',
  ];

  final reads = <String, int>{};
  final fetches = <String, int>{};
  late final StudentInfoController studentInfo;
  late final AcademicController academic;
  late final ScoreController score;
  late final InnovationCreditController innovation;
  late final LaborScoreController labor;
  late final AppRegistry registry;

  int get totalReads => reads.values.fold(0, (a, b) => a + b);
  int get totalFetches => fetches.values.fold(0, (a, b) => a + b);

  void dispose() {
    studentInfo.dispose();
    academic.dispose();
    score.dispose();
    innovation.dispose();
    labor.dispose();
  }
}

StudentInfo _studentInfo(int year, String term, DateTime fetchedAt) =>
    StudentInfo(
      user: const PortalUser(
        name: '测试学生',
        studentId: '202512340001',
        categoryName: '本科生',
        deptName: '测试学院',
      ),
      semester: SemesterInfo(
        year: year,
        term: term,
        start: DateTime(year, 9, 1),
        end: DateTime(year + 1, 1, 20),
        maxWeeks: 20,
      ),
      fetchedAt: fetchedAt,
    );

AcademicSummary _academicSummary(String gpa, DateTime fetchedAt) =>
    AcademicSummary.fromJson({
      'XH': '202512340001',
      'YXZXF': '160',
      'YHXF': '80',
      'PJJD': '4.000',
      'GPA': gpa,
      'PJF': '90.0',
      'JQPJF': '89.5',
      'BJPM': '5 / 30',
      'ZYPM': '10 / 120',
      'KCTGL': '1',
      'XFJD': '50%',
    }, fetchedAt: fetchedAt);

ScoreReport _scoreReport(String term, String courseName, DateTime fetchedAt) =>
    ScoreReport(
      records: [
        ScoreRecord(
          term: term,
          courseName: courseName,
          courseCode: 'TEST-01',
          score: '92',
          credit: '3',
          gradePoint: '4.2',
          passStatus: '通过',
          examType: '',
          usualScore: '',
          finalScore: '',
          retakeType: '',
        ),
      ],
      fetchedAt: fetchedAt,
    );

InnovationCredit _innovationCredit(
  String total,
  String projectName,
  DateTime fetchedAt,
) => InnovationCredit(
  total: total,
  grade: '合格',
  items: [
    InnovationCreditItem(
      name: projectName,
      date: '2026-10-01',
      category1: '',
      category2: '',
      level: '',
      standardScore: '',
      score: '2',
      batch: '',
      status: '学校审核学分通过',
    ),
  ],
  fetchedAt: fetchedAt,
);

LaborScore _laborScore(String total, String updatedAt, DateTime fetchedAt) =>
    LaborScore(
      official: LaborResult(
        theory: '20',
        life: '20',
        service: '24',
        majorCourse: '12',
        majorContest: '12',
        majorTotal: '24',
        total: total,
        confirmed: '是',
        updatedAt: updatedAt,
        filed: '否',
        filedAt: '',
      ),
      liveLife: null,
      liveService: null,
      liveMajor: null,
      fetchedAt: fetchedAt,
    );
