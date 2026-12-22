// 冒烟测试：注册表约束、首页宫格、小程序跳转、底部页签与点击反馈。

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:nuist_sta_app/app.dart';
import 'package:nuist_sta_app/core/app_manifest.dart';
import 'package:nuist_sta_app/core/app_registry.dart';
import 'package:nuist_sta_app/core/home/home_card_layout_store.dart';
import 'package:nuist_sta_app/core/layout/app_pane_layout.dart';
import 'package:nuist_sta_app/core/navigation/app_navigation.dart';
import 'package:nuist_sta_app/core/theme.dart';
import 'package:nuist_sta_app/core/theme_mode.dart';
import 'package:nuist_sta_app/core/predictive_back_setting.dart';
import 'package:nuist_sta_app/core/navigation/app_page.dart';
import 'package:nuist_sta_app/router.dart';
import 'package:nuist_sta_app/shell/announcement/announcement_api.dart';
import 'package:nuist_sta_app/shell/announcement/announcement_controller.dart';
import 'package:nuist_sta_app/shell/profile/settings/app_icon_page.dart';
import 'package:nuist_sta_app/mini_apps/registry.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_controller.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_models.dart';
import 'package:nuist_sta_app/mini_apps/pu/pu_controller.dart';
import 'package:nuist_sta_app/shell/announcement/announcement_sheet.dart';
import 'package:nuist_sta_app/shell/home/app_grid_item.dart';

Future<void> _pumpPhone(WidgetTester tester) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(390, 844);
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(const NuistApp());
}

Future<bool> _backGesture(
  WidgetTester tester,
  String method, {
  double progress = 0,
  int edge = 0,
  double touchY = 300,
}) async {
  ByteData? response;
  const codec = StandardMethodCodec();
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/backgesture',
    codec.encodeMethodCall(
      MethodCall(method, {
        'touchOffset': [edge == 0 ? 5.0 : 385.0, touchY],
        'progress': progress,
        'swipeEdge': edge,
      }),
    ),
    (data) => response = data,
  );
  final result = codec.decodeEnvelope(response!);
  return result == true;
}

