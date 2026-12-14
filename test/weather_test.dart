import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nuist_sta_app/core/app_directories.dart';
import 'package:nuist_sta_app/core/app_registry.dart';
import 'package:nuist_sta_app/core/theme.dart';
import 'package:nuist_sta_app/core/ui/notice_banner.dart';
import 'package:nuist_sta_app/core/weather/weather_alert_banner.dart';
import 'package:nuist_sta_app/core/weather/weather_api.dart';
import 'package:nuist_sta_app/core/weather/weather_controller.dart';
import 'package:nuist_sta_app/core/weather/weather_home_banner.dart';
import 'package:nuist_sta_app/core/weather/weather_icons.dart';
import 'package:nuist_sta_app/core/weather/weather_models.dart';
import 'package:nuist_sta_app/core/weather/weather_setting.dart';
import 'package:nuist_sta_app/core/weather/weather_sheet.dart';
import 'package:nuist_sta_app/core/weather/weather_store.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_controller.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_models.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_schedule_event.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_week_grid.dart';
import 'package:nuist_sta_app/shell/announcement/announcement_controller.dart';
import 'package:nuist_sta_app/shell/announcement/announcement_api.dart';
import 'package:nuist_sta_app/shell/announcement/announcement_models.dart';
import 'package:nuist_sta_app/shell/home/home_page.dart';

Map<String, dynamic> _samplePayload({
  required int updatedAt,
  int? alertsUpdatedAt,
  List<Map<String, dynamic>>? alerts,
}) => {
  'campus': '南京信息工程大学',
  'updated_at': updatedAt,
  'alerts_updated_at': alertsUpdatedAt ?? updatedAt,
  'realtime': {
    'skycon': 'PARTLY_CLOUDY_DAY',
    'temp': 22.6,
    'apparent_temp': 21.8,
    'humidity': 0.62,
    'wind_speed': 12.4,
    'wind_dir': 135,
    'aqi': 42,
    'keypoint': '午后转多云，傍晚风力略大',
  },
  'alerts':
      alerts ??
      [
        {
          'id': 'alert-null',
          'type': '156110214',
          'level': null,
          'title': '暴雨红色预警（未知等级测试）',
          'pub_time': updatedAt - 100,
          'description': '服务端未返回 level 时保持 null，不从标题推断等级。',
        },
        {
          'id': 'alert-blue',
          'type': '0701',
          'level': 'blue',
          'title': '大风蓝色预警',
          'pub_time': updatedAt - 200,
          'description': '预计未来 24 小时有 6 级阵风。',
        },
        {
          'id': 'alert-red',
          'type': '0204',
          'level': 'red',
          'title': '暴雨红色预警',
          'pub_time': updatedAt - 300,
          'description': '请避免外出，注意低洼路段积水。',
        },
        {
          'id': 'alert-yellow',
          'type': '0302',
          'level': 'yellow',
          'title': '雷电黄色预警',
          'pub_time': updatedAt - 150,
          'description': '局部地区可能伴有雷电活动。',
        },
        {
          'id': 'alert-orange',
          'type': '0403',
          'level': 'orange',
          'title': '高温橙色预警',
          'pub_time': updatedAt - 50,
          'description': '最高气温将升至 37℃ 以上。',
        },
      ],
  'days': [
    // 昨日：有逐日数据，但无逐小时数据。
    {
      'date': '2026-03-01',
      'skycon': 'CLOUDY',
      'temp_min': 11.0,
      'temp_max': 18.0,
      'precip_prob': 20,
      'wind_speed': 8.0,
      'sunrise': '06:28',
      'sunset': '17:58',
      'hours': <Map<String, dynamic>>[],
    },
    // 今天：完整逐日 + 逐小时（故意乱序 h 验证按小时升序排列）。
    {
      'date': '2026-03-02',
      'skycon': 'PARTLY_CLOUDY_DAY',
      'temp_min': 14.2,
      'temp_max': 24.4,
      'precip_prob': 15,
      'wind_speed': 12.0,
      'sunrise': '06:27',
      'sunset': '17:59',
      'hours': [
        {'h': 14, 'skycon': 'CLEAR_DAY', 'temp': 24.0, 'prob': 0},
        {'h': 9, 'skycon': 'PARTLY_CLOUDY_DAY', 'temp': 19.2, 'prob': 10},
        {'h': 20, 'skycon': 'LIGHT_RAIN', 'temp': 16.5, 'prob': 45},
      ],
    },
    // 明天：完整逐日 + 逐小时。
    {
      'date': '2026-03-03',
      'skycon': 'LIGHT_RAIN',
      'temp_min': 12.0,
      'temp_max': 19.0,
      'precip_prob': 70,
      'wind_speed': 15.0,
      'sunrise': '06:26',
      'sunset': '18:00',
      'hours': [
        {'h': 8, 'skycon': 'LIGHT_RAIN', 'temp': 14.0, 'prob': 60},
      ],
    },
    // 末尾仅有逐小时数据的日期：逐日字段均为 null。
    {
      'date': '2026-03-04',
      'skycon': null,
      'temp_min': null,
      'temp_max': null,
      'precip_prob': null,
      'wind_speed': null,
      'sunrise': null,
      'sunset': null,
      'hours': [
        {'h': 0, 'skycon': 'CLOUDY', 'temp': 13.0, 'prob': 20},
      ],
    },
  ],
};

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);

  final ResponseBody Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async => handler(options);

  @override
  void close({bool force = false}) {}
}

