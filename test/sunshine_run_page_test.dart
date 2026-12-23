import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:nuist_sta_app/core/app_manifest.dart';
import 'package:nuist_sta_app/core/theme.dart';
import 'package:nuist_sta_app/mini_apps/sunshine_run/sunshine_run_controller.dart';
import 'package:nuist_sta_app/mini_apps/sunshine_run/sunshine_run_home_card.dart';
import 'package:nuist_sta_app/mini_apps/sunshine_run/sunshine_run_models.dart';
import 'package:nuist_sta_app/mini_apps/sunshine_run/sunshine_run_page.dart';
import 'package:nuist_sta_app/mini_apps/sunshine_run/sunshine_run_store.dart';

SunshineRunController _controller({
  SunshineRunState? initial,
  bool saveFails = false,
}) => SunshineRunController.forTesting(
  read: () async =>
      SunshineRunStoreReadResult(state: initial ?? SunshineRunState.initial()),
  save: (_, {bool replaceCorrupt = false}) async => !saveFails,
);

Future<void> _pumpPage(
  WidgetTester tester,
  SunshineRunController controller, {
  ThemeMode mode = ThemeMode.light,
  double width = 390,
  double scale = 1,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = Size(width, 844);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.view.resetPhysicalSize);
  await controller.ensureStarted();
  await tester.pumpWidget(
    MaterialApp(
      theme: appLightTheme(),
      darkTheme: appDarkTheme(),
      themeMode: mode,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: SunshineRunPage(controller: controller),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _show(WidgetTester tester, Finder finder) async {
  if (finder.evaluate().isEmpty) {
    final scrollable = find.byType(Scrollable).first;
    final position = tester.state<ScrollableState>(scrollable).position;
    position.jumpTo(position.minScrollExtent);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      finder,
      250,
      scrollable: scrollable,
      maxScrolls: 50,
    );
  }
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await _show(tester, finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('实际活动增减、批量修改与自定义活动增删改、撤销', (tester) async {
    final controller = _controller();
    addTearDown(controller.dispose);
    await _pumpPage(tester, controller);
    expect(controller.state.grade, 2);
    expect(find.text('满分 48 次 · 晨跑 15 次'), findsOneWidget);

    for (final activity in kSunshineRunActivities) {
      await _tap(tester, find.byKey(ValueKey('sunshine-plus-${activity.id}')));
    }
    expect(controller.result.total, 6);
    expect(controller.result.morning, 5);
    await _tap(
      tester,
      find.byKey(const ValueKey('sunshine-minus-fluorescent')),
    );
    expect(controller.result.total, 4);
    await _tap(tester, find.byKey(const ValueKey('sunshine-count-morning')));
    await _tap(tester, find.widgetWithText(TextButton, '+5 场'));
    await _tap(tester, find.widgetWithText(FilledButton, '保存'));
    expect(controller.state.activities['morning'], 6);
    expect(controller.result.total, 9);

    await _tap(tester, find.byKey(const ValueKey('sunshine-add-custom')));
    await tester.enterText(
      find.byKey(const ValueKey('sunshine-custom-name')),
      '健身操',
    );
    await tester.enterText(
      find.byKey(const ValueKey('sunshine-custom-total')),
      '3',
    );
    await tester.enterText(
      find.byKey(const ValueKey('sunshine-custom-morning')),
      '2',
    );
    await tester.enterText(
      find.byKey(const ValueKey('sunshine-custom-count')),
      '4',
    );
    await _tap(tester, find.widgetWithText(FilledButton, '添加'));
    expect(controller.result.total, 21);

    await _tap(tester, find.byTooltip('修改健身操设置'));
    await tester.enterText(
      find.byKey(const ValueKey('sunshine-custom-total')),
      '4',
    );
    await _tap(tester, find.widgetWithText(FilledButton, '保存'));
    expect(controller.result.total, 25);

    await _tap(tester, find.byTooltip('删除健身操'));
    expect(controller.state.customActivities, isEmpty);
    await _tap(tester, find.widgetWithText(SnackBarAction, '撤销'));
    expect(controller.state.customActivities.single.label, '健身操');
  });

  testWidgets('半免与全免互斥取消；保存失败仍计算并提示重试', (tester) async {
    final controller = _controller(
      initial: SunshineRunState.initial().withBaseline(15, 15),
    );
    addTearDown(controller.dispose);
    await _pumpPage(tester, controller);
    await _tap(tester, find.widgetWithText(TextButton, '半免 50%'));
    expect(controller.state.exemption, SunshineRunExemption.half);
    expect(controller.result.status, SunshineRunStatus.passed);
    await _tap(tester, find.widgetWithText(TextButton, '全免 100%'));
    expect(controller.state.exemption, SunshineRunExemption.full);
    expect(controller.result.percentage, 100);
    await _tap(tester, find.widgetWithText(TextButton, '全免 100%'));
    expect(controller.state.exemption, SunshineRunExemption.none);
    expect(controller.result.status, SunshineRunStatus.incomplete);

    await tester.pumpWidget(const SizedBox.shrink());
    final failingController = _controller(saveFails: true);
    addTearDown(failingController.dispose);
    await _pumpPage(tester, failingController);
    await _tap(tester, find.byKey(const ValueKey('sunshine-plus-regular')));
    expect(failingController.result.total, 1);
    await _show(tester, find.text('重试保存'));
    expect(find.text('重试保存'), findsOneWidget);
    expect(find.text('修改已用于当前计算，但本次未保存。'), findsOneWidget);
  });

  testWidgets('320px 两倍字号及键盘弹层均可滚动访问且无溢出', (tester) async {
    final controller = _controller(
      initial: SunshineRunState.initial().withBaseline(48, 14),
    );
    addTearDown(controller.dispose);
    await _pumpPage(
      tester,
      controller,
      mode: ThemeMode.dark,
      width: 320,
      scale: 2,
    );
    expect(tester.takeException(), isNull);
    await _tap(tester, find.widgetWithText(TextButton, '半免 50%'));
    expect(tester.takeException(), isNull);
    await _tap(tester, find.byKey(const ValueKey('sunshine-add-custom')));
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('sunshine-custom-total')),
      '1',
    );
    await tester.enterText(
      find.byKey(const ValueKey('sunshine-custom-morning')),
      '2',
    );
    await _tap(tester, find.widgetWithText(FilledButton, '添加'));
    expect(controller.state.customActivities, isEmpty);
    expect(tester.takeException(), isNull);
    await _tap(tester, find.widgetWithText(TextButton, '取消'));
    expect(tester.takeException(), isNull);
    await _tap(tester, find.byKey(const ValueKey('sunshine-rules')));
    await _tap(tester, find.widgetWithText(FilledButton, '知道了'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('首页卡片 2×2 与 4×2 展示状态流转，点击跳转阳光跑详情页', (tester) async {
    final controller = _controller(
      initial: SunshineRunState.initial().withBaseline(24, 12),
    );
    addTearDown(controller.dispose);
    await controller.ensureStarted();

    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: [
                  SizedBox.square(
                    dimension: 173,
                    child: SunshineRunHomeCard(
                      controller: controller,
                      size: HomeCardSize.compact,
                    ),
                  ),
                  const SizedBox(height: 12),
                  SunshineRunHomeCard(
                    controller: controller,
                    size: HomeCardSize.full,
                  ),
                ],
              ),
            ),
          ),
        ),
        GoRoute(
          path: '/apps/sunshine-run',
          builder: (_, _) => const Scaffold(body: Text('已进入阳光跑详情')),
        ),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      MaterialApp.router(theme: appLightTheme(), routerConfig: router),
    );
    await tester.pumpAndSettle();

    expect(find.text('50%'), findsNWidgets(2));
    expect(find.text('进行中'), findsNWidgets(2));
    expect(find.text('差总 0 · 晨 3'), findsNothing);
    expect(find.text('距达标差 3 次晨跑'), findsOneWidget);
    expect(find.text('距达标还差 晨跑 3 次'), findsOneWidget);
    expect(find.text('大二 · 无减免'), findsOneWidget);

    await controller.toggleExemption(SunshineRunExemption.full);
    await tester.pumpAndSettle();
    expect(find.text('已全免'), findsNWidgets(2));
    expect(find.text('100%'), findsNWidgets(2));
    expect(find.text('免跑完成'), findsOneWidget);
    expect(find.text('总 24 次'), findsOneWidget);
    expect(find.text('晨 12 次'), findsOneWidget);
    expect(find.text('总 24/48'), findsNothing);
    expect(find.text('晨 12/15'), findsNothing);

    await tester.tap(find.byKey(const Key('sunshine_home_card_tap')).first);
    await tester.pumpAndSettle();
    expect(find.text('已进入阳光跑详情'), findsOneWidget);

    router.pop();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('sunshine_home_card_tap')).last);
    await tester.pumpAndSettle();
    expect(find.text('已进入阳光跑详情'), findsOneWidget);
  });

  testWidgets('首页卡片读取中与存储降级复用中性占位样式且不露出状态胶囊', (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      final pendingRead = Completer<SunshineRunStoreReadResult>();
      final restoringController = SunshineRunController.forTesting(
        read: () => pendingRead.future,
        save: (_, {bool replaceCorrupt = false}) async => true,
      );
      addTearDown(restoringController.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: appLightTheme(),
          home: Scaffold(
            body: Column(
              children: [
                SizedBox.square(
                  dimension: 173,
                  child: SunshineRunHomeCard(
                    controller: restoringController,
                    size: HomeCardSize.compact,
                  ),
                ),
                SunshineRunHomeCard(
                  controller: restoringController,
                  size: HomeCardSize.full,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('--'), findsNWidgets(2));
      expect(find.text('-- 次'), findsNWidgets(2));
      expect(find.text('正在恢复本机记录…'), findsOneWidget);
      expect(find.text('正在恢复本机跑步记录…'), findsOneWidget);
      expect(find.text('进行中'), findsNothing);

      pendingRead.complete(
        const SunshineRunStoreReadResult(
          warning: '本地跑步记录损坏，原文件已保留，当前计算仍可使用',
          corrupt: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('未保存'), findsNWidgets(2));
      expect(find.text('记录暂未保存 · 点此查看'), findsOneWidget);
      expect(find.text('本机记录暂未保存 · 点击进入详情页处理'), findsOneWidget);
      expect(find.text('进行中'), findsNothing);
      expect(find.text('已满分'), findsNothing);
      final cards = find.byKey(const Key('sunshine_home_card_tap'));
      final compactSemantics = tester.getSemantics(cards.first).label;
      final fullSemantics = tester.getSemantics(cards.last).label;
      expect(compactSemantics, contains('本机跑步记录暂未保存'));
      expect(compactSemantics, isNot(contains('正在读取本机跑步记录')));
      expect(fullSemantics, contains('本机跑步记录暂未保存'));
      expect(fullSemantics, isNot(contains('正在读取本机跑步记录')));
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('首页卡片 320px 两倍字号深色模式下双尺寸无溢出', (tester) async {
    final controller = _controller(
      initial: SunshineRunState.initial().withBaseline(48, 12),
    );
    addTearDown(controller.dispose);
    await controller.ensureStarted();

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      MaterialApp(
        theme: appDarkTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: SizedBox.square(
                    dimension: 138,
                    child: SunshineRunHomeCard(
                      controller: controller,
                      size: HomeCardSize.compact,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: 288,
                  child: SunshineRunHomeCard(
                    controller: controller,
                    size: HomeCardSize.full,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
