import 'dart:async';
import 'dart:math' show Point;

import 'package:dio/dio.dart';
// ignore: depend_on_referenced_packages
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:nuist_sta_app/core/config/campus_config.dart';
import 'package:nuist_sta_app/core/logging/app_log.dart';
import 'package:nuist_sta_app/core/shuttle/shuttle_api.dart';
import 'package:nuist_sta_app/core/shuttle/shuttle_controller.dart';
import 'package:nuist_sta_app/core/shuttle/shuttle_models.dart';
import 'package:nuist_sta_app/core/shuttle/shuttle_stations.dart';
import 'package:nuist_sta_app/mini_apps/campus_map/campus_map_canvas.dart';
import 'package:nuist_sta_app/mini_apps/campus_map/campus_map_data.dart';
import 'package:nuist_sta_app/mini_apps/campus_map/campus_map_native.dart';
import 'package:nuist_sta_app/mini_apps/campus_map/campus_map_page.dart';
import 'package:nuist_sta_app/mini_apps/campus_map/shuttle_map_layer.dart';

import 'campus_map_api_test.dart' show FakeAdapter, response;
import 'campus_map_test.dart' show TestSource;

Map<String, dynamic> row(String id, {int online = 1}) => {
  'vid': id, 'ol': online, 'mlng': '118.72422', 'mlat': 32.203814, 'hx': 0,
  // 定位时间不参与网页的在线状态判定。
  'gt': '2000-01-01 00:00:00',
};

class FakeShuttleSource implements ShuttleSource {
  final pending = <Completer<List<ShuttleVehicle>>>[];
  bool closed = false;
  @override
  Future<List<ShuttleVehicle>> load() {
    final result = Completer<List<ShuttleVehicle>>();
    pending.add(result);
    return result.future;
  }

  @override
  void close() => closed = true;
}

/// 一次对原生地图的调用：方法名和实参，按调用顺序记录。
class _Call {
  _Call(this.name, this.positional, this.named);

  final String name;
  final List<Object?> positional;
  final Map<String, Object?> named;

  /// 位置参数 [index]，缺省时返回 null。
  Object? arg(int index) =>
      index < positional.length ? positional[index] : null;
}

/// 0.28 起插件经带类型的 Pigeon 消息访问原生，不能再 mock method channel，
/// 这里换成假的 [MapLibrePlatform]，记录所有调用并返回空结果。
class _FakePlatform extends MapLibrePlatform {
  final calls = <_Call>[];

  Iterable<_Call> where(String name) => calls.where((c) => c.name == name);

  @override
  Future<void> initPlatform(int id) async {}

  @override
  Widget buildView(
    Map<String, dynamic> creationParams,
    OnPlatformViewCreatedCallback onPlatformViewCreated,
    Set<Factory<OneSequenceGestureRecognizer>>? gestureRecognizers,
  ) => const SizedBox();

  @override
  Future<List<Point>> toScreenLocationBatch(Iterable<LatLng> latLngs) async {
    calls.add(_Call('toScreenLocationBatch', [latLngs], const {}));
    return [
      for (var i = 0; i < latLngs.length; i++)
        Point(i.toDouble() * 30, i.toDouble() * 30),
    ];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName
        .toString()
        .replaceFirst('Symbol("', '')
        .replaceFirst('")', '');
    calls.add(
      _Call(name, invocation.positionalArguments, {
        for (final entry in invocation.namedArguments.entries)
          entry.key
                  .toString()
                  .replaceFirst('Symbol("', '')
                  .replaceFirst('")', ''):
              entry.value,
      }),
    );
    // 其余方法都返回空的完成态 Future，足够让控制器继续执行。
    return Future<Null>.value();
  }
}

CampusMapCanvas configuration(
  List<ShuttleVehicle> vehicles, {
  String style = 'synthetic-style',
}) => CampusMapCanvas(
  styleUrl: style,
  selectedPlace: null,
  floor: null,
  selectedRoom: null,
  onPlaceSelected: (_) {},
  onRoomSelected: (_) {},
  mapLayer: CampusMapLayer.transit,
  shuttleVehicles: vehicles,
  shuttleDirections: {for (final v in vehicles) v.id: ShuttleDirection.east},
);

