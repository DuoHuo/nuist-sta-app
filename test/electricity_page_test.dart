import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nuist_sta_app/core/app_manifest.dart';
import 'package:nuist_sta_app/core/theme.dart';
import 'package:nuist_sta_app/mini_apps/electricity/electricity_controller.dart';
import 'package:nuist_sta_app/mini_apps/electricity/electricity_format.dart';
import 'package:nuist_sta_app/mini_apps/electricity/electricity_home_card.dart';
import 'package:nuist_sta_app/mini_apps/electricity/electricity_models.dart';
import 'package:nuist_sta_app/mini_apps/electricity/electricity_page.dart';

const _testRoom = ElecRoom(
  campus: ElecOption(name: '沁园', value: '1&沁园'),
  building: ElecOption(name: '36栋', value: '36&36栋'),
  room: ElecOption(name: '315', value: '315&315'),
);

ElectricityController _createController({
  required List<ElecReading> readings,
  ElecRoom? room = _testRoom,
  bool bound = true,
}) {
  final now = DateTime.now();
  return ElectricityController.forTesting(
    bindingCheck: () async => bound,
    readRoom: () async => room,
    readLatest: (_) async => readings.isEmpty ? null : readings.last,
    readHistory: (_) async => List<ElecReading>.of(readings),
    queryBalance: (_) async => readings.isEmpty ? 20.0 : readings.last.kwh,
    appendReading: (_, _) async {},
    // 冷却期内只读缓存，避免测试冷启动自动追加新读数干扰夹具。
    readLastAutomaticAttempt: () async => now,
    now: () => now,
  );
}

