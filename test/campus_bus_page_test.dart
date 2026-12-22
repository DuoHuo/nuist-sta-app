import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nuist_sta_app/app.dart';
import 'package:nuist_sta_app/core/theme.dart';
import 'package:nuist_sta_app/core/theme_mode.dart';
import 'package:nuist_sta_app/mini_apps/campus_bus/campus_bus_api.dart';
import 'package:nuist_sta_app/mini_apps/campus_bus/campus_bus_models.dart';
import 'package:nuist_sta_app/mini_apps/campus_bus/campus_bus_page.dart';
import 'package:nuist_sta_app/mini_apps/campus_bus/campus_bus_stations.dart';
import 'package:nuist_sta_app/mini_apps/pu/pu_controller.dart';

class _FakeCampusBusSource implements CampusBusSource {
  final pending = <Completer<List<CampusBusVehicle>>>[];
  bool closed = false;

  @override
  Future<List<CampusBusVehicle>> load() {
    final completer = Completer<List<CampusBusVehicle>>();
    pending.add(completer);
    return completer.future;
  }

  @override
  void close() => closed = true;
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
  return codec.decodeEnvelope(response!) == true;
}

CampusBusVehicle _sampleVehicle({
  required String id,
  required int stationIndex,
  required double heading,
  double speedKmh = 15.0,
  bool online = true,
}) => CampusBusVehicle(
  id: id,
  point: campusBusStations[stationIndex].unifiedPoint(),
  heading: heading,
  online: online,
  speedKmh: speedKmh,
  gpsTime: DateTime(2026, 10, 20, 10, 0, 0),
);

CampusBusGeoPoint _lerpPoint(
  CampusBusGeoPoint a,
  CampusBusGeoPoint b,
  double t,
) => CampusBusGeoPoint(
  longitude: a.longitude + (b.longitude - a.longitude) * t,
  latitude: a.latitude + (b.latitude - a.latitude) * t,
);

