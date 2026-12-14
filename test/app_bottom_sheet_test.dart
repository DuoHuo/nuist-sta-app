import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nuist_sta_app/core/app_manifest.dart';
import 'package:nuist_sta_app/core/app_registry.dart';
import 'package:nuist_sta_app/core/navigation/app_navigation.dart';
import 'package:nuist_sta_app/core/predictive_back_setting.dart';
import 'package:nuist_sta_app/core/theme.dart';
import 'package:nuist_sta_app/core/ui/app_bottom_sheet.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_controller.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_manifest.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_models.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_store.dart';
import 'package:nuist_sta_app/router.dart';
import 'package:nuist_sta_app/shell/announcement/announcement_api.dart';
import 'package:nuist_sta_app/shell/announcement/announcement_controller.dart';
import 'package:nuist_sta_app/shell/home/app_grid_item.dart';
import 'package:nuist_sta_app/shell/study/study_page.dart';

Future<bool?> _backGesture(
  WidgetTester tester,
  String method, {
  double progress = 0,
  int edge = 0,
}) async {
  ByteData? response;
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/backgesture',
    const StandardMethodCodec().encodeMethodCall(
      MethodCall(method, {
        'touchOffset': [edge == 0 ? 5.0 : 385.0, 300.0],
        'progress': progress,
        'swipeEdge': edge,
      }),
    ),
    (data) => response = data,
  );
  await tester.pumpAndSettle();
  return response == null
      ? null
      : const StandardMethodCodec().decodeEnvelope(response!) as bool?;
}