void main() {
  final baseNow = DateTime(2026, 3, 2, 10, 0);
  final baseUpdatedAt = baseNow.toUtc().millisecondsSinceEpoch ~/ 1000;

  group('WeatherModels 解析、日期并集边界与预警排序', () {
    test('解析默认值、实况指标、日期并集索引与完整逐日过滤', () {
      final data = parseWeatherResponse(
        _samplePayload(updatedAt: baseUpdatedAt),
      );

      expect(data.campus, '南京信息工程大学');
      expect(data.unit, 'metric');
      expect(data.timezone, 'Asia/Shanghai');
      expect(data.realtime?.temp, 22.6);
      expect(data.realtime?.humidityPercent, 62);
      expect(data.realtime?.aqiLabel, '优');
      expect(data.realtime?.windDirectionLabel, '东南风');
      expect(data.realtime?.keypoint, '午后转多云，傍晚风力略大');

      // 并集包含 4 天，但有效逐日预报只包含 skycon != null 的 3 天。
      expect(data.days.length, 4);
      expect(data.daysByDate.keys, contains('2026-03-04'));
      expect(data.dailyForecastDays.map((d) => d.date).toList(), [
        '2026-03-01',
        '2026-03-02',
        '2026-03-03',
      ]);
      expect(data.dailyForecastForDate(DateTime(2026, 3, 4)), isNull);
      expect(data.dayForDate(DateTime(2026, 3, 4))?.hours.length, 1);

      // 昨日无小时数据；今日小时数据按 h 升序。
      expect(data.dayForKey('2026-03-01')?.hours, isEmpty);
      expect(data.dayForKey('2026-03-02')?.hours.map((h) => h.h).toList(), [
        9,
        14,
        20,
      ]);
    });

    test('预警按 red > orange > yellow > blue > null 排序，且 level == null 不推断', () {
      final data = parseWeatherResponse(
        _samplePayload(updatedAt: baseUpdatedAt),
      );
      expect(data.alerts.map((a) => a.id).toList(), [
        'alert-red',
        'alert-orange',
        'alert-yellow',
        'alert-blue',
        'alert-null',
      ]);
      final unknown = data.alerts.last;
      expect(unknown.id, 'alert-null');
      expect(unknown.type, '156110214');
      expect(unknown.level, isNull);
    });

    test('兼容线上实测浮点数值与 16 天末尾空小时边界', () {
      final prodLikePayload = <String, dynamic>{
        'campus': 'nuist',
        'unit': 'metric',
        'timezone': 'Asia/Shanghai',
        'updated_at': baseUpdatedAt.toDouble(),
        'alerts_updated_at': baseUpdatedAt.toDouble(),
        'realtime': {
          'skycon': 'MODERATE_RAIN',
          'temp': 8.5,
          'apparent_temp': 6.2,
          'humidity': 0.88,
          'wind_speed': 14.3,
          'wind_dir': 22.75,
          'aqi': 35.0,
          'keypoint': '20分钟后雨渐小，转为小雨',
        },
        'alerts': <Map<String, dynamic>>[],
        'days': [
          for (var i = 0; i < 16; i++)
            {
              'date': formatWeatherDateKey(
                DateTime(2026, 12, 12).add(Duration(days: i)),
              ),
              'skycon': i == 15 ? 'CLOUDY' : 'LIGHT_RAIN',
              'temp_min': 4.0,
              'temp_max': 11.0,
              'precip_prob': 70.0,
              'wind_speed': 12.5,
              'sunrise': '06:58',
              'sunset': '17:02',
              'hours': i == 15
                  ? <Map<String, dynamic>>[]
                  : [
                      {
                        'h': 9.0,
                        'skycon': 'LIGHT_RAIN',
                        'temp': 8.0,
                        'prob': 70.0,
                      },
                    ],
            },
        ],
      };

      final data = parseWeatherResponse(prodLikePayload);
      expect(data.campus, 'nuist');
      expect(data.realtime?.windDir, 22.75);
      expect(data.realtime?.windDirectionLabel, '东北风');
      expect(data.realtime?.aqi, 35);
      expect(data.realtime?.keypoint, '20分钟后雨渐小，转为小雨');
      expect(data.days.length, 16);
      expect(data.dailyForecastDays.length, 16);
      expect(data.dayForKey('2026-12-12')?.precipProb, 70);
      expect(data.dayForKey('2026-12-12')?.hours.first.prob, 70);
      expect(data.dayForKey('2026-12-27')?.hours, isEmpty);
    });

    test('24 小时实况过期边界判断', () {
      final data = parseWeatherResponse(
        _samplePayload(updatedAt: baseUpdatedAt),
      );
      expect(
        data.isRealtimeStale(baseNow.add(const Duration(hours: 24))),
        isFalse,
      );
      expect(
        data.isRealtimeStale(
          baseNow.add(const Duration(hours: 24, seconds: 1)),
        ),
        isTrue,
      );
    });
  });

  group('WeatherApi 条件请求与 304 复用', () {
    test('发送 If-None-Match 与 If-Modified-Since 并正确处理 200 和 304', () async {
      String? seenIfNoneMatch;
      String? seenIfModifiedSince;
      var return304 = false;

      String? seenCampus;
      final dio = Dio();
      dio.httpClientAdapter = _FakeAdapter((options) {
        seenCampus = options.queryParameters['campus'] as String?;
        seenIfNoneMatch = options.headers['If-None-Match'] as String?;
        seenIfModifiedSince = options.headers['If-Modified-Since'] as String?;
        if (return304) {
          return ResponseBody.fromString('', 304);
        }
        return ResponseBody.fromString(
          jsonEncode(_samplePayload(updatedAt: baseUpdatedAt)),
          200,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
            'etag': ['"w-v1"'],
            'last-modified': ['Mon, 02 Mar 2026 02:00:00 GMT'],
          },
        );
      });

      final api = WeatherApi(dio: dio);
      final r1 = await api.fetch();
      expect(seenCampus, 'nuist');
      expect(r1.notModified, isFalse);
      expect(r1.etag, '"w-v1"');
      expect(r1.data?.campus, '南京信息工程大学');

      return304 = true;
      final r2 = await api.fetch(etag: r1.etag, lastModified: r1.lastModified);
      expect(r2.notModified, isTrue);
      expect(r2.data, isNull);
      expect(seenIfNoneMatch, '"w-v1"');
      expect(seenIfModifiedSince, 'Mon, 02 Mar 2026 02:00:00 GMT');
      dio.close(force: true);
    });
  });

  group('WeatherController 节流、缓存新鲜度与预警去重', () {
    test('课表首次打开绕过新鲜缓存节流，只请求一次并复用条件请求头', () async {
      final cache = WeatherCache(
        data: parseWeatherResponse(_samplePayload(updatedAt: baseUpdatedAt)),
        fetchedAt: baseNow,
        etag: '"weather-cache"',
      );
      var requests = 0;
      final weather = WeatherController.test(
        now: () => baseNow,
        readCache: () async => cache,
        fetch: ({etag, lastModified}) async {
          requests++;
          expect(etag, '"weather-cache"');
          return const WeatherFetchResult(notModified: true);
        },
      );
      addTearDown(weather.dispose);
      await weather.ensureStarted(forceRefresh: true);
      expect(requests, 1);
      await weather.ensureStarted(forceRefresh: true);
      expect(requests, 2);
      expect(weather.data, same(cache.data));
    });

    test('15 分钟内静默刷新节流，强制刷新与超 15 分钟正常请求', () async {
      var now = baseNow;
      var fetchCount = 0;
      WeatherCache? storedCache;
      final controller = WeatherController.test(
        now: () => now,
        readCache: () async => storedCache,
        saveCache: (c) async => storedCache = c,
        fetch: ({etag, lastModified}) async {
          fetchCount++;
          if (etag != null) {
            return const WeatherFetchResult(notModified: true);
          }
          return WeatherFetchResult(
            notModified: false,
            data: parseWeatherResponse(
              _samplePayload(
                updatedAt: now.toUtc().millisecondsSinceEpoch ~/ 1000,
              ),
            ),
            etag: '"e1"',
          );
        },
      );
      addTearDown(controller.dispose);

      await controller.ensureStarted();
      expect(fetchCount, 1);
      expect(controller.isRealtimeFresh, isTrue);

      // 10 分钟后非强制刷新被节流跳过。
      now = baseNow.add(const Duration(minutes: 10));
      await controller.refresh(force: false);
      expect(fetchCount, 1);

      // 强制刷新绕过节流并携带 ETag 命中 304 保留数据。
      await controller.refresh(force: true);
      expect(fetchCount, 2);
      expect(controller.hasData, isTrue);

      // 再过 16 分钟，非强制刷新可执行。
      now = now.add(const Duration(minutes: 16));
      await controller.refresh(force: false);
      expect(fetchCount, 3);

      // 超过 24 小时后实况判定为过期。
      now = baseNow.add(const Duration(hours: 25));
      expect(controller.isRealtimeFresh, isFalse);
    });

    test('预警关闭按 id 持久化去重，新预警 id 仍会展示，且半屏常驻全部生效预警', () async {
      var savedDismissed = <String>{};
      final data = parseWeatherResponse(
        _samplePayload(
          updatedAt: baseUpdatedAt,
          alerts: [
            {
              'id': 'a1',
              'type': '0204',
              'level': 'red',
              'title': '暴雨红色预警',
              'pub_time': baseUpdatedAt,
              'description': '正文1',
            },
            {
              'id': 'a2',
              'type': '0701',
              'level': 'blue',
              'title': '大风蓝色预警',
              'pub_time': baseUpdatedAt,
              'description': '正文2',
            },
          ],
        ),
      );
      final controller = WeatherController.test(
        now: () => baseNow,
        initialData: data,
        saveDismissedAlertIds: (ids) async => savedDismissed = Set.of(ids),
        fetch: ({etag, lastModified}) async => WeatherFetchResult(
          notModified: false,
          data: parseWeatherResponse(
            _samplePayload(
              updatedAt: baseUpdatedAt + 3600,
              alerts: [
                {
                  'id': 'a1',
                  'type': '0204',
                  'level': 'red',
                  'title': '暴雨红色预警',
                  'pub_time': baseUpdatedAt,
                  'description': '正文1',
                },
                {
                  'id': 'a3',
                  'type': '0302',
                  'level': 'yellow',
                  'title': '雷电黄色预警',
                  'pub_time': baseUpdatedAt + 3600,
                  'description': '新预警正文',
                },
              ],
            ),
          ),
        ),
      );
      addTearDown(controller.dispose);

      expect(controller.topBannerAlert?.id, 'a1');
      await controller.dismissAlert('a1');
      expect(savedDismissed, contains('a1'));
      expect(controller.bannerAlerts.map((a) => a.id).toList(), ['a2']);
      // 半屏仍常驻显示所有生效预警。
      expect(controller.activeAlerts.map((a) => a.id).toList(), ['a1', 'a2']);

      // 服务端下发新预警 a3 后，a1 继续保持关闭，新预警 a3 出现在提示条。
      await controller.refresh(force: true);
      expect(controller.bannerAlerts.map((a) => a.id).toList(), ['a3']);
      expect(controller.activeAlerts.map((a) => a.id).toList(), ['a1', 'a3']);
    });
  });

  group('两处开关持久化与 WeatherStore 读写', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('nuist_weather_test_');
      AppDirectories.overrideForTesting(
        applicationDocuments: () async => Directory('${tempDir.path}/docs'),
        applicationSupport: () async => Directory('${tempDir.path}/support'),
        temporary: () async => Directory('${tempDir.path}/tmp'),
      );
      AppHomeWeatherBanner.instance.resetForTest(enabled: true);
    });

    tearDown(() async {
      AppHomeWeatherBanner.instance.resetForTest(enabled: true);
      AppDirectories.resetForTesting();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('首页天气 Banner 开关默认开启并持久化读写', () async {
      expect(AppHomeWeatherBanner.instance.value, isTrue);
      await AppHomeWeatherBanner.instance.set(false);
      expect(AppHomeWeatherBanner.instance.value, isFalse);

      AppHomeWeatherBanner.instance.resetForTest(enabled: true);
      await AppHomeWeatherBanner.instance.load();
      expect(AppHomeWeatherBanner.instance.value, isFalse);

      await AppHomeWeatherBanner.instance.set(true);
      AppHomeWeatherBanner.instance.resetForTest(enabled: false);
      await AppHomeWeatherBanner.instance.load();
      expect(AppHomeWeatherBanner.instance.value, isTrue);
    });

    test('课表日期天气底纹开关 TimetableSettings.showWeather 默认开启并往返序列化', () {
      const defaults = TimetableSettings();
      expect(defaults.showWeather, isTrue);

      final off = defaults.copyWith(showWeather: false);
      final parsedOff = TimetableSettings.fromJson(off.toJson());
      expect(parsedOff.showWeather, isFalse);

      // 兼容旧配置（无 showWeather 键时默认开启）。
      final legacy = TimetableSettings.fromJson(const {'scheduleName': '旧课表'});
      expect(legacy.showWeather, isTrue);
    });

    test('WeatherStore 缓存与已关闭预警 ID 读写往返', () async {
      final cache = WeatherCache(
        data: parseWeatherResponse(_samplePayload(updatedAt: baseUpdatedAt)),
        fetchedAt: baseNow,
        etag: '"tag-1"',
      );
      await WeatherStore.saveCache(cache);
      final loaded = await WeatherStore.readCache();
      expect(loaded?.etag, '"tag-1"');
      expect(loaded?.data.campus, '南京信息工程大学');

      await WeatherStore.saveDismissedAlertIds({'a1', 'a2'});
      final ids = await WeatherStore.readDismissedAlertIds();
      expect(ids, {'a1', 'a2'});
    });
  });

  group('Widget 交互、预警共享关闭、课表日期点击协调与窄屏防溢出', () {
    testWidgets('首页预警优先且只显示一条悬浮提示，关闭后恢复公告', (tester) async {
      final weather = WeatherController.test(
        now: () => baseNow,
        initialData: parseWeatherResponse(
          _samplePayload(
            updatedAt: baseUpdatedAt,
            alerts: [
              {
                'id': 'priority-alert',
                'level': 'red',
                'title': '暴雨红色预警',
                'pub_time': baseUpdatedAt,
                'description': '预警正文',
              },
            ],
          ),
        ),
        fetch: ({etag, lastModified}) async =>
            const WeatherFetchResult(notModified: true),
      );
      final announcements = AnnouncementController.test(
        fetch: ({etag, lastModified}) async => AnnouncementFetchResult(
          notModified: false,
          items: [
            Announcement(
              id: 'notice',
              title: '测试公告',
              summary: '',
              content: '',
              remind: AnnouncementRemind.badge,
            ),
          ],
        ),
      );
      addTearDown(weather.dispose);
      addTearDown(announcements.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: appLightTheme(),
          home: HomePage(
            weather: weather,
            announcements: announcements,
            registry: AppRegistry(const []),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AppNoticeBanner), findsOneWidget);
      expect(find.text('暴雨红色预警'), findsOneWidget);
      expect(find.text('测试公告'), findsNothing);

      await tester.tap(find.byKey(const Key('weather_alert_banner')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('weather_sheet')), findsOneWidget);
      await tester.tap(find.byKey(const Key('weather_sheet_close')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('weather_alert_banner_close')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('weather_alert_banner')), findsNothing);
      expect(find.byType(AppNoticeBanner), findsOneWidget);
      expect(find.text('测试公告'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('首页 Banner 显隐控制、点击弹出半屏、预警展开与日期切换', (tester) async {
      final enabled = ValueNotifier<bool>(true);
      addTearDown(enabled.dispose);
      final data = parseWeatherResponse(
        _samplePayload(updatedAt: baseUpdatedAt),
      );
      final weather = WeatherController.test(
        now: () => baseNow,
        initialData: data,
        initialDismissedAlertIds: {'alert-red'},
        fetch: ({etag, lastModified}) async =>
            const WeatherFetchResult(notModified: true),
      );
      addTearDown(weather.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: appLightTheme(),
          home: Scaffold(
            body: WeatherHomeBanner(
              controller: weather,
              enabledListenable: enabled,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('weather_home_banner')), findsOneWidget);
      expect(find.text('23°'), findsOneWidget);
      expect(find.text('午后转多云，傍晚风力略大'), findsOneWidget);

      // 关闭开关后隐藏。
      enabled.value = false;
      await tester.pump();
      expect(find.byKey(const Key('weather_home_banner')), findsNothing);

      // 重新开启并点击弹出半屏。
      enabled.value = true;
      await tester.pump();
      await tester.tap(find.byKey(const Key('weather_home_banner')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('weather_sheet')), findsOneWidget);
      // 即使 alert-red 在提示条中已关闭，半屏顶部仍常驻展示全部生效预警。
      expect(
        find.byKey(const ValueKey('weather_sheet_alert_alert-red')),
        findsOneWidget,
      );
      expect(find.text('请避免外出，注意低洼路段积水。'), findsNothing);

      // 点击预警卡片展开正文。
      await tester.tap(
        find.byKey(const ValueKey('weather_sheet_alert_alert-red')),
      );
      await tester.pumpAndSettle();
      expect(find.text('请避免外出，注意低洼路段积水。'), findsOneWidget);

      // 默认定位今天（2026-03-02），切换到昨日（2026-03-01）显示空逐小时提示。
      expect(
        find.byKey(const ValueKey('weather_day_detail_2026-03-02')),
        findsOneWidget,
      );
      final dayItem = find.byKey(const ValueKey('weather_day_item_2026-03-01'));
      await tester.ensureVisible(dayItem);
      await tester.pumpAndSettle();
      await tester.tap(dayItem);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('weather_day_detail_2026-03-01')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('weather_hourly_empty')), findsOneWidget);
      expect(find.text('暂无逐小时预报'), findsOneWidget);
    });

    testWidgets('缓存超 24 小时时首页 Banner 不展示过期实况温度', (tester) async {
      final staleUpdatedAt =
          baseNow
              .subtract(const Duration(hours: 25))
              .toUtc()
              .millisecondsSinceEpoch ~/
          1000;
      final weather = WeatherController.test(
        now: () => baseNow,
        initialData: parseWeatherResponse(
          _samplePayload(updatedAt: staleUpdatedAt),
        ),
        fetch: ({etag, lastModified}) async =>
            const WeatherFetchResult(notModified: true),
      );
      addTearDown(weather.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: appLightTheme(),
          home: Scaffold(body: WeatherHomeBanner(controller: weather)),
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('weather_home_banner')), findsNothing);
    });

    testWidgets('首页与课表预警提示条共享同一已关闭状态', (tester) async {
      final weather = WeatherController.test(
        now: () => baseNow,
        initialData: parseWeatherResponse(
          _samplePayload(
            updatedAt: baseUpdatedAt,
            alerts: [
              {
                'id': 'shared-1',
                'type': '0204',
                'level': 'red',
                'title': '暴雨红色预警',
                'pub_time': baseUpdatedAt,
                'description': '共享预警正文',
              },
            ],
          ),
        ),
        fetch: ({etag, lastModified}) async =>
            const WeatherFetchResult(notModified: true),
      );
      addTearDown(weather.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: appLightTheme(),
          home: Scaffold(
            body: Column(
              children: [
                WeatherAlertBanner(controller: weather),
                WeatherAlertBanner(controller: weather),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('weather_alert_banner')), findsNWidgets(2));

      // 关闭其中一条，两处提示条同步消失。
      await tester.tap(
        find.byKey(const Key('weather_alert_banner_close')).first,
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('weather_alert_banner')), findsNothing);
    });

    testWidgets('课表日期横排显示天气底纹、点击定位该日且不破坏 unplaced 与长按调课', (tester) async {
      // 2026-03-02 为周一，第 1 周周一=2026-03-02，周二=2026-03-03，周三=2026-03-04（仅小时数据）。
      final tt = TimetableController.instance;
      tt.debugReset();
      addTearDown(tt.debugReset);
      tt.debugSetSnapshot(
        TimetableSnapshot(
          courses: const [],
          periods: TimetableController.defaultPeriods(),
          settings: TimetableSettings(
            termStartDate: DateTime(2026, 3, 2),
            showWeather: true,
          ),
        ),
        viewingWeek: 1,
      );
      await tester.runAsync(
        () => tt.addScheduleEvent(
          ScheduleEvent(
            id: 'late-evt',
            title: '夜间讲座',
            kind: ScheduleKind.other,
            source: ScheduleSource.manual,
            date: DateTime(2026, 3, 3),
            start: const TimeOfDayMinutes(22, 30),
            end: const TimeOfDayMinutes(23, 30),
          ),
        ),
      );

      final weather = WeatherController.test(
        now: () => baseNow,
        initialData: parseWeatherResponse(
          _samplePayload(updatedAt: baseUpdatedAt),
        ),
        fetch: ({etag, lastModified}) async =>
            const WeatherFetchResult(notModified: true),
      );
      addTearDown(weather.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: appLightTheme(),
          home: Scaffold(
            body: ListenableBuilder(
              listenable: tt,
              builder: (_, _) =>
                  WeekGrid(week: 1, controller: tt, weatherController: weather),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 周一(03-02)和周二(03-03)命中完整逐日预报，周三(03-04) skycon == null 不显示底纹。
      expect(
        find.byKey(const Key('day_header_weather_watermark')),
        findsNWidgets(2),
      );

      // 周一没有 unplaced，点击弹出天气半屏并直接定位到 2026-03-02。
      await tester.tap(find.byKey(const ValueKey('day_header_weather_1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('weather_sheet')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('weather_day_detail_2026-03-02')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('weather_sheet_close')));
      await tester.pumpAndSettle();

      // 周二有 unplaced 日程，点击仍保留原有 unplaced 弹层行为，且弹层内提供查看当日天气入口。
      await tester.tap(find.byKey(const ValueKey('day_header_unplaced_2')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('unplaced_events_sheet')), findsOneWidget);
      expect(
        find.byKey(const Key('unplaced_sheet_weather_entry')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('unplaced_sheet_weather_entry')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('weather_sheet')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('weather_day_detail_2026-03-03')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('weather_sheet_close')));
      await tester.pumpAndSettle();

      // 关闭课表天气开关后，底纹立即消失。
      await tester.runAsync(
        () => tt.updateSettings(tt.settings.copyWith(showWeather: false)),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('day_header_weather_watermark')),
        findsNothing,
      );
    });

    testWidgets('360dp 窄屏与大字号下深色模式无 RenderFlex 溢出', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final weather = WeatherController.test(
        now: () => baseNow,
        initialData: parseWeatherResponse(
          _samplePayload(updatedAt: baseUpdatedAt),
        ),
        fetch: ({etag, lastModified}) async =>
            const WeatherFetchResult(notModified: true),
      );
      addTearDown(weather.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: appDarkTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.35)),
            child: child!,
          ),
          home: Scaffold(
            body: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                WeatherAlertBanner(
                  controller: weather,
                  padding: const EdgeInsets.only(bottom: 8),
                ),
                WeatherHomeBanner(controller: weather),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const Key('weather_home_banner')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('weather_sheet')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('横向逐日自适应焦点与吸附几何纯函数', () {
    test('16 天可滚动场景下任意目标索引与焦点框像素级重合且首尾完整可见', () {
      const n = 16;
      const viewportWidth = 360.0;
      const itemWidth = 68.0;
      const itemGap = 8.0;
      const paddingH = 4.0;
      const stride = itemWidth + itemGap;

      final maxExtent = weatherDailyMaxScrollExtent(
        itemCount: n,
        viewportWidth: viewportWidth,
        itemWidth: itemWidth,
        itemGap: itemGap,
        paddingH: paddingH,
      );
      expect(maxExtent, greaterThan(0));

      for (var i = 0; i < n; i++) {
        final offset = weatherDailyTargetOffset(
          index: i,
          itemCount: n,
          maxScrollExtent: maxExtent,
        );
        expect(
          weatherDailyFocusIndex(
            offset: offset,
            itemCount: n,
            maxScrollExtent: maxExtent,
          ),
          i,
        );

        final frameLeft = weatherDailyFrameLeft(
          offset: offset,
          selectedIndex: i,
          itemCount: n,
          viewportWidth: viewportWidth,
          itemWidth: itemWidth,
          itemGap: itemGap,
          paddingH: paddingH,
          maxScrollExtent: maxExtent,
        );
        final itemLeftInViewport = paddingH + i * stride - offset;
        expect(frameLeft, closeTo(itemLeftInViewport, 1e-6));
      }

      // 首项靠左边界，末项右缘完整贴合视口右内边距，不会被截断。
      expect(
        weatherDailyFrameLeft(
          offset: 0,
          selectedIndex: 0,
          itemCount: n,
          viewportWidth: viewportWidth,
          itemWidth: itemWidth,
          itemGap: itemGap,
          paddingH: paddingH,
          maxScrollExtent: maxExtent,
        ),
        closeTo(paddingH, 1e-6),
      );
      final lastFrameLeft = weatherDailyFrameLeft(
        offset: maxExtent,
        selectedIndex: n - 1,
        itemCount: n,
        viewportWidth: viewportWidth,
        itemWidth: itemWidth,
        itemGap: itemGap,
        paddingH: paddingH,
        maxScrollExtent: maxExtent,
      );
      expect(
        lastFrameLeft + itemWidth,
        closeTo(viewportWidth - paddingH, 1e-6),
      );
    });

    test('宽屏无需滚动或单项场景下焦点框直接对齐选中项', () {
      const viewportWidth = 1200.0;
      const itemWidth = 68.0;
      const itemGap = 8.0;
      const paddingH = 4.0;

      final maxExtent = weatherDailyMaxScrollExtent(
        itemCount: 4,
        viewportWidth: viewportWidth,
        itemWidth: itemWidth,
        itemGap: itemGap,
        paddingH: paddingH,
      );
      expect(maxExtent, 0.0);
      expect(
        weatherDailyTargetOffset(
          index: 2,
          itemCount: 4,
          maxScrollExtent: maxExtent,
        ),
        0.0,
      );
      expect(
        weatherDailyFrameLeft(
          offset: 0,
          selectedIndex: 2,
          itemCount: 4,
          viewportWidth: viewportWidth,
          itemWidth: itemWidth,
          itemGap: itemGap,
          paddingH: paddingH,
          maxScrollExtent: maxExtent,
        ),
        closeTo(paddingH + 2 * (itemWidth + itemGap), 1e-6),
      );
    });
  });

  group('横向逐日选择器初始定位、点击跳转与滚动联动', () {
    testWidgets('16 天半屏初始自动对齐指定日期、滚动吸附联动逐小时预报且点击平滑跳转', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final prodNow = DateTime(2026, 12, 13, 10, 0);
      final prodUpdatedAt = prodNow.toUtc().millisecondsSinceEpoch ~/ 1000;
      final days16 = [
        for (var i = 0; i < 16; i++)
          {
            'date': formatWeatherDateKey(
              DateTime(2026, 12, 12).add(Duration(days: i)),
            ),
            'skycon': i == 15 ? 'CLOUDY' : 'LIGHT_RAIN',
            'temp_min': 3.0 + (i % 4),
            'temp_max': 10.0 + (i % 5),
            'precip_prob': 70.0,
            'wind_speed': 12.0,
            'sunrise': '06:58',
            'sunset': '17:02',
            'hours': i == 15
                ? <Map<String, dynamic>>[]
                : [
                    {
                      'h': 10,
                      'skycon': 'LIGHT_RAIN',
                      'temp': 8.0 + i * 0.5,
                      'prob': 70.0,
                    },
                  ],
          },
      ];
      final weather = WeatherController.test(
        now: () => prodNow,
        initialData: parseWeatherResponse({
          'campus': 'nuist',
          'updated_at': prodUpdatedAt,
          'alerts_updated_at': prodUpdatedAt,
          'realtime': {
            'skycon': 'MODERATE_RAIN',
            'temp': 8.5,
            'apparent_temp': 6.2,
            'humidity': 0.88,
            'wind_speed': 14.3,
            'wind_dir': 22.75,
            'aqi': 35.0,
            'keypoint': '20分钟后雨渐小，转为小雨',
          },
          'alerts': const <Map<String, dynamic>>[],
          'days': days16,
        }),
        fetch: ({etag, lastModified}) async =>
            const WeatherFetchResult(notModified: true),
      );
      addTearDown(weather.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: appLightTheme(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showWeatherSheet(
                  context,
                  controller: weather,
                  initialDate: '2026-12-20',
                ),
                child: const Text('打开天气'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开天气'));
      await tester.pumpAndSettle();

      // 初始直接定位到 2026-12-20（索引 8），且横向列表已自动对齐到对应 targetOffset。
      expect(find.text('南信大天气'), findsOneWidget);
      expect(
        find.byKey(const Key('weather_daily_focus_frame')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('weather_day_detail_2026-12-20')),
        findsOneWidget,
      );
      final listFinder = find.byKey(const Key('weather_sheet_daily_list'));
      final listView = tester.widget<SingleChildScrollView>(listFinder);
      final sc = listView.controller!;
      final maxExtent = sc.position.maxScrollExtent;
      expect(maxExtent, greaterThan(0));
      expect(
        sc.offset,
        closeTo(
          weatherDailyTargetOffset(
            index: 8,
            itemCount: 16,
            maxScrollExtent: maxExtent,
          ),
          1.0,
        ),
      );

      // 向左大幅拖动滚动到最右端，松手后自动吸附到最后一天（2026-12-27）并联动显示空逐小时态。
      await tester.fling(listFinder, const Offset(-1600, 0), 2200);
      await tester.pumpAndSettle();
      expect(sc.offset, closeTo(maxExtent, 1.0));
      expect(
        find.byKey(const ValueKey('weather_day_detail_2026-12-27')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('weather_hourly_empty')), findsOneWidget);
      expect(find.text('暂无逐小时预报'), findsOneWidget);

      // 点击当前可视区内的倒数第三天（2026-12-25，索引 13），平滑跳转并同步切换逐小时预报。
      await tester.tap(
        find.byKey(const ValueKey('weather_day_item_2026-12-25')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('weather_day_detail_2026-12-25')),
        findsOneWidget,
      );
      expect(find.byKey(const Key('weather_hourly_list')), findsOneWidget);
      expect(
        sc.offset,
        closeTo(
          weatherDailyTargetOffset(
            index: 13,
            itemCount: 16,
            maxScrollExtent: maxExtent,
          ),
          1.0,
        ),
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('已过去日期/小时判定与逐小时自动对齐纯函数', () {
    test('isWeatherPastDay 与 isWeatherPastHour 准确区分过去、当前与未来', () {
      const today = '2026-12-13';
      expect(isWeatherPastDay('2026-12-12', today), isTrue);
      expect(isWeatherPastDay('2026-12-13', today), isFalse);
      expect(isWeatherPastDay('2026-12-14', today), isFalse);

      // 昨天全部小时均为已过去。
      expect(
        isWeatherPastHour(
          dateKey: '2026-12-12',
          hour: 23,
          todayKey: today,
          nowHour: 10,
        ),
        isTrue,
      );
      // 今天早于当前小时为已过去，当前小时及以后为未过去。
      expect(
        isWeatherPastHour(
          dateKey: today,
          hour: 9,
          todayKey: today,
          nowHour: 10,
        ),
        isTrue,
      );
      expect(
        isWeatherPastHour(
          dateKey: today,
          hour: 10,
          todayKey: today,
          nowHour: 10,
        ),
        isFalse,
      );
      expect(
        isWeatherPastHour(
          dateKey: today,
          hour: 11,
          todayKey: today,
          nowHour: 10,
        ),
        isFalse,
      );
      // 未来日期所有小时均非已过去。
      expect(
        isWeatherPastHour(
          dateKey: '2026-12-14',
          hour: 0,
          todayKey: today,
          nowHour: 10,
        ),
        isFalse,
      );
    });

    test('weatherHourlyInitialOffset 今天对齐当前小时并钳制，其他日期归零', () {
      final today24 = WeatherDay(
        date: '2026-12-13',
        skycon: 'LIGHT_SNOW',
        hours: [
          for (var h = 0; h < 24; h++)
            WeatherHour(h: h, skycon: 'LIGHT_SNOW', temp: 2.0),
        ],
      );
      final tomorrow24 = WeatherDay(
        date: '2026-12-14',
        skycon: 'CLEAR_DAY',
        hours: [
          for (var h = 0; h < 24; h++)
            WeatherHour(h: h, skycon: 'CLEAR_DAY', temp: 5.0),
        ],
      );

      expect(
        weatherHourlyInitialOffset(
          day: today24,
          todayKey: '2026-12-13',
          nowHour: 14,
          itemWidth: 58,
          itemGap: 8,
          maxScrollExtent: 1200,
        ),
        closeTo(14 * 66.0, 1e-6),
      );
      // 接近末尾时钳制到 maxScrollExtent。
      expect(
        weatherHourlyInitialOffset(
          day: today24,
          todayKey: '2026-12-13',
          nowHour: 23,
          itemWidth: 58,
          itemGap: 8,
          maxScrollExtent: 1200,
        ),
        1200.0,
      );
      // 非今天回到起点 0。
      expect(
        weatherHourlyInitialOffset(
          day: tomorrow24,
          todayKey: '2026-12-13',
          nowHour: 14,
          itemWidth: 58,
          itemGap: 8,
          maxScrollExtent: 1200,
        ),
        0.0,
      );
    });
  });

  group('半屏顶部摘要随日期联动与切回今天对齐当前小时', () {
    testWidgets('切换非今天隐藏实况 keypoint 并切摘要，切回今天恢复实况并自动对齐当前小时', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final prodNow = DateTime(2026, 12, 13, 14, 20);
      final prodUpdatedAt = prodNow.toUtc().millisecondsSinceEpoch ~/ 1000;
      final days = [
        {
          'date': '2026-12-12',
          'skycon': 'LIGHT_SNOW',
          'temp_min': -1.0,
          'temp_max': 4.0,
          'precip_prob': 40.0,
          'wind_speed': 9.0,
          'sunrise': '06:57',
          'sunset': '17:02',
          'hours': [
            for (var h = 0; h < 24; h++)
              {'h': h, 'skycon': 'LIGHT_SNOW', 'temp': 1.0, 'prob': 30.0},
          ],
        },
        {
          'date': '2026-12-13',
          'skycon': 'MODERATE_SNOW',
          'temp_min': 0.0,
          'temp_max': 6.0,
          'precip_prob': 70.0,
          'wind_speed': 12.0,
          'sunrise': '06:58',
          'sunset': '17:02',
          'hours': [
            for (var h = 0; h < 24; h++)
              {'h': h, 'skycon': 'MODERATE_SNOW', 'temp': 3.0, 'prob': 60.0},
          ],
        },
        {
          'date': '2026-12-14',
          'skycon': 'CLEAR_DAY',
          'temp_min': 2.0,
          'temp_max': 11.0,
          'precip_prob': 5.0,
          'wind_speed': 8.0,
          'sunrise': '06:59',
          'sunset': '17:03',
          'hours': [
            for (var h = 0; h < 24; h++)
              {'h': h, 'skycon': 'CLEAR_DAY', 'temp': 7.0, 'prob': 0.0},
          ],
        },
      ];
      final weather = WeatherController.test(
        now: () => prodNow,
        initialData: parseWeatherResponse({
          'campus': 'nuist',
          'updated_at': prodUpdatedAt,
          'alerts_updated_at': prodUpdatedAt,
          'realtime': {
            'skycon': 'MODERATE_SNOW',
            'temp': 3.2,
            'apparent_temp': 0.5,
            'humidity': 0.85,
            'wind_speed': 12.0,
            'wind_dir': 22.75,
            'aqi': 35.0,
            'keypoint': '20分钟后雪渐小',
          },
          'alerts': const <Map<String, dynamic>>[],
          'days': days,
        }),
        fetch: ({etag, lastModified}) async =>
            const WeatherFetchResult(notModified: true),
      );
      addTearDown(weather.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: appDarkTheme(),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showWeatherSheet(context, controller: weather),
                child: const Text('打开天气'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开天气'));
      await tester.pumpAndSettle();

      // 初始为今天：顶部面板展示实况与 keypoint，逐小时列表自动对齐当前小时（14:00）。
      expect(find.text('20分钟后雪渐小'), findsOneWidget);
      final hourlyFinder = find.byKey(const Key('weather_hourly_list'));
      final hourlyController = tester
          .widget<ListView>(hourlyFinder)
          .controller!;
      expect(hourlyController.offset, greaterThan(0));

      // 点击切换到明天（2026-12-14）：顶部面板不再显示今天实况 keypoint，逐小时列表回到起点 0。
      await tester.tap(
        find.byKey(const ValueKey('weather_day_item_2026-12-14')),
      );
      await tester.pumpAndSettle();
      expect(find.text('20分钟后雪渐小'), findsNothing);
      expect(find.text('明天 · 2026-12-14'), findsOneWidget);
      expect(hourlyController.offset, closeTo(0.0, 1.0));

      // 切回今天（2026-12-13）：恢复实况 keypoint 且逐小时列表重新对齐到当前小时（14:00）。
      await tester.tap(
        find.byKey(const ValueKey('weather_day_item_2026-12-13')),
      );
      await tester.pumpAndSettle();
      expect(find.text('20分钟后雪渐小'), findsOneWidget);
      expect(hourlyController.offset, greaterThan(0));
      expect(tester.takeException(), isNull);
    });
  });

  group('天气图标去重与雨夹雪支持', () {
    const allKnownSkycons = <String>[
      'CLEAR_DAY',
      'CLEAR_NIGHT',
      'PARTLY_CLOUDY_DAY',
      'PARTLY_CLOUDY_NIGHT',
      'CLOUDY',
      'LIGHT_RAIN',
      'MODERATE_RAIN',
      'HEAVY_RAIN',
      'STORM_RAIN',
      'SLEET',
      'LIGHT_SNOW',
      'MODERATE_SNOW',
      'HEAVY_SNOW',
      'STORM_SNOW',
      'FOG',
      'LIGHT_HAZE',
      'MODERATE_HAZE',
      'HEAVY_HAZE',
      'DUST',
      'SAND',
      'WIND',
    ];

    test('全部 21 种天气现象均有中文标签且包含雨夹雪 SLEET', () {
      expect(weatherSkyconLabel('SLEET'), '雨夹雪');
      for (final code in allKnownSkycons) {
        expect(weatherSkyconLabel(code), isNot('未知'), reason: code);
      }
    });

    testWidgets('全部 21 种天气图标各自独立绘制、无重复复用', (tester) async {
      final signatures = <String, String>{};
      for (final code in allKnownSkycons) {
        await tester.pumpWidget(
          MaterialApp(
            home: Center(
              child: WeatherIcon(skycon: code, color: Colors.black, size: 48),
            ),
          ),
        );
        final customPaint = tester.widget<CustomPaint>(
          find.descendant(
            of: find.byType(WeatherIcon),
            matching: find.byType(CustomPaint),
          ),
        );
        final painter = customPaint.painter!;
        final bytes = await tester.runAsync(() async {
          final recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder);
          painter.paint(canvas, const Size(48, 48));
          final picture = recorder.endRecording();
          final image = await picture.toImage(48, 48);
          final data = await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          image.dispose();
          picture.dispose();
          return data!.buffer.asUint8List();
        });
        expect(bytes, isNotNull, reason: code);
        expect(bytes!.any((b) => b != 0), isTrue, reason: '$code 绘制为空白');
        final key = base64Encode(bytes);
        expect(
          signatures.containsKey(key),
          isFalse,
          reason: '$code 与 ${signatures[key]} 绘制完全相同',
        );
        signatures[key] = code;
      }
      expect(signatures.length, allKnownSkycons.length);
    });
  });
}