Future<void> _openSettings(WidgetTester tester) async {
  await _pumpPhone(tester);
  await tester.tap(find.text('我的'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('设置'));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    await PuController.instance.ensureStarted();
  });

  testWidgets('调试页支持手动触发上课提醒和预测返回', (tester) async {
    await _openSettings(tester);
    await tester.ensureVisible(find.text('调试环境'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('调试环境'));
    await tester.pumpAndSettle();
    expect(find.text('数据来源'), findsOneWidget);
    expect(await _backGesture(tester, 'startBackGesture'), isTrue);
    await _backGesture(tester, 'updateBackGestureProgress', progress: 0.6);
    await _backGesture(tester, 'cancelBackGesture');
    await tester.pumpAndSettle();
    final original = AppThemeMode.instance.value;
    addTearDown(() => AppThemeMode.instance.value = original);
    AppThemeMode.instance.value = ThemeMode.dark;
    tester.view.physicalSize = const Size(320, 720);
    await tester.pumpAndSettle();
    const channel = MethodChannel('nuist/debug');
    final messenger = tester.binding.defaultBinaryMessenger;
    var sent = false;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'canNotify') return true;
      sent =
          call.method == 'notify' && call.arguments['type'] == 'classReminder';
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final button = find.text('在本机发送');
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(sent, isTrue);
    expect(tester.takeException(), isNull);
    expect(await _backGesture(tester, 'startBackGesture'), isTrue);
    await _backGesture(tester, 'updateBackGestureProgress', progress: 1);
    await _backGesture(tester, 'commitBackGesture');
    await tester.pumpAndSettle();
    expect(find.text('数据来源'), findsNothing);
    expect(find.text('诊断与日志'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('详情覆盖底栏时主页面位置保持不变，取消和完成后底栏可用', (tester) async {
    await _pumpPhone(tester);
    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();
    final baseTitle = find.text('统一门户', skipOffstage: false);
    final basePosition = tester.getTopLeft(baseTitle);
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    expect(find.text('首页').hitTestable(), findsNothing);
    expect(tester.getTopLeft(baseTitle), basePosition);
    expect(await _backGesture(tester, 'startBackGesture'), isTrue);
    await _backGesture(tester, 'updateBackGestureProgress', progress: 0.7);
    await tester.pump();
    expect(tester.getTopLeft(baseTitle), basePosition);
    await _backGesture(tester, 'cancelBackGesture');
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(baseTitle), basePosition);
    expect(await _backGesture(tester, 'startBackGesture'), isTrue);
    await _backGesture(tester, 'updateBackGestureProgress', progress: 1);
    await _backGesture(tester, 'commitBackGesture');
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(baseTitle), basePosition);
    await tester.tap(find.text('首页'));
    await tester.pumpAndSettle();
    expect(find.text('NUIST++'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('高密度屏幕按手指的逻辑位置缩小，取消后恢复可点击', (tester) async {
    await _openSettings(tester);
    tester.view.devicePixelRatio = 3;
    tester.view.physicalSize = const Size(1170, 2532);
    await tester.pumpAndSettle();
    final title = find.text('深色模式');
    final original = Rect.fromPoints(
      tester.getTopLeft(title),
      tester.getBottomRight(title),
    );
    expect(await _backGesture(tester, 'startBackGesture', touchY: 900), isTrue);
    await _backGesture(
      tester,
      'updateBackGestureProgress',
      progress: 0.7,
      touchY: 1800,
    );
    await tester.pump();
    final preview = Rect.fromPoints(
      tester.getTopLeft(title),
      tester.getBottomRight(title),
    );
    final scale = preview.width / original.width;
    // 缩放围绕起手位置：该逻辑坐标点在变换前后应保持同一高度。
    expect(preview.top + (300 - original.top) * scale, closeTo(300, 0.01));
    await _backGesture(tester, 'cancelBackGesture');
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(title), original.topLeft);
    await tester.tap(find.byKey(const Key('settings_app_icon')));
    await tester.pumpAndSettle();
    expect(find.text('内置图标'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('重复起手与连续取消不会遗留导航冻结', (tester) async {
    await _openSettings(tester);
    final navigator = Navigator.of(tester.element(find.text('深色模式')));
    for (var i = 0; i < 3; i++) {
      expect(await _backGesture(tester, 'startBackGesture'), isTrue);
      await _backGesture(tester, 'updateBackGestureProgress', progress: 0.5);
      expect(await _backGesture(tester, 'startBackGesture'), isTrue);
      await _backGesture(tester, 'updateBackGestureProgress', progress: 0);
      await _backGesture(tester, 'cancelBackGesture');
      await tester.pumpAndSettle();
      expect(navigator.userGestureInProgress, isFalse);
    }
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    await tester.tap(find.text('首页'));
    await tester.pumpAndSettle();
    expect(find.text('NUIST++'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('手势期间被真实图标页面盖住后取消，设置恢复完整状态', (tester) async {
    await _openSettings(tester);
    final title = find.text('深色模式');
    final original = tester.getTopLeft(title);
    final route = ModalRoute.of(tester.element(title))!;
    final navigator = route.navigator!;
    expect(await _backGesture(tester, 'startBackGesture'), isTrue);
    await _backGesture(tester, 'updateBackGestureProgress', progress: 0.5);
    navigator.push(AppPageRoute<void>(builder: (_) => const AppIconPage()));
    await tester.pumpAndSettle();
    await _backGesture(tester, 'cancelBackGesture');
    await tester.pumpAndSettle();
    expect(navigator.userGestureInProgress, isFalse);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(route.isCurrent, isTrue);
    expect(route.animation!.value, 1);
    expect(tester.getTopLeft(title), original);
    await tester.tap(find.byKey(const Key('settings_app_icon')));
    await tester.pumpAndSettle();
    expect(find.text('内置图标'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('手势中的页面被移除，即使没有结束通知也释放导航', (tester) async {
    await _openSettings(tester);
    final route = ModalRoute.of(tester.element(find.text('深色模式')))!;
    final navigator = route.navigator!;
    expect(await _backGesture(tester, 'startBackGesture'), isTrue);
    await _backGesture(tester, 'updateBackGestureProgress', progress: 0.5);
    GoRouter.of(tester.element(find.text('深色模式'))).go('/profile');
    await tester.pumpAndSettle();
    expect(navigator.userGestureInProgress, isFalse);
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    expect(find.text('深色模式'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('系统取消先回报零进度后仍释放导航并允许再次进入', (tester) async {
    await _openSettings(tester);
    final route = ModalRoute.of(tester.element(find.text('深色模式')))!;
    final navigator = route.navigator!;
    expect(await _backGesture(tester, 'startBackGesture'), isTrue);
    await _backGesture(tester, 'updateBackGestureProgress', progress: 0.5);
    await tester.pump();
    await _backGesture(tester, 'updateBackGestureProgress', progress: 0);
    await tester.pump();
    await _backGesture(tester, 'cancelBackGesture');
    await tester.pumpAndSettle();
    expect(navigator.userGestureInProgress, isFalse);
    await tester.tap(find.byKey(const Key('settings_app_icon')));
    await tester.pumpAndSettle();
    expect(find.text('内置图标'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  test('小程序注册表 id 全局唯一且入口完整', () {
    final ids = appRegistry.apps.map((m) => m.id).toList();
    expect(ids.toSet().length, ids.length, reason: 'id 重复会导致路由 /apps/:id 冲突');
    for (final m in appRegistry.byId.values) {
      expect(
        (m.entry == null) != (m.url == null),
        isTrue,
        reason: '${m.id} 必须恰好提供 entry（原生）或 url（H5）之一',
      );
    }
  });

  testWidgets('首页宫格、学习页卡片与我的页核心入口展示', (WidgetTester tester) async {
    await _pumpPhone(tester);

    expect(find.text('NUIST++'), findsOneWidget);
    expect(find.text('信息公告'), findsNWidgets(2));
    expect(find.text('今日课表'), findsOneWidget);
    expect(find.text('课表'), findsOneWidget);
    expect(find.text('校园地图'), findsOneWidget);
    expect(find.text('小公交'), findsOneWidget);
    expect(find.text('空教室'), findsOneWidget);
    expect(find.text('首页'), findsOneWidget);
    expect(find.text('我的'), findsOneWidget);
    expect(find.text('学习通作业'), findsOneWidget);
    expect(find.text('第二课堂 PU'), findsOneWidget);
    expect(find.byType(AppGridItem), findsNWidgets(12));

    await tester.tap(find.text('学习'));
    await tester.pumpAndSettle();
    for (final label in const [
      '本学期',
      '学业概览',
      '成绩查询',
      '双创学分',
      '劳动积分',
      '第二课堂 PU',
    ]) {
      expect(find.text(label), findsOneWidget);
    }

    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();
    expect(find.text('统一门户'), findsOneWidget);
    expect(find.text('点击登录'), findsNothing);
    for (final label in ['设置', '关于']) {
      expect(find.text(label), findsOneWidget);
    }
  });

  testWidgets('点击校园地图或空教室进入全屏小程序页（无底部页签）', (WidgetTester tester) async {
    await _pumpPhone(tester);

    final map = find.text('校园地图');
    await tester.ensureVisible(map);
    await tester.pumpAndSettle();
    await tester.tap(map);
    await tester.pumpAndSettle();

    expect(find.byType(TextField), findsOneWidget);
    expect(find.byTooltip('地图图层'), findsOneWidget);
    expect(find.byType(BottomNavigationBar), findsNothing);
  });

  testWidgets('点击体测成绩先弹提示，取消后留在首页', (WidgetTester tester) async {
    await _pumpPhone(tester);

    final entry = find.text('体测成绩');
    await tester.ensureVisible(entry);
    await tester.pumpAndSettle();
    await tester.tap(entry);
    await tester.pumpAndSettle();

    expect(find.text('体测成绩查询说明'), findsOneWidget);
    expect(find.text('继续'), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    expect(find.text('体测成绩查询说明'), findsNothing);
    expect(find.text('NUIST++'), findsOneWidget);
    expect(find.text('体测成绩'), findsOneWidget);
  });

  testWidgets('PU 未登录入口提示账号为学号，取消后留在首页', (tester) async {
    await _pumpPhone(tester);
    final entry = find.byWidgetPredicate(
      (widget) => widget is AppGridItem && widget.app.id == 'pu',
    );
    await tester.ensureVisible(entry);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(
        find.descendant(
          of: entry,
          matching: find.byIcon(Icons.school_outlined),
        ),
      );
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pumpAndSettle();

    expect(find.text('首次使用需登录 PU，账号为学号。'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('PU 登录'), findsNothing);
    expect(find.text('NUIST++'), findsOneWidget);
  });

  testWidgets('Windows 双栏整理保留单份公告，拖动尺寸、换栏并在窄窗还原', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1440, 1200);
    addTearDown(tester.view.reset);
    final store = HomeCardLayoutStore.windows;
    store.resetForTest();
    addTearDown(store.resetForTest);
    await tester.pumpWidget(const NuistApp());
    await tester.pumpAndSettle();
    final edit = find.byKey(const Key('home_edit_cards_button'));
    await tester.ensureVisible(edit);
    await tester.tap(edit);
    await tester.pumpAndSettle();
    expect(find.text('订阅公告'), findsOneWidget);
    final handle = find.byKey(const ValueKey('resize:home:electricity'));
    await tester.ensureVisible(handle);
    await tester.drag(handle, const Offset(-205, 100));
    await tester.pumpAndSettle();
    final from = find.byKey(const ValueKey('move:home:bulletin'));
    final to = find.byKey(const ValueKey('move:home:timetable'));
    await tester.dragFrom(
      tester.getCenter(from),
      tester.getCenter(to) - tester.getCenter(from),
    );
    await tester.pumpAndSettle();
    await tester.drag(
      find.byKey(const Key('windows_pane_divider')),
      const Offset(-98, 0),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('home_edit_fab_save')));
    await tester.pumpAndSettle();
    final saved = store.value.windows;
    final electricity = saved.slots.singleWhere(
      (s) => s.id == 'home:electricity',
    );
    expect(electricity.height, greaterThan(150));
    expect(electricity.span, 1);
    expect(
      saved.slots.singleWhere((s) => s.id == 'home:bulletin').right,
      isFalse,
    );
    expect(saved.split, isNotNull);
    tester.view.physicalSize = const Size(760, 760);
    await tester.pumpAndSettle();
    expect(find.text('订阅公告'), findsOneWidget);
    tester.view.physicalSize = const Size(1440, 1200);
    await tester.pumpAndSettle();
    expect(store.value.windows, saved);
    await tester.ensureVisible(edit);
    await tester.tap(edit);
    await tester.pumpAndSettle();
    await tester.ensureVisible(handle);
    await tester.tap(handle);
    await tester.pump(const Duration(milliseconds: 75));
    await tester.tap(handle);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('home_edit_fab_save')));
    await tester.pumpAndSettle();
    expect(
      store.value.windows.slots
          .singleWhere((s) => s.id == 'home:electricity')
          .height,
      0,
    );
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Windows 大字号下从顶栏整理、隐藏和恢复服务，窄窗内继续保存', (tester) async {
    final store = HomeCardLayoutStore.windows;
    store.resetForTest();
    addTearDown(store.resetForTest);
    tester.view.devicePixelRatio = 1.25;
    tester.view.physicalSize = const Size(1280, 960);
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 1.4;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(const NuistApp());
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('整理卡片'));
    await tester.pumpAndSettle();
    final hide = find.byTooltip('隐藏服务 空教室');
    await tester.ensureVisible(hide);
    await tester.tap(hide);
    await tester.pumpAndSettle();
    expect(find.text('空教室'), findsNothing);
    await tester.tap(find.byKey(const Key('home_edit_fab_add')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('服务 · 空教室'));
    await tester.pumpAndSettle();
    expect(find.text('空教室'), findsOneWidget);
    tester.view.physicalSize = const Size(900, 900);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('home_edit_fab_save')));
    await tester.pumpAndSettle();
    expect(store.value.hiddenGridIds, isEmpty);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Windows 从两栏详情返回时不露出单栏概览，保留自定义分隔线', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1360, 950);
    addTearDown(tester.view.reset);
    final store = HomeCardLayoutStore.windows;
    store.resetForTest();
    addTearDown(store.resetForTest);
    addTearDown(() => AppThemeMode.instance.resetForTest());
    await tester.pumpWidget(const NuistApp());
    await tester.pumpAndSettle();
    final divider = find.byKey(const Key('windows_pane_divider'));
    await tester.drag(divider, const Offset(-75, 0));
    await tester.pumpAndSettle();
    final home = find.text('校园服务');
    final study = find.text('学业概览');
    double paneWidth(Finder finder) =>
        MediaQuery.sizeOf(tester.element(finder)).width;
    final leftWidth = paneWidth(home);
    final rightWidth = paneWidth(study);

    Future<void> backToOverview(Finder back) async {
      expect(divider, findsNothing);
      await tester.tap(back);
      // 检查退场中的每一帧，单独等待动画结束会漏掉全宽首页闪现。
      await tester.pump();
      for (var frame = 0; frame < 30; frame++) {
        expect(home, findsOneWidget, reason: '第 $frame 帧缺少首页栏');
        expect(study, findsOneWidget, reason: '第 $frame 帧缺少学习栏');
        expect(paneWidth(home), closeTo(leftWidth, 0.01));
        expect(paneWidth(study), closeTo(rightWidth, 0.01));
        expect(divider, findsOneWidget);
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pumpAndSettle();
      expect(find.text('校园概览'), findsOneWidget);
      expect(home.hitTestable(), findsOneWidget);
      expect(study.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    }

    await tester.tap(find.text('空教室'));
    await tester.pumpAndSettle();
    await backToOverview(find.byType(BackButton));

    await tester.tap(find.byTooltip('切换深色'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('订阅公告'));
    await tester.pumpAndSettle();
    await backToOverview(find.byKey(const Key('desktop_toolbar_back')));

    // 从第二级详情先回到考试列表，只有退出列表时才恢复双栏。
    await tester.tap(find.text('考试安排').first);
    await tester.pumpAndSettle();
    final settings = find.byKey(const Key('exams_page_settings_button'));
    await tester.tap(settings);
    await tester.pumpAndSettle();
    expect(find.text('考试安排设置'), findsOneWidget);
    await tester.tap(find.byKey(const Key('desktop_toolbar_back')));
    await tester.pump();
    expect(divider, findsNothing);
    await tester.pumpAndSettle();
    expect(settings.hitTestable(), findsOneWidget);
    await backToOverview(find.byType(BackButton));
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('Windows 桌面切换主题、打开设置并在窗口缩放后返回概览', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1920, 720);
    addTearDown(tester.view.reset);
    addTearDown(() => AppThemeMode.instance.resetForTest());
    await tester.pumpWidget(const NuistApp());
    await tester.pumpAndSettle();
    expect(find.text('校园概览'), findsOneWidget);
    final emptyClassroomEntry = find.text('空教室');
    await tester.ensureVisible(emptyClassroomEntry);
    await tester.pumpAndSettle();
    await tester.tap(emptyClassroomEntry);
    await tester.pumpAndSettle();
    final classroom = find.text('空教室');
    expect(
      MediaQuery.sizeOf(tester.element(classroom)).width,
      AppPaneLayout.desktopMaxWidth,
    );
    expect(
      find.byKey(const Key('desktop_toolbar_back')).hitTestable(),
      findsOneWidget,
    );
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byTooltip('刷新概览').hitTestable(), findsOneWidget);
    await tester.tap(find.byTooltip('切换深色'));
    await tester.pumpAndSettle();
    expect(AppThemeMode.instance.value, ThemeMode.dark);
    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    final themeMode = find.byKey(const Key('settings_theme_mode'));
    expect(
      MediaQuery.sizeOf(tester.element(themeMode)).width,
      AppPaneLayout.desktopMaxWidth,
    );
    tester.view.physicalSize = const Size(800, 640);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('settings_theme_mode')), findsOneWidget);
    // 窄屏窗口（< 840dp）仍保留桌面顶栏，切为首页/学习/我的三标签。
    expect(find.text('学习'), findsOneWidget);
    tester.view.physicalSize = const Size(1120, 720);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('desktop_toolbar_back')).hitTestable(),
      findsOneWidget,
    );
    await tester.tap(find.text('概览'));
    await tester.pumpAndSettle();
    expect(find.text('校园概览'), findsOneWidget);
    expect(find.byTooltip('切换浅色'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  testWidgets('我的页进入设置并切换深色模式', (WidgetTester tester) async {
    addTearDown(() => AppThemeMode.instance.value = ThemeMode.system);
    await _pumpPhone(tester);

    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();

    final dropdown = find.byKey(const Key('settings_theme_mode'));
    Finder option(String label) => find.descendant(
      of: find.byType(MiuixPopupHost),
      matching: find.text(label),
    );

    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    for (final label in ['跟随系统', '浅色', '深色']) {
      expect(option(label), findsOneWidget);
    }

    await tester.tap(option('深色'));
    await tester.pumpAndSettle();
    expect(AppThemeMode.instance.value, ThemeMode.dark);
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.dark,
    );
    expect(Theme.of(tester.element(dropdown)).brightness, Brightness.dark);

    await tester.tap(dropdown);
    await tester.pumpAndSettle();
    await tester.tap(option('浅色'));
    await tester.pumpAndSettle();
    expect(AppThemeMode.instance.value, ThemeMode.light);
    expect(Theme.of(tester.element(dropdown)).brightness, Brightness.light);
  });

  testWidgets('深色模式下从首页打开图书馆并取消、完成预测性返回', (tester) async {
    addTearDown(() => AppThemeMode.instance.value = ThemeMode.system);
    tester.view.physicalSize = const Size(400, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    AppThemeMode.instance.value = ThemeMode.dark;
    await tester.pumpWidget(const NuistApp());
    await tester.ensureVisible(find.text('图书馆'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('图书馆'));
    await tester.pumpAndSettle();

    final context = tester.element(find.text('馆藏查询'));
    final route = ModalRoute.of(context)! as PageRoute;
    expect(Theme.of(context).brightness, Brightness.dark);
    expect(find.text('我的借阅'), findsOneWidget);
    Future<void> gesture(String method, [double progress = 0]) async {
      ByteData? response;
      const codec = StandardMethodCodec();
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
    expect(route.popGestureInProgress, isTrue);
    await gesture('cancelBackGesture');
    expect(route.isCurrent, isTrue);
    expect(find.text('馆藏查询'), findsOneWidget);
    expect(find.text('首页'), findsNothing);

    await gesture('startBackGesture');
    await gesture('updateBackGestureProgress', 0.4);
    await gesture('commitBackGesture');
    expect(find.text('馆藏查询'), findsNothing);
    expect(find.text('NUIST++'), findsOneWidget);
    expect(find.text('首页'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('路由和直接推入的页面支持预测性返回及取消', (tester) async {
    addTearDown(() => AppThemeMode.instance.value = ThemeMode.system);
    AppThemeMode.instance.value = ThemeMode.light;
    await _pumpPhone(tester);
    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();

    final context = tester.element(find.text('深色模式'));
    final settingsRoute = ModalRoute.of(context)! as PageRoute;
    final navigator = Navigator.of(context);
    expect(settingsRoute.popGestureEnabled, isTrue);
    expect(settingsRoute.isCurrent, isTrue);
    Future<void> gesture(String method, {double progress = 0}) async {
      ByteData? response;
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'flutter/backgesture',
        const StandardMethodCodec().encodeMethodCall(
          MethodCall(method, {
            'touchOffset': [5.0, 300.0],
            'progress': progress,
            'swipeEdge': 0,
          }),
        ),
        (data) => response = data,
      );
      expect(response, isNotNull, reason: method);
      final result = const StandardMethodCodec().decodeEnvelope(response!);
      if (method == 'startBackGesture') {
        expect(result, isTrue);
        expect(navigator.userGestureInProgress, isTrue);
      }
      await tester.pumpAndSettle();
    }

    await gesture('startBackGesture');
    await gesture('updateBackGestureProgress', progress: 0.4);
    expect(navigator.userGestureInProgress, isTrue);
    expect(settingsRoute.popGestureInProgress, isTrue);
    await gesture('cancelBackGesture');
    expect(navigator.userGestureInProgress, isFalse);
    expect(settingsRoute.isCurrent, isTrue);
    expect(find.text('深色模式'), findsOneWidget);

    final detailRoute = MaterialPageRoute<void>(
      builder: (_) => const Scaffold(body: Text('内部详情')),
    );
    navigator.push(detailRoute);
    await tester.pumpAndSettle();
    await gesture('startBackGesture');
    await gesture('updateBackGestureProgress', progress: 0.4);
    expect(detailRoute.popGestureInProgress, isTrue);
    await gesture('commitBackGesture');
    expect(find.text('内部详情'), findsNothing);
    expect(settingsRoute.isCurrent, isTrue);

    await gesture('startBackGesture');
    await gesture('updateBackGestureProgress', progress: 0.4);
    await gesture('commitBackGesture');
    expect(find.text('深色模式'), findsNothing);
    expect(find.text('统一门户'), findsOneWidget);
    expect(navigator.canPop(), isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('满进度返回从松手位置继续退场，收尾期间不重复返回', (tester) async {
    await _openSettings(tester);
    final title = find.text('深色模式');
    final route = ModalRoute.of(tester.element(title))! as PageRoute;
    final navigator = route.navigator!;
    final origin = tester.getTopLeft(title);
    final originalBounds = Rect.fromPoints(
      tester.getTopLeft(title),
      tester.getBottomRight(title),
    );

    expect(
      await _backGesture(tester, 'startBackGesture', progress: 0.2),
      isTrue,
    );
    await tester.pump();
    final start = tester.getTopLeft(title);
    expect(start.dx, greaterThan(origin.dx));
    await _backGesture(
      tester,
      'updateBackGestureProgress',
      progress: 1,
      touchY: 600,
    );
    await tester.pump();
    final released = tester.getTopLeft(title);
    final releasedBounds = Rect.fromPoints(
      released,
      tester.getBottomRight(title),
    );
    expect(released.dx, greaterThan(start.dx));
    expect(releasedBounds.width, lessThan(originalBounds.width));
    await _backGesture(
      tester,
      'updateBackGestureProgress',
      progress: 1,
      touchY: 100,
    );
    await tester.pump();
    expect(tester.getTopLeft(title), released);

    await _backGesture(tester, 'commitBackGesture');
    await tester.pump();
    expect(find.text('深色模式'), findsOneWidget);
    expect(tester.getTopLeft(title).dx, closeTo(released.dx, 0.001));
    expect(tester.getTopLeft(title).dy, closeTo(released.dy, 0.001));
    expect(find.text('首页'), findsOneWidget);
    expect(navigator.userGestureInProgress, isTrue);
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.getTopLeft(title).dx, greaterThan(released.dx));
    final settlingBounds = Rect.fromPoints(
      tester.getTopLeft(title),
      tester.getBottomRight(title),
    );
    expect(settlingBounds.width, closeTo(releasedBounds.width, 0.001));
    expect(await _backGesture(tester, 'startBackGesture'), isTrue);
    await _backGesture(tester, 'commitBackGesture');
    await tester.pumpAndSettle();
    expect(title, findsNothing);
    expect(navigator.userGestureInProgress, isFalse);
    expect(find.text('统一门户'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('右边缘返回取消后恢复原位，点击返回仍使用默认方向', (tester) async {
    await _openSettings(tester);
    final title = find.text('深色模式');
    final route = ModalRoute.of(tester.element(title))!;
    final origin = tester.getTopLeft(title);
    expect(await _backGesture(tester, 'startBackGesture', edge: 1), isTrue);
    await _backGesture(
      tester,
      'updateBackGestureProgress',
      progress: 0.4,
      edge: 1,
    );
    await tester.pump();
    final dragged = tester.getTopLeft(title);
    expect(dragged, isNot(origin));
    await _backGesture(tester, 'cancelBackGesture');
    await tester.pump();
    expect(tester.getTopLeft(title).dx, closeTo(dragged.dx, 0.001));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(title), origin);
    expect(route.navigator!.userGestureInProgress, isFalse);

    await tester.tap(find.byType(BackButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.getTopLeft(title).dx, greaterThan(origin.dx));
    await tester.pumpAndSettle();
    expect(title, findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('应用图标页返回设置的收尾期间，不启动设置页的第二次返回', (tester) async {
    await _openSettings(tester);
    await tester.tap(find.byKey(const Key('settings_app_icon')));
    await tester.pumpAndSettle();
    final icon = find.text('内置图标');
    final navigator = Navigator.of(tester.element(icon));
    expect(await _backGesture(tester, 'startBackGesture'), isTrue);
    await _backGesture(tester, 'updateBackGestureProgress', progress: 0.4);
    await tester.pump();
    await _backGesture(tester, 'commitBackGesture');
    await tester.pump();
    expect(navigator.userGestureInProgress, isTrue);
    expect(await _backGesture(tester, 'startBackGesture'), isTrue);
    await tester.pumpAndSettle();
    expect(icon, findsNothing);
    expect(find.text('深色模式'), findsOneWidget);
    expect(navigator.userGestureInProgress, isFalse);
    expect(await _backGesture(tester, 'startBackGesture'), isTrue);
    await _backGesture(tester, 'cancelBackGesture');
    await tester.pumpAndSettle();
    expect(find.text('深色模式'), findsOneWidget);
    expect(navigator.userGestureInProgress, isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('深色页面从右边缘完成返回后再次打开，普通返回方向不残留', (tester) async {
    addTearDown(() => AppThemeMode.instance.value = ThemeMode.system);
    AppThemeMode.instance.value = ThemeMode.dark;
    await _openSettings(tester);
    final title = find.text('深色模式');
    expect(Theme.of(tester.element(title)).brightness, Brightness.dark);
    final origin = tester.getTopLeft(title);
    expect(await _backGesture(tester, 'startBackGesture', edge: 1), isTrue);
    await _backGesture(
      tester,
      'updateBackGestureProgress',
      progress: 1,
      edge: 1,
    );
    await tester.pump();
    final released = tester.getTopLeft(title);
    await _backGesture(tester, 'commitBackGesture');
    await tester.pump();
    expect(tester.getTopLeft(title).dx, closeTo(released.dx, 0.001));
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.getTopLeft(title).dx, greaterThan(released.dx));
    await tester.pumpAndSettle();

    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(title), origin);
    await tester.tap(find.byType(BackButton));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.getTopLeft(title).dx, greaterThan(origin.dx));
    await tester.pumpAndSettle();
    expect(title, findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('关闭预测性返回后普通页面进出仍水平移动', (tester) async {
    addTearDown(() => AppPredictiveBack.instance.value = true);
    AppPredictiveBack.instance.value = false;
    await _openSettings(tester);
    final title = find.text('深色模式');
    final origin = tester.getTopLeft(title);
    expect(await _backGesture(tester, 'startBackGesture'), isFalse);
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.getTopLeft(title).dx, greaterThan(origin.dx));
    await tester.pumpAndSettle();
    expect(title, findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('手势中途页面被其他操作返回后释放手势状态', (tester) async {
    await _openSettings(tester);
    final route = ModalRoute.of(tester.element(find.text('深色模式')))!;
    final navigator = route.navigator!;
    expect(await _backGesture(tester, 'startBackGesture'), isTrue);
    await _backGesture(tester, 'updateBackGestureProgress', progress: 0.4);
    await tester.pump();
    navigator.pop();
    await _backGesture(tester, 'commitBackGesture');
    await tester.pumpAndSettle();
    expect(navigator.userGestureInProgress, isFalse);
    expect(find.text('深色模式'), findsNothing);
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();
    expect(await _backGesture(tester, 'startBackGesture'), isTrue);
    await _backGesture(tester, 'cancelBackGesture');
    await tester.pumpAndSettle();
    expect(find.text('深色模式'), findsOneWidget);
    expect(navigator.userGestureInProgress, isFalse);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('窄屏直启点击首页铃铛遮罩覆盖底栏且不触发切换', (tester) async {
    addTearDown(() => AppThemeMode.instance.value = ThemeMode.system);
    AppThemeMode.instance.value = ThemeMode.dark;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.padding = const FakeViewPadding(top: 43, bottom: 24);
    tester.view.viewPadding = const FakeViewPadding(top: 43, bottom: 24);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const NuistApp());
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('公告'));
    await tester.pumpAndSettle();

    expect(find.byType(AnnouncementDialog), findsOneWidget);
    expect(
      tester.getSize(find.byType(ModalBarrier).last),
      const Size(390, 844),
    );
    expect(find.text('学习').hitTestable(), findsNothing);

    await tester.tapAt(tester.getCenter(find.text('学习')));
    await tester.pumpAndSettle();

    expect(find.byType(AnnouncementDialog), findsNothing);
    expect(find.text('NUIST++'), findsOneWidget);
    expect(find.text('本学期'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('详情退场露出保留的底栏，退场结束后可切换页签', (tester) async {
    await _pumpPhone(tester);
    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('设置'));
    await tester.pumpAndSettle();

    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('首页'), findsOneWidget);
    await tester.pumpAndSettle();
    await tester.tap(find.text('学习'));
    await tester.pumpAndSettle();
    expect(find.text('本学期'), findsOneWidget);

    await tester.tap(find.text('我的'));
    await tester.pumpAndSettle();
    expect(find.text('统一门户'), findsOneWidget);
    expect(find.text('深色模式'), findsNothing);
  });

  testWidgets('从首页进入课表后，底部提示使用已隐藏的页签区域并避开系统手势', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.padding = const FakeViewPadding(top: 43, bottom: 24);
    tester.view.viewPadding = const FakeViewPadding(top: 43, bottom: 24);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const NuistApp());
    await tester.pumpAndSettle();
    final controller = TimetableController.instance;
    controller.debugSetSnapshot(TimetableSnapshot(syncedAt: DateTime.now()));
    addTearDown(controller.debugReset);
    final tabTop = tester.getTopLeft(find.text('首页')).dy;
    await tester.ensureVisible(find.text('课表'));
    await tester.tap(find.text('课表'));
    await tester.pumpAndSettle();
    final sync = find.byTooltip('同步');
    expect(sync, findsOneWidget);
    ScaffoldMessenger.of(tester.element(sync))
        .showSnackBar(const SnackBar(content: Text('已更新')));
    await tester.pumpAndSettle();
    final bottom = tester.getBottomLeft(find.byType(SnackBar)).dy;
    expect(bottom, greaterThan(tabTop));
    expect(bottom, lessThanOrEqualTo(844 - 24));
  });

  testWidgets('全面屏底栏避让系统安全区且全局 SnackBar 不遮挡页签', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    tester.view.padding = const FakeViewPadding(top: 43, bottom: 24);
    tester.view.viewPadding = const FakeViewPadding(top: 43, bottom: 24);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const NuistApp());
    await tester.pumpAndSettle();

    final tabButton = find.ancestor(
      of: find.text('首页'),
      matching: find.byType(InkWell),
    );
    expect(tester.getBottomLeft(tabButton).dy, lessThanOrEqualTo(844 - 24));

    final messenger = ScaffoldMessenger.of(
      tester.element(find.text('NUIST++')),
    );
    messenger.showSnackBar(const SnackBar(content: Text('已更新')));
    await tester.pumpAndSettle();
    final scaffold = tester.widget<Scaffold>(
      find
          .byWidgetPredicate(
            (widget) =>
                widget is Scaffold && widget.bottomNavigationBar != null,
          )
          .first,
    );
    expect(
      tester.getBottomLeft(find.byType(SnackBar)).dy,
      lessThanOrEqualTo(
        tester.getTopLeft(find.byWidget(scaffold.bottomNavigationBar!)).dy,
      ),
    );
  });

  testWidgets('主壳状态变化与宽屏栏间切换不触发无关分支根页重建', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 900);
    addTearDown(tester.view.reset);

    var homeBuilds = 0;
    var studyBuilds = 0;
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
          id: 'probe-app',
          label: '探针小程序',
          color: Colors.blue,
          entry: (_) => Scaffold(
            appBar: AppBar(title: const Text('探针详情')),
            body: const Text('详情内容'),
          ),
          homeCard: (_) => Builder(
            builder: (_) {
              homeBuilds++;
              return const TextField(key: Key('home-focus-probe'));
            },
          ),
          studyCard: StudyCardContribution(
            builder: (_) => Builder(
              builder: (_) {
                studyBuilds++;
                return const TextField(key: Key('study-focus-probe'));
              },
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
      announcements.dispose();
    });

    await tester.pumpWidget(
      MaterialApp.router(theme: appLightTheme(), routerConfig: router),
    );
    await tester.pumpAndSettle();
    final baseHomeBuilds = homeBuilds;
    final baseStudyBuilds = studyBuilds;
    expect(baseHomeBuilds, greaterThan(0));
    expect(baseStudyBuilds, greaterThan(0));

    // 宽屏下在左栏和右栏之间切换输入焦点，应更新活动栏且不引发两栏根页重建。
    await tester.tap(find.byKey(const Key('study-focus-probe')));
    await tester.pumpAndSettle();
    expect(navigation.activeIndex, 1);
    expect(homeBuilds, baseHomeBuilds);
    expect(studyBuilds, baseStudyBuilds);

    await tester.tap(find.byKey(const Key('home-focus-probe')));
    await tester.pumpAndSettle();
    expect(navigation.activeIndex, 0);
    expect(homeBuilds, baseHomeBuilds);
    expect(studyBuilds, baseStudyBuilds);

    // 首页分支 push 详情再返回，学习分支不发生无效重建。
    await tester.tap(find.text('探针小程序'));
    await tester.pumpAndSettle();
    expect(find.text('详情内容'), findsOneWidget);
    expect(studyBuilds, baseStudyBuilds);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('详情内容'), findsNothing);
    expect(studyBuilds, baseStudyBuilds);
  });

  testWidgets('仅切换明暗模式复用已缓存的主题实例，修改返回动效配置时才重建主题', (tester) async {
    final originalThemeMode = AppThemeMode.instance.value;
    final originalPredictiveBack = AppPredictiveBack.instance.value;
    final originalSpeed = AppBackAnimationSpeed.instance.value;
    addTearDown(() {
      AppThemeMode.instance.value = originalThemeMode;
      AppPredictiveBack.instance.value = originalPredictiveBack;
      AppBackAnimationSpeed.instance.value = originalSpeed;
    });

    await _pumpPhone(tester);
    await tester.pump();
    final initialApp = tester.widget<MaterialApp>(find.byType(MaterialApp));
    final initialLight = initialApp.theme;
    final initialDark = initialApp.darkTheme;

    AppThemeMode.instance.value = ThemeMode.dark;
    await tester.pump();
    final darkModeApp = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(darkModeApp.themeMode, ThemeMode.dark);
    expect(identical(darkModeApp.theme, initialLight), isTrue);
    expect(identical(darkModeApp.darkTheme, initialDark), isTrue);

    AppThemeMode.instance.value = ThemeMode.light;
    await tester.pump();
    final lightModeApp = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(lightModeApp.themeMode, ThemeMode.light);
    expect(identical(lightModeApp.theme, initialLight), isTrue);
    expect(identical(lightModeApp.darkTheme, initialDark), isTrue);

    AppPredictiveBack.instance.value = !originalPredictiveBack;
    await tester.pump();
    final afterBackToggle = tester.widget<MaterialApp>(
      find.byType(MaterialApp),
    );
    expect(identical(afterBackToggle.theme, initialLight), isFalse);
    expect(identical(afterBackToggle.darkTheme, initialDark), isFalse);

    final speedBefore = afterBackToggle.theme;
    AppBackAnimationSpeed.instance.value =
        originalSpeed == BackAnimationSpeed.swift
        ? BackAnimationSpeed.balanced
        : BackAnimationSpeed.swift;
    await tester.pump();
    final afterSpeedChange = tester.widget<MaterialApp>(
      find.byType(MaterialApp),
    );
    expect(identical(afterSpeedChange.theme, speedBefore), isFalse);
  });
}