void main() {
  for (final dark in [false, true]) {
    testWidgets('${dark ? '深色' : '浅色'}底部弹层不接管预测性返回，提交返回直接收起且不穿透底层页', (
      tester,
    ) async {
      Object? result = 'unset';
      await tester.pumpWidget(
        MaterialApp(
          theme: dark ? appDarkTheme() : appLightTheme(),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (pageContext) => Scaffold(
                        body: TextButton(
                          onPressed: () {
                            showAppModalBottomSheet<String>(
                              context: pageContext,
                              builder: (_) => const Padding(
                                padding: EdgeInsets.all(16),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    TextField(key: Key('sheet_input')),
                                  ],
                                ),
                              ),
                            ).then((value) => result = value);
                          },
                          child: const Text('打开弹层'),
                        ),
                      ),
                    ),
                  );
                },
                child: const Text('进入详情'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('进入详情'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('打开弹层'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('sheet_input')), '保留输入');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();

      // 半屏弹层不接管预测性返回手势，底层详情页也因非当前路由而不抢手势。
      expect(await _backGesture(tester, 'startBackGesture'), isFalse);
      expect(find.text('保留输入'), findsOneWidget);

      await _backGesture(tester, 'commitBackGesture');
      expect(find.byKey(const Key('sheet_input')), findsNothing);
      expect(find.text('打开弹层'), findsOneWidget);
      expect(result, isNull);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }

  testWidgets('设置里关闭预测性返回后，弹层与页面均不接手手势，松手直接返回', (tester) async {
    AppPredictiveBack.instance.value = false;
    addTearDown(() => AppPredictiveBack.instance.value = true);
    await tester.pumpWidget(
      MaterialApp(
        theme: appLightTheme(predictiveBack: false),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (context) => Scaffold(
                    body: TextButton(
                      onPressed: () => showAppModalBottomSheet<void>(
                        context: context,
                        builder: (_) =>
                            const SizedBox(height: 160, child: Text('普通弹层')),
                      ),
                      child: const Text('打开弹层'),
                    ),
                  ),
                ),
              ),
              child: const Text('进入详情'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('进入详情'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('打开弹层'));
    await tester.pumpAndSettle();

    expect(await _backGesture(tester, 'startBackGesture'), isFalse);
    await _backGesture(tester, 'commitBackGesture');
    expect(find.text('普通弹层'), findsNothing);
    expect(find.text('打开弹层'), findsOneWidget);

    expect(await _backGesture(tester, 'startBackGesture'), isFalse);
    await _backGesture(tester, 'commitBackGesture');
    expect(find.text('打开弹层'), findsNothing);
    expect(find.text('进入详情'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('底部弹层内部 PopScope(canPop: false) 时保留拦截回调', (tester) async {
    var intercepted = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: appLightTheme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () {
                showAppModalBottomSheet<void>(
                  context: context,
                  builder: (_) => PopScope(
                    canPop: false,
                    onPopInvokedWithResult: (didPop, _) {
                      if (!didPop) intercepted++;
                    },
                    child: const SizedBox(height: 160, child: Text('受保护弹层')),
                  ),
                );
              },
              child: const Text('打开受保护弹层'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开受保护弹层'));
    await tester.pumpAndSettle();

    expect(await _backGesture(tester, 'startBackGesture'), isFalse);
    await _backGesture(tester, 'commitBackGesture');
    expect(intercepted, 1);
    expect(find.text('受保护弹层'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('三指下滑截屏与生命周期失焦打断拖拽时，半屏弹层不会卡在半拖位置或误关', (tester) async {
    late AnimationController sheetController;
    await tester.pumpWidget(
      MaterialApp(
        theme: appLightTheme(),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () {
                sheetController = BottomSheet.createAnimationController(
                  Navigator.of(context),
                );
                showAppModalBottomSheet<void>(
                  context: context,
                  transitionAnimationController: sheetController,
                  builder: (_) => const SizedBox(
                    key: Key('guarded_sheet'),
                    height: 320,
                    child: Center(child: Text('半屏内容')),
                  ),
                );
              },
              child: const Text('打开弹层'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开弹层'));
    await tester.pumpAndSettle();
    expect(find.text('半屏内容'), findsOneWidget);
    expect(sheetController.value, 1.0);

    // 1. 模拟三指下滑截屏：三指同时落下并快速下滑，弹层应取消多指拖拽并保持展开。
    final rect = tester.getRect(find.byKey(const Key('guarded_sheet')));
    final g1 = await tester.startGesture(Offset(rect.left + 60, rect.top + 40));
    final g2 = await tester.startGesture(Offset(rect.center.dx, rect.top + 40));
    final g3 = await tester.startGesture(
      Offset(rect.right - 60, rect.top + 40),
    );
    await tester.pump();
    await g1.moveBy(const Offset(0, 120));
    await g2.moveBy(const Offset(0, 120));
    await g3.moveBy(const Offset(0, 120));
    await tester.pump();
    await g1.cancel();
    await g2.cancel();
    await g3.cancel();
    await tester.pumpAndSettle();

    expect(find.text('半屏内容'), findsOneWidget);
    expect(sheetController.value, 1.0);

    // 2. 模拟单指拖到一半时触发系统截屏浮层（应用进入 inactive 且触点未正常抬起）：
    // 应自动取消滞留触点并将弹层恢复到完全展开，而非停在半截。
    final drag = await tester.startGesture(
      Offset(rect.center.dx, rect.top + 40),
    );
    await drag.moveBy(const Offset(0, 30));
    await tester.pump();
    await drag.moveBy(const Offset(0, 70));
    await tester.pump();
    expect(sheetController.value, lessThan(1.0));
    expect(sheetController.value, greaterThan(0.5));

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();

    expect(find.text('半屏内容'), findsOneWidget);
    expect(sheetController.value, 1.0);

    // 清理测试手势后关闭弹层，确认后续交互正常。
    await drag.cancel();
    await tester.pumpAndSettle();
    await _backGesture(tester, 'commitBackGesture');
    expect(find.text('半屏内容'), findsNothing);
    sheetController.dispose();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('页面预测性返回拖拽中被系统失焦打断时，立即释放手势锁并恢复可导航', (tester) async {
    final navigation = AppNavigationController();
    final notices = AnnouncementController.test(
      fetch: ({etag, lastModified}) async =>
          const AnnouncementFetchResult(notModified: false, items: []),
    );
    final router = buildRouter(
      navigation: navigation,
      announcementController: notices,
      registry: AppRegistry([
        AppManifest(
          id: 'probe-detail',
          label: '测试详情',
          color: Colors.blue,
          entry: (_) => const Scaffold(body: Center(child: Text('详情内容'))),
        ),
      ]),
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      navigation.dispose();
      router.dispose();
      notices.dispose();
    });

    await tester.pumpWidget(
      MaterialApp.router(theme: appLightTheme(), routerConfig: router),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(AppGridItem, '测试详情'));
    await tester.pumpAndSettle();
    expect(find.text('详情内容'), findsOneWidget);

    expect(await _backGesture(tester, 'startBackGesture'), isTrue);
    await _backGesture(tester, 'updateBackGestureProgress', progress: 0.4);
    expect(navigation.gestureInProgress, isTrue);

    // 模拟系统截屏/悬浮窗打断且未补发 cancelBackGesture。
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pumpAndSettle();
    expect(navigation.gestureInProgress, isFalse);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(navigation.gestureInProgress, isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('宽屏双栏下底部弹层均走标准系统返回，真实课表入口弹层不穿透底层页', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 900);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final controller = TimetableController.instance;
    final originalClock = TimetableController.clock;
    final originalBinding = TimetableController.bindingCheck;
    final directory = Directory.systemTemp.createTempSync('app-bottom-sheet-');
    TimetableStore.debugDirectory = directory;
    TimetableController.clock = () => DateTime(2026, 11, 16, 8);
    TimetableController.bindingCheck = () async => false;
    controller.debugReset();
    controller.debugSetSnapshot(
      TimetableSnapshot(
        courses: const [
          Course(
            id: 'c1',
            name: '示例课程',
            slots: [
              CourseSlot(
                day: 1,
                startNode: 1,
                endNode: 2,
                weeks: '11111111111111111111',
                location: '明德楼 A101',
              ),
            ],
          ),
        ],
        periods: TimetableController.defaultPeriods(),
        settings: TimetableSettings(termStartDate: DateTime(2026, 11, 2)),
      ),
    );
    addTearDown(() {
      TimetableStore.debugDirectory = null;
      TimetableController.clock = originalClock;
      TimetableController.bindingCheck = originalBinding;
      controller.debugReset();
      directory.deleteSync(recursive: true);
    });

    final navigation = AppNavigationController();
    final notices = AnnouncementController.test(
      fetch: ({etag, lastModified}) async =>
          const AnnouncementFetchResult(notModified: false, items: []),
    );
    final router = buildRouter(
      navigation: navigation,
      announcementController: notices,
      registry: AppRegistry([
        timetableManifest,
        AppManifest(
          id: 'study-probe',
          label: '学习测试',
          color: Colors.blue,
          showInHomeGrid: false,
          entry: (_) => const SizedBox.shrink(),
          studyCard: StudyCardContribution(
            builder: (_) => Builder(
              builder: (context) => TextButton(
                onPressed: () {
                  showAppModalBottomSheet<void>(
                    context: context,
                    useRootNavigator: false,
                    builder: (_) =>
                        const SizedBox(height: 160, child: Text('右栏弹层')),
                  );
                },
                child: const Text('打开右栏弹层'),
              ),
            ),
            order: 0,
          ),
        ),
      ]),
    );
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      navigation.dispose();
      router.dispose();
      notices.dispose();
    });

    await tester.pumpWidget(
      MaterialApp.router(theme: appLightTheme(), routerConfig: router),
    );
    await tester.pumpAndSettle();

    // 在右栏打开一个局部底部弹层，然后切到左栏。
    await tester.tap(find.text('打开右栏弹层'));
    await tester.pumpAndSettle();
    expect(find.text('右栏弹层'), findsOneWidget);

    await tester.tap(find.widgetWithText(AppGridItem, '课表'));
    await tester.pumpAndSettle();
    expect(navigation.activeIndex, 0);

    // 左栏课表切换弹层：不接管预测性返回，提交返回直接收起，右栏弹层不受影响。
    await tester.tap(
      find.byKey(const Key('timetable_schedule_switcher_button')),
    );
    await tester.pumpAndSettle();
    expect(find.text('切换周数与课表'), findsOneWidget);
    expect(await _backGesture(tester, 'startBackGesture'), isFalse);
    await _backGesture(tester, 'commitBackGesture');
    expect(find.text('切换周数与课表'), findsNothing);
    expect(find.text('右栏弹层'), findsOneWidget);

    // 真实课程格点击打开课程详情弹层：提交系统返回直接走标准关闭且不穿透底层课表页。
    await tester.tap(find.text('示例课程').first);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('course_detail_title')), findsOneWidget);
    expect(await _backGesture(tester, 'startBackGesture'), isFalse);
    await _backGesture(tester, 'commitBackGesture');
    expect(find.byKey(const Key('course_detail_title')), findsNothing);
    expect(
      find.byKey(const Key('timetable_schedule_switcher_button')),
      findsOneWidget,
    );

    // 切回右栏后，右栏弹层同样按标准系统返回关闭。
    navigation.interact(1);
    await tester.pumpAndSettle();
    expect(await _backGesture(tester, 'startBackGesture'), isFalse);
    await _backGesture(tester, 'commitBackGesture');
    expect(find.text('右栏弹层'), findsNothing);
    expect(find.byType(StudyPage), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