void main() {
  test('曾成功后的停更仍有警告，连续失败降噪且恢复可追踪', () {
    fakeAsync((async) {
      final records = <Map<String, Object?>>[];
      AppLog.recordListenerForTesting = records.add;
      final source = FakeShuttleSource();
      final controller = ShuttleController(source);
      try {
        controller.setActive(true);
        source.pending.last.complete([]);
        async.flushMicrotasks();
        for (var attempt = 0; attempt < 2; attempt++) {
          async.elapse(const Duration(seconds: 3));
          source.pending.last.completeError(StateError('合成公交断线'));
          async.flushMicrotasks();
        }
        async.elapse(const Duration(seconds: 3));
        source.pending.last.complete([]);
        async.flushMicrotasks();
        final failures = records
            .where((event) => event['event'] == 'vehicles.refresh_failed')
            .toList();
        expect(failures, hasLength(2));
        expect(failures.first['level'], 'WARNING');
        expect(failures.last['level'], 'DEBUG');
        expect(
          records.where((event) => event['event'] == 'vehicles.recovered'),
          hasLength(1),
        );
      } finally {
        controller.dispose();
        AppLog.recordListenerForTesting = null;
      }
    });
  });

  test('失败只提示一次，继续轮询；成功缺失车辆移除，后台停止', () {
    fakeAsync((async) {
      final source = FakeShuttleSource();
      final controller = ShuttleController(source);
      var errors = 0;
      controller.onFirstFailure = () => errors++;
      controller.setActive(true);
      source.pending.last.completeError(StateError('synthetic'));
      async.flushMicrotasks();
      expect(errors, 1);
      async.elapse(const Duration(seconds: 3));
      source.pending.last.complete([
        ShuttleVehicle.parse(row('a'))!,
        ShuttleVehicle.parse(row('b', online: 0))!,
      ]);
      async.flushMicrotasks();
      expect(controller.vehicles, hasLength(2));
      async.elapse(const Duration(seconds: 3));
      source.pending.last.complete([ShuttleVehicle.parse(row('a'))!]);
      async.flushMicrotasks();
      expect(controller.vehicles.map((v) => v.id), ['a']);
      async.elapse(const Duration(seconds: 3));
      source.pending.last.completeError(StateError('synthetic'));
      async.flushMicrotasks();
      expect(errors, 1);
      controller.setActive(false);
      final count = source.pending.length;
      async.elapse(const Duration(seconds: 9));
      expect(source.pending.length, count);
      controller.setActive(true);
      expect(source.pending.length, count + 1);
      controller.setActive(false);
      source.pending.last.complete([]);
      async.flushMicrotasks();
      expect(controller.vehicles, hasLength(1));
      controller.dispose();
      expect(source.closed, isTrue);
    });
  });

  test('快照内容未变时不通知监听者，无在线车辆按 3s->10s->30s 退避且在线或回前台立即恢复 3s', () {
    fakeAsync((async) {
      final source = FakeShuttleSource();
      final controller = ShuttleController(source);
      var notifications = 0;
      controller.addListener(() => notifications++);
      try {
        controller.setActive(true);
        final v1 = ShuttleVehicle.parse(row('bus-1'))!;
        source.pending.last.complete([v1]);
        async.flushMicrotasks();
        expect(notifications, 1);
        final firstVehiclesRef = controller.vehicles;
        final firstDirectionsRef = controller.directions;
        expect(
          controller.currentPollInterval,
          ShuttleController.activePollInterval,
        );

        // 相同坐标、朝向、在线状态 -> 跳过 notifyListeners 并复用原引用
        async.elapse(const Duration(seconds: 3));
        source.pending.last.complete([ShuttleVehicle.parse(row('bus-1'))!]);
        async.flushMicrotasks();
        expect(notifications, 1);
        expect(identical(controller.vehicles, firstVehiclesRef), isTrue);
        expect(identical(controller.directions, firstDirectionsRef), isTrue);

        // 车辆变为全部离线（无在线车辆）：第 1 次仍保持 3s，第 2 次退避到 10s，第 3 次退避到 30s
        async.elapse(const Duration(seconds: 3));
        source.pending.last.complete([
          ShuttleVehicle.parse(row('bus-1', online: 0))!,
        ]);
        async.flushMicrotasks();
        expect(notifications, 2);
        expect(
          controller.currentPollInterval,
          ShuttleController.activePollInterval,
        );

        // 3s 后发起第 2 次空闲轮询 -> 退避到 10s
        async.elapse(const Duration(seconds: 3));
        expect(source.pending, hasLength(4));
        source.pending.last.complete([]);
        async.flushMicrotasks();
        expect(notifications, 3);
        expect(
          controller.currentPollInterval,
          ShuttleController.backoffStep1Interval,
        );

        // 未满 10s 不会发起请求；满 10s 发起第 3 次空闲轮询 -> 退避到 30s
        async.elapse(const Duration(seconds: 9));
        expect(source.pending, hasLength(4));
        async.elapse(const Duration(seconds: 1));
        expect(source.pending, hasLength(5));
        source.pending.last.complete([]);
        async.flushMicrotasks();
        // 再次空列表，内容无变化不重复通知
        expect(notifications, 3);
        expect(
          controller.currentPollInterval,
          ShuttleController.backoffStep2Interval,
        );

        // 未满 30s 不请求；满 30s 检测到在线车辆后立即恢复 3s 活跃轮询
        async.elapse(const Duration(seconds: 29));
        expect(source.pending, hasLength(5));
        async.elapse(const Duration(seconds: 1));
        expect(source.pending, hasLength(6));
        source.pending.last.complete([ShuttleVehicle.parse(row('bus-1'))!]);
        async.flushMicrotasks();
        expect(notifications, 4);
        expect(
          controller.currentPollInterval,
          ShuttleController.activePollInterval,
        );

        // 再次退避至 30s，然后切后台再回前台 -> 立即刷新且重置为 3s 活跃轮询
        for (final wait in [
          const Duration(seconds: 3),
          const Duration(seconds: 3),
          const Duration(seconds: 10),
        ]) {
          async.elapse(wait);
          source.pending.last.complete([]);
          async.flushMicrotasks();
        }
        expect(
          controller.currentPollInterval,
          ShuttleController.backoffStep2Interval,
        );

        final countBeforeBg = source.pending.length;
        controller.setActive(false);
        async.elapse(const Duration(seconds: 60));
        expect(source.pending, hasLength(countBeforeBg));

        controller.setActive(true);
        expect(source.pending, hasLength(countBeforeBg + 1));
        expect(
          controller.currentPollInterval,
          ShuttleController.activePollInterval,
        );
      } finally {
        controller.dispose();
      }
    });
  });

  test('坐标逆变换匹配校准工具，在线状态只看 ol，并解析车速与时间', () {
    final v = ShuttleVehicle.parse({
      ...row('bus-a'),
      'sp': 165,
      'gt': '2026-10-20 08:15:30',
    })!;
    expect(v.point.longitude, closeTo(118.71900271346217, 1e-9));
    expect(v.point.latitude, closeTo(32.205896754242346, 1e-9));
    expect(v.online, isTrue);
    expect(v.speedKmh, closeTo(16.5, 1e-9));
    expect(v.gpsTime, DateTime(2026, 10, 20, 8, 15, 30));
    expect(ShuttleVehicle.parse({...row('bus-a'), 'sp': -1})!.speedKmh, isNull);
    expect(
      ShuttleVehicle.parse({...row('bus-a'), 'sp': 1500})!.speedKmh,
      isNull,
    );
    expect(ShuttleVehicle.parse(row('bus-a', online: 0))!.online, isFalse);
    expect(ShuttleVehicle.parse({...row('bus-a'), 'mlng': 'NaN'}), isNull);
  });

  test('四向初值和跨界五度迟滞', () {
    for (final entry in <double, ShuttleDirection>{
      0: ShuttleDirection.north,
      44.99: ShuttleDirection.north,
      45: ShuttleDirection.east,
      135: ShuttleDirection.south,
      225: ShuttleDirection.west,
      315: ShuttleDirection.north,
    }.entries) {
      expect(ShuttleDirection.fromHeading(entry.key), entry.value);
    }
    expect(
      ShuttleDirection.fromHeading(49.99, ShuttleDirection.north),
      ShuttleDirection.north,
    );
    expect(
      ShuttleDirection.fromHeading(50, ShuttleDirection.north),
      ShuttleDirection.east,
    );
    expect(
      ShuttleDirection.fromHeading(40.01, ShuttleDirection.east),
      ShuttleDirection.east,
    );
    expect(
      ShuttleDirection.fromHeading(40, ShuttleDirection.east),
      ShuttleDirection.north,
    );
    expect(
      ShuttleDirection.fromHeading(310.01, ShuttleDirection.north),
      ShuttleDirection.north,
    );
    expect(
      ShuttleDirection.fromHeading(310, ShuttleDirection.north),
      ShuttleDirection.west,
    );
  });

  test('站点在24逻辑像素拆分，每组只生成一个名称', () {
    expect(shuttleStations, hasLength(15));
    expect(shuttleStations.map((s) => s.id).toSet(), hasLength(15));
    expect(
      shuttleStations.map((s) => s.id),
      everyElement(startsWith('nuist-bus-stop-')),
    );
    final merged = ShuttleMapLayer.stations(List.filled(15, 23.99));
    final split = ShuttleMapLayer.stations(List.filled(15, 24));
    final mergedFeatures = merged['features'] as List;
    final splitFeatures = split['features'] as List;
    expect(mergedFeatures, hasLength(15));
    expect(splitFeatures, hasLength(30));
    expect(
      splitFeatures.where((f) => f['properties']['name'] != ''),
      hasLength(15),
    );
    final station = shuttleStations.first;
    expect(
      station.unifiedPoint().longitude,
      (station.first.longitude + station.second.longitude) / 2,
    );
    expect(
      station.unifiedPoint().latitude,
      (station.first.latitude + station.second.latitude) / 2,
    );
    expect(splitFeatures.first['geometry']['coordinates'], [
      station.first.longitude,
      station.first.latitude,
    ]);
  });

  test('车辆GeoJSON按当前列表生成，颜色由ol决定，动画不外推', () {
    final v = ShuttleVehicle.parse(row('a', online: 0))!;
    final data = ShuttleMapLayer.vehicles([v], {'a': ShuttleDirection.west}, {
      'a': const GeoPoint(longitude: 118, latitude: 32),
    }, .5);
    final f = (data['features'] as List).single;
    expect(f['id'], 'a');
    expect(f['properties'], {'icon': 'shuttle-offline', 'heading': 270.0});
    expect(
      f['geometry']['coordinates'][0],
      closeTo((118 + v.point.longitude) / 2, 1e-10),
    );
    expect(ShuttleMapLayer.vehicles([], {}, {}, 1)['features'], isEmpty);
  });

  test('接口动态发现会话、失效重登、按vid去重且保留离线车辆', () async {
    final dio = Dio();
    var loginCount = 0;
    var statusCount = 0;
    final adapter = FakeAdapter((request) {
      if (request.uri.host == Uri.parse(kCampusShuttlePageUrl).host) {
        return ResponseBody.fromString(
          'var url = "http://${CampusHosts.shuttleApi}:8080/StandardApiAction_login.action?account=synthetic";',
          200,
        );
      }
      if (request.uri.path.endsWith('login.action')) {
        loginCount++;
        return response({'jsession': 'synthetic-$loginCount'});
      }
      statusCount++;
      if (statusCount == 1) return response({'result': 1});
      return response({
        'result': 0,
        'status': [row('NXD4'), row('NXD40', online: 0), row('NXD4')],
      });
    });
    dio.httpClientAdapter = adapter;
    final api = ShuttleApi(dio: dio);
    final vehicles = await api.load();
    expect(loginCount, 2);
    expect(vehicles.map((v) => v.id), ['NXD4', 'NXD40']);
    expect(vehicles.last.online, isFalse);
    expect(adapter.requests.last.uri.queryParameters['toMap'], '1');
    api.close();
    expect(adapter.closed, isFalse);
    dio.close();
  });

  test('状态接口 401/403 重建独立jsession后只重试一次', () async {
    for (final status in [401, 403]) {
      final dio = Dio();
      var logins = 0;
      var queries = 0;
      final adapter = FakeAdapter((request) {
        expect(
          request.headers.keys.map((key) => key.toLowerCase()),
          isNot(contains('cookie')),
        );
        if (request.uri.host == Uri.parse(kCampusShuttlePageUrl).host) {
          return ResponseBody.fromString(
            'var url = "http://${CampusHosts.shuttleApi}:8080/StandardApiAction_login.action?account=synthetic";',
            200,
          );
        }
        if (request.uri.path.endsWith('login.action')) {
          return response({'jsession': 'synthetic-${++logins}'});
        }
        queries++;
        if (queries == 1) return ResponseBody.fromString('', status);
        expect(request.uri.queryParameters['jsession'], 'synthetic-2');
        return response({
          'result': 0,
          'status': [row('NXD4')],
        });
      });
      dio.httpClientAdapter = adapter;
      final api = ShuttleApi(dio: dio);
      try {
        expect((await api.load()).single.id, 'NXD4', reason: 'status=$status');
        expect(logins, 2, reason: 'status=$status');
        expect(queries, 2, reason: 'status=$status');
      } finally {
        api.close();
        dio.close(force: true);
      }
    }
  });

  test('批量查询全部一位两位NXD编号，筛选完整编号并按vid去重', () async {
    final dio = Dio();
    final adapter = FakeAdapter((request) {
      if (request.uri.host == Uri.parse(kCampusShuttlePageUrl).host) {
        return ResponseBody.fromString(
          'var url = "http://${CampusHosts.shuttleApi}:8080/StandardApiAction_login.action?account=synthetic";',
          200,
        );
      }
      if (request.uri.path.endsWith('login.action')) {
        return response({'jsession': 'synthetic'});
      }
      return response({
        'result': 0,
        'status': [
          row('NXD4'),
          row('NXD40', online: 0),
          row('NXD99'),
          row('NXD0'),
          row('NXD01'),
          row('NXD4'),
          row('NXD100'),
          row('NXD'),
          row('NXD4extra'),
          row('otherNXD4'),
          row('nxd4'),
          row('NXD-1'),
          row('NXD１'),
        ],
      });
    });
    dio.httpClientAdapter = adapter;
    final api = ShuttleApi(dio: dio);
    try {
      final vehicles = await api.load();
      final requests = adapter.requests
          .where((r) => r.uri.path.endsWith('getDeviceStatus.action'))
          .toList();
      expect(requests, hasLength(1));
      final ids = requests.single.uri.queryParameters['vehiIdno']!.split(',');
      expect(ids, containsAll(['NXD0', 'NXD4', 'NXD40', 'NXD99', 'NXD01']));
      expect(ids, hasLength(110));
      expect(ids.toSet(), hasLength(ids.length));
      expect(ids, everyElement(matches(RegExp(r'^NXD[0-9]{1,2}$'))));
      expect(vehicles.map((v) => v.id), [
        'NXD4',
        'NXD40',
        'NXD99',
        'NXD0',
        'NXD01',
      ]);
      expect(vehicles.firstWhere((v) => v.id == 'NXD40').online, isFalse);
      await api.load();
      expect(
        adapter.requests.where((r) => r.uri.path.endsWith('login.action')),
        hasLength(1),
      );
      expect(
        adapter.requests.where(
          (r) => r.uri.path.endsWith('getDeviceStatus.action'),
        ),
        hasLength(2),
      );
    } finally {
      api.close();
      dio.close();
    }
  });

  test('网页不能引入新的接口主机', () async {
    final dio = Dio()
      ..httpClientAdapter = FakeAdapter(
        (_) => ResponseBody.fromString(
          'var url = "http://unexpected.example/StandardApiAction_login.action";',
          200,
        ),
      );
    final api = ShuttleApi(dio: dio);
    await expectLater(api.load(), throwsFormatException);
    api.close();
    dio.close();
  });

  testWidgets('页面仅显示一次短toast，前后台及图层切换控制请求', (tester) async {
    final source = FakeShuttleSource();
    await tester.pumpWidget(
      MaterialApp(
        home: CampusMapPage(
          source: TestSource(),
          shuttleSource: source,
          useNativeMap: false,
          styleUrl: 'synthetic-style',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(source.pending, isEmpty);
    await tester.tap(find.byTooltip('地图图层'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('公共交通'));
    await tester.pumpAndSettle();
    expect(source.pending, hasLength(1));
    source.pending.last.completeError(StateError('synthetic'));
    await tester.pump();
    await tester.pump();
    expect(find.text('车辆位置暂时无法更新'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('车辆位置暂时无法更新'), findsNothing);
    await tester.pump(const Duration(seconds: 1));
    source.pending.last.completeError(StateError('synthetic'));
    await tester.pump();
    expect(find.text('车辆位置暂时无法更新'), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    final count = source.pending.length;
    await tester.pump(const Duration(seconds: 6));
    expect(source.pending, hasLength(count));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(source.pending, hasLength(count + 1));
    source.pending.last.complete([]);
    await tester.pump();
    await tester.tap(find.byTooltip('地图图层'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('标准地图'));
    await tester.pumpAndSettle();
    final stoppedCount = source.pending.length;
    await tester.pump(const Duration(seconds: 6));
    expect(source.pending, hasLength(stoppedCount));
    await tester.pumpWidget(const SizedBox());
    expect(source.closed, isTrue);
  });

  testWidgets('车辆独立更新、覆盖站点、随地图旋转，样式重载恢复图层', (tester) async {
    final platform = _FakePlatform();
    final originalFactory = MapLibrePlatform.createInstance;
    MapLibrePlatform.createInstance = () => platform;
    addTearDown(() => MapLibrePlatform.createInstance = originalFactory);
    final controller = MapLibreMapController(
      maplibrePlatform: platform,
      annotationOrder: const [],
      annotationConsumeTapEvents: const [],
      initialCameraPosition: const CameraPosition(
        target: LatLng(32.2, 118.7),
        zoom: 16,
      ),
    );
    const vehicle = ShuttleVehicle(
      id: 'a',
      point: GeoPoint(longitude: 118.71, latitude: 32.2),
      heading: 90,
      online: true,
    );
    Widget page(CampusMapCanvas c) =>
        MaterialApp(home: CampusMapNative(configuration: c));
    Future<void> drain() async {
      for (var i = 0; i < 4; i++) {
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
      }
      await tester.pump();
    }

    await tester.pumpWidget(page(configuration(const [vehicle])));
    var map = tester.widget<MapLibreMap>(find.byType(MapLibreMap));
    map.onMapCreated!(controller);
    map.onStyleLoadedCallback!();
    await drain();
    final layers = platform.where('addSymbolLayer').toList();
    expect(
      layers.map((c) => c.arg(1)),
      containsAllInOrder(['shuttle-stop-labels', 'shuttle-vehicle-icons']),
    );
    final properties = layers.last.arg(2) as Map;
    expect(properties['icon-rotation-alignment'], 'map');
    expect(properties['icon-anchor'], 'center');
    final initialAdds = platform.where('addGeoJsonSource').length;
    final initialCameraCalls = platform.where('animateCamera').length;
    const moved = ShuttleVehicle(
      id: 'a',
      point: GeoPoint(longitude: 118.72, latitude: 32.21),
      heading: 90,
      online: false,
    );
    await tester.pumpWidget(page(configuration(const [moved])));
    await tester.pump(const Duration(milliseconds: 250));
    await drain();
    await tester.pump(const Duration(milliseconds: 500));
    await drain();
    expect(platform.where('addGeoJsonSource').length, initialAdds);
    expect(platform.where('animateCamera').length, initialCameraCalls);
    final updates = platform
        .where('setGeoJsonSource')
        .where((c) => c.arg(0) == 'shuttle-vehicles');
    expect(updates, isNotEmpty);
    final geojson = updates.last.arg(1) as Map;
    expect(geojson['features'].single['geometry']['coordinates'], [
      118.72,
      32.21,
    ]);
    expect(geojson['features'].single['properties']['icon'], 'shuttle-offline');
    map.onCameraMove!(
      const CameraPosition(target: LatLng(32.2, 118.7), zoom: 17, bearing: 90),
    );
    await tester.pump(const Duration(milliseconds: 110));
    await drain();
    await tester.pumpWidget(
      page(configuration(const [moved], style: 'synthetic-style-2')),
    );
    map = tester.widget<MapLibreMap>(find.byType(MapLibreMap));
    map.onStyleLoadedCallback!();
    await drain();
    expect(
      platform
          .where('addSymbolLayer')
          .where((c) => c.arg(1) == 'shuttle-vehicle-icons'),
      hasLength(2),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
  });
}
