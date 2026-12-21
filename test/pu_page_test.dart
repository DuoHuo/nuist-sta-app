import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nuist_sta_app/core/debug/debug_environment.dart';
import 'package:nuist_sta_app/core/debug/debug_server_client.dart';
import 'package:nuist_sta_app/core/schedule/pu_calendar.dart';
import 'package:nuist_sta_app/core/theme.dart';
import 'package:nuist_sta_app/mini_apps/pu/pu_controller.dart';
import 'package:nuist_sta_app/mini_apps/pu/pu_models.dart';
import 'package:nuist_sta_app/mini_apps/pu/pu_page.dart';
import 'package:path_provider/path_provider.dart';
// 与 app_directories_test 一致，隔离测试期的本地缓存目录写入。
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _NoStoragePathProvider extends PathProviderPlatform {
  @override
  Future<String?> getApplicationSupportPath() async => null;

  @override
  Future<String?> getApplicationDocumentsPath() async => null;
}

class _EmptyPuAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString(
      jsonEncode({
        'code': 0,
        'data': {
          'list': <Object>[],
          'pageInfo': {'total': 0},
        },
      }),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  late PathProviderPlatform originalPathProvider;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // 先触发一次 path_provider 的桌面端延迟注册，再覆盖平台实现，避免首次调用时被覆写回真磁盘实现。
    try {
      await getApplicationSupportDirectory();
    } catch (_) {}
    originalPathProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _NoStoragePathProvider();
    FlutterSecureStorage.setMockInitialValues({});
    await PuController.instance.ensureStarted();
  });

  tearDownAll(() {
    PathProviderPlatform.instance = originalPathProvider;
  });

  Future<void> pumpSignedPuPage(
    WidgetTester tester, {
    required ThemeData theme,
    int Function()? hiddenCount,
    Future<int> Function()? onRestoreHidden,
    Future<void> Function({bool clearOverrides})? onClearEntries,
    Future<void> Function(List<PuCalendarEntry> entries)? onApplyEntries,
  }) async {
    PathProviderPlatform.instance = _NoStoragePathProvider();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 800);
    addTearDown(tester.view.reset);

    final controller = PuController.instance;
    final oldClear = clearPuCalendarEntries;
    final oldApply = applyPuCalendarEntries;
    final oldHiddenCount = hiddenPuCalendarCount;
    final oldRestoreHidden = restoreHiddenPuCalendarEntries;

    DebugEnvironment.configureForTesting(
      const DebugSettings(sources: {DebugModule.pu: DebugMode.server}),
      client: DebugServerClient.forTesting(_EmptyPuAdapter()),
    );
    controller.clearMemoryState();
    controller.writes = Future<void>.value();
    controller.session.value = const PuSession('test-token', '223825283317760');
    clearPuCalendarEntries =
        onClearEntries ?? ({bool clearOverrides = false}) async {};
    applyPuCalendarEntries = onApplyEntries ?? (_) async {};
    hiddenPuCalendarCount = hiddenCount ?? () => 0;
    restoreHiddenPuCalendarEntries = onRestoreHidden ?? () async => 0;

    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      clearPuCalendarEntries = oldClear;
      applyPuCalendarEntries = oldApply;
      hiddenPuCalendarCount = oldHiddenCount;
      restoreHiddenPuCalendarEntries = oldRestoreHidden;
      controller.clearMemoryState();
      DebugEnvironment.resetForTesting();
    });

    await tester.pumpWidget(MaterialApp(theme: theme, home: const PuPage()));
    await tester.pumpAndSettle();
  }

  Future<void> openAccountSettingsDialog(WidgetTester tester) async {
    await tester.tap(find.byTooltip('PU 账号与设置'));
    await tester.pumpAndSettle();
  }

  testWidgets('浅色与深色模式窄屏打开 PU 账号与设置弹窗无溢出并完整展示关键项', (tester) async {
    await pumpSignedPuPage(tester, theme: appLightTheme());
    await openAccountSettingsDialog(tester);

    expect(find.text('PU 账号与设置'), findsOneWidget);
    expect(find.text('已登录第二课堂'), findsOneWidget);
    expect(find.text('同步活动到课表'), findsOneWidget);
    expect(find.text('恢复已隐藏的活动'), findsOneWidget);
    expect(find.text('退出账号'), findsOneWidget);
    expect(find.text('关闭'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    expect(find.text('PU 账号与设置'), findsNothing);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      MaterialApp(theme: appDarkTheme(), home: const PuPage()),
    );
    await tester.pumpAndSettle();
    await openAccountSettingsDialog(tester);

    expect(find.text('PU 账号与设置'), findsOneWidget);
    expect(find.text('已登录第二课堂'), findsOneWidget);
    expect(find.text('同步活动到课表'), findsOneWidget);
    expect(find.text('恢复已隐藏的活动'), findsOneWidget);
    expect(find.text('退出账号'), findsOneWidget);
    expect(find.text('关闭'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('切换同步活动到课表开关正确更新状态并通知课表回调', (tester) async {
    final clearCalls = <bool>[];
    final appliedBatches = <List<PuCalendarEntry>>[];

    await pumpSignedPuPage(
      tester,
      theme: appLightTheme(),
      onClearEntries: ({bool clearOverrides = false}) async {
        clearCalls.add(clearOverrides);
      },
      onApplyEntries: (entries) async {
        appliedBatches.add(entries);
      },
    );
    PuController.instance.groups = {
      PuActivityStatus.upcoming: [
        PuActivity.fromJson({
          'id': 101,
          'name': '学术讲座',
          'address': '气象楼报告厅',
          'startTime': '2026-12-22 14:00:00',
          'endTime': '2026-12-22 16:00:00',
        }),
      ],
    };
    PuController.instance.lastActivitySync = DateTime.now();
    final initialApplyCount = appliedBatches.length;
    expect(PuController.instance.syncToTimetable.value, isTrue);

    await openAccountSettingsDialog(tester);
    await tester.tap(find.text('同步活动到课表'));
    await tester.pumpAndSettle();

    expect(PuController.instance.syncToTimetable.value, isFalse);
    expect(clearCalls, [false]);
    expect(find.text('已停止同步，并移除课表中的 PU 活动'), findsOneWidget);

    await tester.tap(find.text('同步活动到课表'));
    await tester.pumpAndSettle();

    expect(PuController.instance.syncToTimetable.value, isTrue);
    expect(appliedBatches.length, initialApplyCount + 1);
    expect(appliedBatches.last.map((e) => e.id), [101]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('隐藏活动数量为零时不触发恢复，大于零时点击触发恢复并更新状态', (tester) async {
    var hidden = 0;
    var restoreCalls = 0;

    await pumpSignedPuPage(
      tester,
      theme: appLightTheme(),
      hiddenCount: () => hidden,
      onRestoreHidden: () async {
        restoreCalls++;
        final restored = hidden;
        hidden = 0;
        return restored;
      },
    );

    await openAccountSettingsDialog(tester);
    expect(find.text('暂无在课表中隐藏的 PU 活动'), findsOneWidget);

    await tester.tap(find.text('恢复已隐藏的活动'));
    await tester.pumpAndSettle();
    expect(restoreCalls, 0);

    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();

    hidden = 2;
    await openAccountSettingsDialog(tester);
    expect(find.text('当前已隐藏 2 项，点击恢复显示'), findsOneWidget);

    await tester.tap(find.text('恢复已隐藏的活动'));
    await tester.pumpAndSettle();
    expect(restoreCalls, 1);
    expect(find.text('已恢复 2 项已隐藏的 PU 活动'), findsOneWidget);
    expect(find.text('暂无在课表中隐藏的 PU 活动'), findsOneWidget);

    await tester.tap(find.text('恢复已隐藏的活动'));
    await tester.pumpAndSettle();
    expect(restoreCalls, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('点击退出账号关闭设置弹窗并弹出二次确认，取消后维持登录态', (tester) async {
    await pumpSignedPuPage(tester, theme: appLightTheme());
    await openAccountSettingsDialog(tester);

    await tester.tap(find.text('退出账号'));
    await tester.pumpAndSettle();

    expect(find.text('PU 账号与设置'), findsNothing);
    expect(find.text('退出 PU 账号'), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();

    expect(find.text('退出 PU 账号'), findsNothing);
    expect(PuController.instance.session.value, isNotNull);
    expect(find.byTooltip('PU 账号与设置'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