Future<void> _pumpPage(
  WidgetTester tester,
  ElectricityController controller, {
  ThemeMode mode = ThemeMode.light,
  double width = 390,
  double scale = 1.0,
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
      home: ElectricityPage(controller: controller),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> _scrollTo(WidgetTester tester, Finder finder) async {
  final target = finder.first;
  if (target.evaluate().isEmpty) {
    final scrollable = find.byType(Scrollable).first;
    final position = tester.state<ScrollableState>(scrollable).position;
    position.jumpTo(position.minScrollExtent);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      target,
      200,
      scrollable: scrollable,
      maxScrolls: 40,
    );
  }
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await _scrollTo(tester, finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

DateTime _todayAt(int daysAgo, int hour, [int minute = 0]) {
  final now = DateTime.now();
  final base = DateTime(now.year, now.month, now.day);
  return base
      .subtract(Duration(days: daysAgo))
      .add(Duration(hours: hour, minutes: minute));
}

void main() {
  testWidgets('空历史与单条记录分别展示对应引导与统计', (tester) async {
    final emptyCtrl = _createController(readings: const []);
    addTearDown(emptyCtrl.dispose);
    await _pumpPage(tester, emptyCtrl);
    expect(find.text('暂无记录，刷新后再来看'), findsOneWidget);
    expect(find.text('历史明细'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());

    final singleCtrl = _createController(
      readings: [ElecReading(time: _todayAt(0, 14, 20), kwh: 32.5)],
    );
    addTearDown(singleCtrl.dispose);
    await _pumpPage(tester, singleCtrl);
    expect(find.text('继续记录几天后将自动生成趋势'), findsOneWidget);

    // 初始不弹出浮窗；只有一天记录时，点击图表上方空白区域也立刻显示浮窗，松手后持续保留。
    expect(find.text('剩余 32.5 度'), findsNothing);
    final chartRect = tester.getRect(find.byType(LineChart));
    await tester.tapAt(
      Offset(chartRect.left + chartRect.width * 0.75, chartRect.top + 8),
    );
    await tester.pumpAndSettle();
    expect(find.text('剩余 32.5 度'), findsOneWidget);
    expect(find.text('首条记录'), findsOneWidget);

    // 再点图表下方任意位置可收起浮窗。
    await tester.tapAt(
      Offset(chartRect.left + chartRect.width * 0.25, chartRect.bottom - 12),
    );
    await tester.pumpAndSettle();
    expect(find.text('剩余 32.5 度'), findsNothing);

    await _scrollTo(tester, find.text('已记录天数'));
    expect(find.text('已记录天数'), findsOneWidget);
    await _scrollTo(tester, find.text('历史明细'));
    expect(find.text('历史明细'), findsOneWidget);
  });

  testWidgets('当前窗口无记录但有更早历史时可一键查看全部', (tester) async {
    final oldTime = _todayAt(20, 12, 0);
    final ctrl = _createController(
      readings: [ElecReading(time: oldTime, kwh: 45.0)],
    );
    addTearDown(ctrl.dispose);
    await _pumpPage(tester, ctrl);

    expect(find.text('当前区间暂无记录'), findsOneWidget);
    await _tap(tester, find.widgetWithText(TextButton, '查看全部'));

    expect(find.text('当前区间暂无记录'), findsNothing);
    expect(find.text('继续记录几天后将自动生成趋势'), findsOneWidget);
    await _scrollTo(tester, find.text(formatMonthDay(oldTime)));
    expect(find.text(formatMonthDay(oldTime)), findsAtLeastNWidgets(1));
  });

  testWidgets('多条含充值记录支持模式与范围切换、排序、同日展开和折叠更多', (tester) async {
    // 构造 10 个自然日的记录（覆盖 7 天外更早历史 + 近 7 天内同日多次与充值）。
    final readings = <ElecReading>[
      ElecReading(time: _todayAt(11, 20, 0), kwh: 92.0),
      ElecReading(time: _todayAt(10, 20, 0), kwh: 88.0),
      ElecReading(time: _todayAt(9, 20, 0), kwh: 83.0),
      ElecReading(time: _todayAt(6, 20, 0), kwh: 70.0),
      ElecReading(time: _todayAt(5, 20, 0), kwh: 65.0),
      ElecReading(time: _todayAt(4, 20, 0), kwh: 56.0), // -9 最大单日耗电
      ElecReading(time: _todayAt(3, 20, 0), kwh: 52.0),
      ElecReading(time: _todayAt(2, 20, 0), kwh: 48.0),
      ElecReading(time: _todayAt(1, 20, 0), kwh: 44.0),
      // 当天 3 条：先耗电、再充值、再耗电。
      ElecReading(time: _todayAt(0, 8, 15), kwh: 41.0),
      ElecReading(time: _todayAt(0, 12, 0), kwh: 141.0),
      ElecReading(time: _todayAt(0, 20, 30), kwh: 138.0),
    ];
    final ctrl = _createController(readings: readings);
    addTearDown(ctrl.dispose);
    await _pumpPage(tester, ctrl);

    // 默认 7 天 + 余额模式：有充值回升 KPI 与上一周期翻页按钮。
    expect(find.byTooltip('上一周期'), findsOneWidget);
    await _scrollTo(tester, find.text('日均耗电'));
    expect(find.text('日均耗电'), findsOneWidget);
    expect(find.text('预计可用'), findsOneWidget);
    expect(find.text('周期耗电'), findsOneWidget);
    expect(find.text('充值回升'), findsAtLeastNWidgets(1));

    // 滚回顶部后点击图表偏右位置灵敏吸附并持久化浮窗；切换日耗电后同样保持显示。
    final scrollable = find.byType(Scrollable).first;
    tester.state<ScrollableState>(scrollable).position.jumpTo(0);
    await tester.pumpAndSettle();

    final lineRect = tester.getRect(find.byType(LineChart));
    await tester.tapAt(Offset(lineRect.right - 12, lineRect.top + 8));
    await tester.pumpAndSettle();
    expect(find.text('剩余 138 度'), findsOneWidget);

    // 切换到「日耗电」模式再切回「余额」，浮窗自动切换为日耗电文案并保持可见。
    await _tap(tester, find.text('日耗电'));
    expect(find.text('耗电 6 度'), findsOneWidget);
    await _tap(tester, find.text('余额'));
    expect(find.text('剩余 138 度'), findsOneWidget);

    // 表格同日多条记录展开与收起。
    await _tap(tester, find.text('×3 ▾'));
    expect(find.text('08:15'), findsOneWidget);
    expect(find.text('12:00'), findsOneWidget);
    expect(find.text('20:30'), findsOneWidget);
    await _tap(tester, find.text('×3 ▴'));
    expect(find.text('08:15'), findsNothing);

    // 表格排序切换。
    await _tap(tester, find.text('日期 ↓'));
    expect(find.text('日期 ↑'), findsOneWidget);
    await _tap(tester, find.text('耗电'));
    expect(find.text('耗电 ↓'), findsOneWidget);

    // 切换至「全部」触发超过 7 行的展开更多与收起。
    tester.state<ScrollableState>(scrollable).position.jumpTo(0);
    await tester.pumpAndSettle();
    await _tap(tester, find.text('全部'));
    await _scrollTo(tester, find.textContaining('展开更多'));
    await _tap(tester, find.textContaining('展开更多'));
    await _scrollTo(tester, find.widgetWithText(TextButton, '收起'));
    await _tap(tester, find.widgetWithText(TextButton, '收起'));
    expect(find.textContaining('展开更多'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('深色模式 320dp 窄屏与两倍字号全流程无溢出', (tester) async {
    final readings = <ElecReading>[
      ElecReading(time: _todayAt(12, 18, 0), kwh: 85.5),
      ElecReading(time: _todayAt(6, 18, 0), kwh: 55.2), // 跨 6 天缺失段
      ElecReading(time: _todayAt(2, 18, 0), kwh: 12.4), // 跨 4 天缺失段
      ElecReading(time: _todayAt(1, 18, 0), kwh: 8.6), // 低电量
      ElecReading(time: _todayAt(0, 9, 0), kwh: 6.2),
      ElecReading(time: _todayAt(0, 14, 30), kwh: 106.2), // 充值 +100
      ElecReading(time: _todayAt(0, 21, 0), kwh: 103.5),
    ];
    final ctrl = _createController(readings: readings);
    addTearDown(ctrl.dispose);

    await _pumpPage(tester, ctrl, mode: ThemeMode.dark, width: 320, scale: 2.0);
    expect(tester.takeException(), isNull);

    // 2.0x 超大字号窄屏下点击图表弹出浮窗同样无溢出。
    final darkRect = tester.getRect(find.byType(LineChart));
    await tester.tapAt(Offset(darkRect.right - 10, darkRect.top + 8));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await _tap(tester, find.text('日耗电'));
    expect(tester.takeException(), isNull);

    await _tap(tester, find.text('全部'));
    expect(tester.takeException(), isNull);

    await _tap(tester, find.text('×3 ▾'));
    expect(tester.takeException(), isNull);

    await _scrollTo(tester, find.text('历史明细'));
    expect(tester.takeException(), isNull);
  });

  testWidgets('首页电费 50% 卡片不展示进度条、剩余电量文案与更新时间，全宽保留更新时间', (tester) async {
    final readingTime = DateTime(2026, 12, 21, 14, 35);
    final normalCtrl = _createController(
      readings: [ElecReading(time: readingTime, kwh: 42.5)],
    );
    addTearDown(normalCtrl.dispose);
    await normalCtrl.ensureStarted();

    await tester.pumpWidget(
      MaterialApp(
        theme: appLightTheme(),
        home: Scaffold(
          body: SizedBox.square(
            dimension: 170,
            child: ElectricityHomeCard(
              controller: normalCtrl,
              size: HomeCardSize.compact,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text('剩余电量'), findsNothing);
    expect(find.text(formatShortTime(readingTime)), findsNothing);
    expect(find.textContaining('42.5', findRichText: true), findsOneWidget);
    expect(tester.takeException(), isNull);

    // 低电态保留状态角标，仍无进度条/剩余电量/更新时间。
    final lowCtrl = _createController(
      readings: [ElecReading(time: readingTime, kwh: 6.5)],
    );
    addTearDown(lowCtrl.dispose);
    await lowCtrl.ensureStarted();
    await tester.pumpWidget(
      MaterialApp(
        theme: appLightTheme(),
        home: Scaffold(
          body: SizedBox.square(
            dimension: 170,
            child: ElectricityHomeCard(
              controller: lowCtrl,
              size: HomeCardSize.compact,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('余额偏低'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text('剩余电量'), findsNothing);
    expect(find.text(formatShortTime(readingTime)), findsNothing);

    // 全宽卡片保留更新时间，且无进度条与多余「剩余电量」文字。
    await tester.pumpWidget(
      MaterialApp(
        theme: appLightTheme(),
        home: Scaffold(
          body: ElectricityHomeCard(
            controller: normalCtrl,
            size: HomeCardSize.full,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text(formatShortTime(readingTime)), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text('剩余电量'), findsNothing);

    // 320px 窄屏双列（138×138）+ 2.0x 大字号下，低电态与未绑定态均无溢出。
    final unboundCtrl = _createController(
      readings: const [],
      room: null,
      bound: false,
    );
    addTearDown(unboundCtrl.dispose);
    await unboundCtrl.ensureStarted();
    for (final ctrl in [lowCtrl, unboundCtrl]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: appLightTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(2.0)),
            child: child!,
          ),
          home: Scaffold(
            body: SizedBox.square(
              dimension: 138,
              child: ElectricityHomeCard(
                controller: ctrl,
                size: HomeCardSize.compact,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });
}