void main() {
  testWidgets('Windows 小公交缩窄后保留竖版选择且不重复加载', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1080, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final source = _FakeCampusBusSource();
    await tester.pumpWidget(
      MaterialApp(home: WindowsCampusBusPage(source: source)),
    );
    source.pending.single.complete([]);
    await tester.pump();
    final toggle = find.byKey(const ValueKey('campus-bus-orientation-toggle'));
    await tester.tap(toggle);
    await tester.pump();
    await tester.binding.setSurfaceSize(const Size(360, 700));
    await tester.pump();
    expect(find.text('横版'), findsOneWidget);
    await tester.tap(toggle);
    await tester.pump();
    expect(find.text('竖版'), findsOneWidget);
    expect(source.pending, hasLength(1));
    await tester.pumpWidget(const SizedBox.shrink());
    expect(source.closed, isTrue);
  });

  setUpAll(() async {
    await PuController.instance.ensureStarted();
  });

  testWidgets('真实首页入口进入小公交页，支持明暗主题与 Android 预测性返回取消/完成', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final originalTheme = AppThemeMode.instance.value;
    addTearDown(() => AppThemeMode.instance.value = originalTheme);

    await tester.pumpWidget(const NuistApp());
    await tester.pump();

    final tile = find.text('小公交');
    expect(tile, findsOneWidget);
    await tester.ensureVisible(tile);
    await tester.tap(tile);
    await tester.pumpAndSettle();

    expect(find.text('行政楼南'), findsOneWidget);
    expect(find.text('风云剧场'), findsOneWidget);
    expect(find.text('人才公寓新南门'), findsOneWidget);
    expect(find.text('普通 14 站 · 高峰 11 站'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('campus-bus-horizontal-scroll')),
      findsOneWidget,
    );
    expect(find.textContaining('A线'), findsNothing);
    expect(find.textContaining('B线'), findsNothing);

    // 切换竖版后整幅展示，取消横滑容器；再切回横版
    await tester.tap(
      find.byKey(const ValueKey('campus-bus-orientation-toggle')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('campus-bus-horizontal-scroll')),
      findsNothing,
    );
    await tester.tap(
      find.byKey(const ValueKey('campus-bus-orientation-toggle')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('campus-bus-horizontal-scroll')),
      findsOneWidget,
    );

    // 取消预测性返回手势后页面保留
    expect(await _backGesture(tester, 'startBackGesture'), isTrue);
    await _backGesture(tester, 'updateBackGestureProgress', progress: 0.45);
    await _backGesture(tester, 'cancelBackGesture');
    await tester.pumpAndSettle();
    expect(find.text('行政楼南'), findsOneWidget);

    // 深色主题与窄屏下无异常、无溢出
    AppThemeMode.instance.value = ThemeMode.dark;
    tester.view.physicalSize = const Size(320, 720);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // 完成预测性返回手势退回首页
    expect(await _backGesture(tester, 'startBackGesture'), isTrue);
    await _backGesture(tester, 'updateBackGestureProgress', progress: 1.0);
    await _backGesture(tester, 'commitBackGesture');
    await tester.pumpAndSettle();
    expect(find.text('行政楼南'), findsNothing);
    expect(find.text('校园地图'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('加载重试、空态、真实进站吸附/站外不叠字、双弹层实时刷新与生命周期启停', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 720);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final source = _FakeCampusBusSource();
    await tester.pumpWidget(
      MaterialApp(
        theme: appLightTheme(),
        darkTheme: appDarkTheme(),
        home: CampusBusPage(
          source: source,
          clock: () => DateTime(2026, 10, 20, 18, 30),
        ),
      ),
    );
    await tester.pump();
    expect(find.textContaining('正在获取'), findsOneWidget);

    // 首次失败 -> 点击重试 -> 空态
    source.pending.last.completeError(StateError('network down'));
    await tester.pump();
    await tester.pump();
    expect(find.text('重试'), findsOneWidget);

    await tester.tap(find.text('重试'));
    await tester.pump();
    source.pending.last.complete(const []);
    await tester.pump();
    expect(find.textContaining('暂无投入运行'), findsOneWidget);

    // 3 秒轮询：图书馆在轨行驶、行政楼北 16m 低速进站吸附、中苑老食堂站外排队不叠字、滨江食堂双车同站、离线车过滤
    final adminNorth = campusBusStations[13].unifiedPoint();
    final qixiangNorth = campusBusStations[12].unifiedPoint();
    final oldCanteen = campusBusStations[3].unifiedPoint();
    final qixiangValley = campusBusStations[2].unifiedPoint();

    await tester.pump(const Duration(seconds: 3));
    source.pending.last.complete([
      _sampleVehicle(
        id: 'NXD12',
        stationIndex: 4,
        heading: 250,
        speedKmh: 16.5,
      ),
      CampusBusVehicle(
        id: 'NXD06',
        point: _lerpPoint(adminNorth, qixiangNorth, 0.09),
        heading: 85,
        online: true,
        speedKmh: 8.0,
      ),
      CampusBusVehicle(
        id: 'NXD13',
        point: _lerpPoint(oldCanteen, qixiangValley, 0.25),
        heading: 255,
        online: true,
        speedKmh: 0.0,
      ),
      _sampleVehicle(id: 'NXD05', stationIndex: 7, heading: 89),
      _sampleVehicle(id: 'NXD09', stationIndex: 7, heading: 269),
      _sampleVehicle(id: 'NXD99', stationIndex: 4, heading: 250, online: false),
    ]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 700));

    // 顶栏保持纯静态，不展示动态运行车辆计数
    expect(find.textContaining('运行中'), findsNothing);
    expect(find.textContaining('进站 · NXD06'), findsOneWidget);
    expect(find.textContaining('进站 · NXD13'), findsNothing);
    expect(find.textContaining('进站 · 2 辆'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('campus-bus-vehicle-NXD99')),
      findsNothing,
    );

    // 线路筛选与点击车辆弹出实时详情弹层
    await tester.tap(find.text('高峰线').first);
    await tester.pump(const Duration(milliseconds: 150));
    await tester.tap(find.text('全部').first);
    await tester.pump(const Duration(milliseconds: 150));

    final nxd12Target = find.byKey(const ValueKey('campus-bus-vehicle-NXD12'));
    await tester.ensureVisible(nxd12Target);
    await tester.tap(nxd12Target);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('16.5'), findsOneWidget);
    expect(find.text('预测到站时间'), findsOneWidget);

    // 轮询实时更新弹层车速
    await tester.pump(const Duration(seconds: 3));
    source.pending.last.complete([
      _sampleVehicle(
        id: 'NXD12',
        stationIndex: 4,
        heading: 250,
        speedKmh: 21.0,
      ),
    ]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('21.0'), findsOneWidget);

    Navigator.of(tester.element(find.text('21.0'))).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    // 点击站点弹层并切换至车辆详情
    final libraryStation = find.byKey(
      const ValueKey('campus-bus-station-nuist-bus-stop-05'),
    );
    await tester.ensureVisible(libraryStation);
    await tester.tap(libraryStation);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('Library'), findsWidgets);
    await tester.tap(find.text('NXD12'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('21.0'), findsOneWidget);
    expect(tester.takeException(), isNull);

    Navigator.of(tester.element(find.text('21.0'))).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    // 前后台生命周期暂停与恢复轮询
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    final countWhenPaused = source.pending.length;
    await tester.pump(const Duration(seconds: 9));
    expect(source.pending, hasLength(countWhenPaused));

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(source.pending, hasLength(countWhenPaused + 1));
    source.pending.last.complete(const []);
    await tester.pump();

    await tester.pumpWidget(const SizedBox());
    expect(source.closed, isTrue);
  });
}
