import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nuist_sta_app/core/auth/portal_exceptions.dart';
import 'package:nuist_sta_app/mini_apps/campus_map/campus_building_model.dart';
import 'package:nuist_sta_app/mini_apps/campus_map/campus_building_model_page.dart';
import 'package:nuist_sta_app/mini_apps/campus_map/campus_map_api.dart';
import 'package:nuist_sta_app/mini_apps/campus_map/campus_map_canvas.dart';
import 'package:nuist_sta_app/mini_apps/campus_map/campus_map_data.dart';
import 'package:nuist_sta_app/mini_apps/campus_map/campus_map_photos.dart';
import 'package:nuist_sta_app/mini_apps/campus_map/campus_map_proxy.dart';
import 'package:nuist_sta_app/mini_apps/campus_map/campus_map_source.dart';
import 'package:nuist_sta_app/mini_apps/campus_map/campus_photo_gallery_page.dart';
// ignore: depend_on_referenced_packages
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

typedef _AdapterHandler = FutureOr<ResponseBody> Function(RequestOptions);

class _FakeAdapter implements HttpClientAdapter {
  _FakeAdapter(this.handler);

  final _AdapterHandler handler;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

class _ProxyStubSource
    implements
        CampusBuildingModelSource,
        CampusBuildingPhotosSource,
        CampusMapResourceProxySource {
  _ProxyStubSource(this.proxyOrigin);

  final Uri proxyOrigin;
  final Uri upstreamOrigin = Uri.parse('https://map.example.test/');
  final List<CampusPhoto> photos = const [
    CampusPhoto(
      id: 1,
      url: 'https://map.example.test/photos/library.jpg',
      caption: '图书馆正面',
    ),
  ];

  @override
  Future<Uri?> ensureResourceProxy() async => proxyOrigin;

  @override
  Uri rewriteResourceUri(Uri uri, {Uri? proxyOrigin}) =>
      CampusMapProxy.rewriteUri(
        uri,
        upstreamOrigin: upstreamOrigin,
        proxyOrigin: proxyOrigin ?? this.proxyOrigin,
      );

  @override
  String rewriteStyleForProxy(String styleString, {Uri? proxyOrigin}) =>
      CampusMapProxy.rewriteStyleJson(
        styleString,
        upstreamOrigin: upstreamOrigin,
        proxyOrigin: proxyOrigin ?? this.proxyOrigin,
      );

  @override
  Future<CampusBuildingModel?> loadBuildingModel(String buildingId) async =>
      CampusBuildingModel(
        url: Uri.parse('https://map.example.test/models/lib.glb'),
        floors: const [CampusModelFloor(levelIndex: 0, displayName: '1F')],
      );

  @override
  Uri buildingModelViewerUri(String buildingId, {int? levelIndex}) => Uri.https(
    'map.example.test',
    '/admin/model-viewer.html',
    {'building_id': buildingId, 'floor': levelIndex?.toString() ?? 'all'},
  );

  @override
  Future<List<CampusPhoto>> loadBuildingPhotos(String buildingId) async =>
      photos;
}

class _FakeWebViewPlatform extends WebViewPlatform {
  final controllers = <_FakeWebViewController>[];

  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) {
    final controller = _FakeWebViewController(params);
    controllers.add(controller);
    return controller;
  }

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) => _FakeNavigationDelegate(params);

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) => _FakeWebViewWidget(params);
}

class _FakeWebViewController extends PlatformWebViewController {
  _FakeWebViewController(super.params) : super.implementation();

  final channels = <String, JavaScriptChannelParams>{};
  late _FakeNavigationDelegate delegate;
  Uri? loaded;

  @override
  Future<void> setJavaScriptMode(JavaScriptMode javaScriptMode) async {}

  @override
  Future<void> addJavaScriptChannel(JavaScriptChannelParams params) async =>
      channels[params.name] = params;

  @override
  Future<void> runJavaScript(String javaScript) async {}

  @override
  Future<void> setPlatformNavigationDelegate(
    PlatformNavigationDelegate handler,
  ) async => delegate = handler as _FakeNavigationDelegate;

  @override
  Future<void> loadRequest(LoadRequestParams params) async =>
      loaded = params.uri;
}

class _FakeNavigationDelegate extends PlatformNavigationDelegate {
  _FakeNavigationDelegate(super.params) : super.implementation();

  late NavigationRequestCallback navigation;
  late WebResourceErrorCallback resourceError;

  @override
  Future<void> setOnPageStarted(PageEventCallback callback) async {}

  @override
  Future<void> setOnPageFinished(PageEventCallback callback) async {}

  @override
  Future<void> setOnNavigationRequest(
    NavigationRequestCallback callback,
  ) async => navigation = callback;

  @override
  Future<void> setOnWebResourceError(WebResourceErrorCallback callback) async =>
      resourceError = callback;

  @override
  Future<void> setOnHttpError(HttpResponseErrorCallback callback) async {}
}

class _FakeWebViewWidget extends PlatformWebViewWidget {
  _FakeWebViewWidget(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

class _DirectHttpOverrides extends HttpOverrides {}

Future<({int status, Map<String, String> headers, Uint8List body})> _httpGet(
  Uri uri, {
  String method = 'GET',
}) => HttpOverrides.runWithHttpOverrides(() async {
  final client = HttpClient();
  try {
    final req = await client.openUrl(method, uri);
    final res = await req.close();
    final bytes = await res.fold<List<int>>(
      <int>[],
      (acc, chunk) => acc..addAll(chunk),
    );
    final headers = <String, String>{};
    res.headers.forEach((name, values) {
      headers[name.toLowerCase()] = values.join(', ');
    });
    return (
      status: res.statusCode,
      headers: headers,
      body: Uint8List.fromList(bytes),
    );
  } finally {
    client.close(force: true);
  }
}, _DirectHttpOverrides());

Future<
  ({
    HttpClient client,
    HttpClientResponse response,
    StreamSubscription<List<int>> subscription,
  })
>
_openAndAwaitFirstChunk(Uri uri) =>
    HttpOverrides.runWithHttpOverrides(() async {
      final client = HttpClient();
      final req = await client.getUrl(uri);
      final res = await req.close();
      final firstChunk = Completer<void>();
      late final StreamSubscription<List<int>> sub;
      sub = res.listen(
        (chunk) {
          if (chunk.isNotEmpty && !firstChunk.isCompleted) {
            firstChunk.complete();
          }
        },
        onError: (Object _) {
          if (!firstChunk.isCompleted) firstChunk.complete();
        },
        onDone: () {
          if (!firstChunk.isCompleted) firstChunk.complete();
        },
      );
      await firstChunk.future;
      return (client: client, response: res, subscription: sub);
    }, _DirectHttpOverrides());

/// 等代理后台写盘全部结束后再读目录，统计 `savedAt` 匹配的元数据条数。
///
/// 不能在写盘期间轮询读取：Windows 上测试持有的读句柄会让代理覆盖元数据的
/// rename 失败，写入被静默丢弃，导致等待超时。
Future<void> _expectDiskCache(
  CampusMapProxy proxy,
  Directory directory,
  int expectedEntries,
  DateTime savedAt,
) async {
  await proxy.waitForCacheWrites();
  var entries = 0;
  await for (final entry in directory.list()) {
    if (entry is! File || !entry.path.endsWith('.meta.json')) continue;
    final metadata = jsonDecode(await entry.readAsString()) as Map;
    if (metadata['savedAtMs'] == savedAt.millisecondsSinceEpoch) entries++;
  }
  expect(entries, expectedEntries);
}

void main() {
  final upstream = Uri.parse('https://map.duohuo.org.cn/');
  final proxyOrigin = Uri.parse('http://127.0.0.1:45678');

  testWidgets('Windows 地图仅加载本机页面并将已知地点回传给详情入口', (tester) async {
    final previous = WebViewPlatform.instance;
    final platform = _FakeWebViewPlatform();
    WebViewPlatform.instance = platform;
    addTearDown(() {
      if (previous != null) WebViewPlatform.instance = previous;
    });
    const place = CampusPlace(id: 'building:1', name: '教学楼');
    CampusPlace? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: CampusMapCanvas(
          styleUrl: '{}',
          proxyOrigin: proxyOrigin,
          places: const [place],
          selectedPlace: null,
          floor: null,
          selectedRoom: null,
          onPlaceSelected: (p) => selected = p,
          onRoomSelected: (_) {},
        ),
      ),
    );
    final web = platform.controllers.single;
    expect(web.loaded, proxyOrigin.resolve('/desktop/map.html'));
    expect(
      await web.delegate.navigation(
        const NavigationRequest(
          url: 'https://example.test/',
          isMainFrame: true,
        ),
      ),
      NavigationDecision.prevent,
    );
    final send = web.channels['CampusMap']!.onMessageReceived;
    send(const JavaScriptMessage(message: 'ready'));
    send(const JavaScriptMessage(message: 'place:missing'));
    expect(selected, isNull);
    send(const JavaScriptMessage(message: 'place:building:1'));
    expect(selected, place);
  }, variant: TargetPlatformVariant.only(TargetPlatform.windows));

  group('CampusMapProxy URL & style rewriting', () {
    test('allows only whitelisted prefixes and rejects traversal', () {
      expect(CampusMapProxy.isAllowedPath('/martin/campus/14/1/2'), isTrue);
      expect(CampusMapProxy.isAllowedPath('/glyphs/Noto/0-255.pbf'), isTrue);
      expect(CampusMapProxy.isAllowedPath('/admin/model-viewer.html'), isTrue);
      expect(CampusMapProxy.isAllowedPath('/photos/abc.jpg'), isTrue);
      expect(CampusMapProxy.isAllowedPath('/models/lib.glb'), isTrue);
      expect(
        CampusMapProxy.isAllowedPath('/api/v1/buildings/b1/model'),
        isTrue,
      );

      expect(CampusMapProxy.isAllowedPath('/other/secret'), isFalse);
      expect(CampusMapProxy.isAllowedPath('/martin/../secret'), isFalse);
      expect(CampusMapProxy.isAllowedPath('/martin/%2e%2e/secret'), isFalse);
      expect(CampusMapProxy.isAllowedPath('//evil.test/martin/1'), isFalse);
      expect(CampusMapProxy.isAllowedPath(r'/martin/\evil'), isFalse);
      expect(CampusMapProxy.isAllowedPath(''), isFalse);
    });

    test('rewrites only same-origin allowed URIs', () {
      expect(
        CampusMapProxy.rewriteUri(
          Uri.parse('https://map.duohuo.org.cn/photos/a.jpg?size=1'),
          upstreamOrigin: upstream,
          proxyOrigin: proxyOrigin,
        ).toString(),
        'http://127.0.0.1:45678/photos/a.jpg?size=1',
      );
      expect(
        CampusMapProxy.rewriteUri(
          Uri.parse('https://other.example.com/photos/a.jpg'),
          upstreamOrigin: upstream,
          proxyOrigin: proxyOrigin,
        ).toString(),
        'https://other.example.com/photos/a.jpg',
      );
      expect(
        CampusMapProxy.rewriteUri(
          Uri.parse('https://map.duohuo.org.cn/forbidden/path'),
          upstreamOrigin: upstream,
          proxyOrigin: proxyOrigin,
        ).toString(),
        'https://map.duohuo.org.cn/forbidden/path',
      );
    });

    test('rewriteStyleJson rewrites tiles, sprites, glyphs, and data', () {
      final input = jsonEncode({
        'version': 8,
        'glyphs': 'https://map.duohuo.org.cn/glyphs/{fontstack}/{range}.pbf',
        'sprite': [
          {
            'id': 'default',
            'url': 'https://map.duohuo.org.cn/admin/vendor/sprite/sprite',
          },
          {
            'id': 'campus',
            'url': 'https://map.duohuo.org.cn/martin/sprite/campus',
          },
          {'id': 'external', 'url': 'https://cdn.example.test/sprite'},
        ],
        'sources': {
          'openmaptiles': {
            'type': 'vector',
            'tiles': ['https://map.duohuo.org.cn/martin/campus/{z}/{x}/{y}'],
          },
          'extra': {
            'type': 'vector',
            'url': 'https://map.duohuo.org.cn/martin/campus',
          },
          'overlay': {
            'type': 'geojson',
            'data': 'https://map.duohuo.org.cn/api/v1/features',
          },
          'thirdparty': {
            'type': 'raster',
            'tiles': ['https://tiles.example.test/{z}/{x}/{y}.png'],
          },
        },
        'layers': [],
      });

      final output = jsonDecode(
        CampusMapProxy.rewriteStyleJson(
          input,
          upstreamOrigin: upstream,
          proxyOrigin: proxyOrigin,
        ),
      ) as Map<String, dynamic>;

      expect(
        output['glyphs'],
        'http://127.0.0.1:45678/glyphs/{fontstack}/{range}.pbf',
      );
      expect(output['sprite'], [
        {
          'id': 'default',
          'url': 'http://127.0.0.1:45678/admin/vendor/sprite/sprite',
        },
        {'id': 'campus', 'url': 'http://127.0.0.1:45678/martin/sprite/campus'},
        {'id': 'external', 'url': 'https://cdn.example.test/sprite'},
      ]);
      final sources = output['sources'] as Map<String, dynamic>;
      expect(sources['openmaptiles']['tiles'], [
        'http://127.0.0.1:45678/martin/campus/{z}/{x}/{y}',
      ]);
      expect(sources['extra']['url'], 'http://127.0.0.1:45678/martin/campus');
      expect(
        sources['overlay']['data'],
        'http://127.0.0.1:45678/api/v1/features',
      );
      expect(sources['thirdparty']['tiles'], [
        'https://tiles.example.test/{z}/{x}/{y}.png',
      ]);

      // String sprite & malformed JSON
      final stringSprite = jsonEncode({
        'version': 8,
        'sprite': 'https://map.duohuo.org.cn/martin/sprite/campus',
        'sources': {},
        'layers': [],
      });
      final decodedStringSprite = jsonDecode(
        CampusMapProxy.rewriteStyleJson(
          stringSprite,
          upstreamOrigin: upstream,
          proxyOrigin: proxyOrigin,
        ),
      ) as Map<String, dynamic>;
      expect(
        decodedStringSprite['sprite'],
        'http://127.0.0.1:45678/martin/sprite/campus',
      );
      expect(
        CampusMapProxy.rewriteStyleJson(
          '{bad json',
          upstreamOrigin: upstream,
          proxyOrigin: proxyOrigin,
        ),
        '{bad json',
      );
    });
  });

  group('CampusMapProxy HTTP forwarding & caching', () {
    test('forwards binary tiles, strips gzip/length/cookie, handles 204/HEAD/403/405', () async {
      final tileBytes = Uint8List.fromList([0x1a, 0x02, 0x03, 0x04, 0x05]);
      final adapter = _FakeAdapter((request) {
        if (request.uri.path == '/martin/campus/14/1/2') {
          return ResponseBody.fromBytes(
            tileBytes,
            200,
            headers: {
              'content-type': ['application/x-protobuf'],
              'content-encoding': ['gzip'],
              'content-length': ['999'],
              'set-cookie': ['secret=1'],
              'etag': ['"tile-etag"'],
              'cache-control': ['no-cache'],
            },
          );
        }
        if (request.uri.path == '/martin/campus/14/0/0') {
          return ResponseBody.fromBytes(const <int>[], 204);
        }
        if (request.uri.path == '/api/v1/buildings/b1/model') {
          return ResponseBody.fromString(
            jsonEncode({
              'code': 'ok',
              'message': 'ok',
              'data': {
                'url': 'https://map.duohuo.org.cn/models/b1.glb',
                'floors': [
                  {
                    'level_index': 0,
                    'url': 'https://map.duohuo.org.cn/models/b1-0.glb?v=2',
                  },
                ],
              },
            }),
            200,
            headers: {
              'content-type': ['application/json; charset=utf-8'],
            },
          );
        }
        if (request.uri.path == '/photos/fail.jpg') {
          throw DioException.connectionError(
            requestOptions: request,
            reason: 'offline',
          );
        }
        return ResponseBody.fromString('not found', 404);
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final proxy = CampusMapProxy(
        dio: dio,
        upstreamOrigin: upstream,
        cacheDirectoryProvider: () async => null,
      );
      addTearDown(() async {
        await proxy.close();
        dio.close();
      });

      final origin = await proxy.start();
      expect(origin.host, '127.0.0.1');

      // 200 binary tile: gzip/set-cookie stripped, exact decoded bytes & content-length
      final tileRes = await _httpGet(
        origin.replace(path: '/martin/campus/14/1/2'),
      );
      expect(tileRes.status, 200);
      expect(tileRes.body, equals(tileBytes));
      expect(tileRes.headers['content-encoding'], isNull);
      expect(tileRes.headers['set-cookie'], isNull);
      expect(tileRes.headers['content-length'], '${tileBytes.length}');
      expect(tileRes.headers['etag'], '"tile-etag"');
      expect(tileRes.headers['content-type'], 'application/x-protobuf');

      // 204 empty tile
      final emptyRes = await _httpGet(
        origin.replace(path: '/martin/campus/14/0/0'),
      );
      expect(emptyRes.status, 204);
      expect(emptyRes.body, isEmpty);

      // HEAD returns headers without body
      final headRes = await _httpGet(
        origin.replace(path: '/martin/campus/14/1/2'),
        method: 'HEAD',
      );
      expect(headRes.status, 200);
      expect(headRes.body, isEmpty);

      // Model JSON rewrites same-origin URLs to relative paths
      final modelRes = await _httpGet(
        origin.replace(path: '/api/v1/buildings/b1/model'),
      );
      expect(modelRes.status, 200);
      final modelJson =
          jsonDecode(utf8.decode(modelRes.body)) as Map<String, dynamic>;
      expect(modelJson['data']['url'], '/models/b1.glb');
      expect(modelJson['data']['floors'][0]['url'], '/models/b1-0.glb?v=2');

      // Upstream error -> 502
      final errRes = await _httpGet(origin.replace(path: '/photos/fail.jpg'));
      expect(errRes.status, 502);

      // Disallowed path -> 403
      final forbiddenRes = await _httpGet(
        origin.replace(path: '/secret/admin'),
      );
      expect(forbiddenRes.status, 403);

      // POST -> 405
      final postRes = await _httpGet(
        origin.replace(path: '/martin/campus/14/1/2'),
        method: 'POST',
      );
      expect(postRes.status, 405);
    });

    test('disk cache serves glyphs offline, revalidates tiles with 304, and falls back to stale on error', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'campus_proxy_test_',
      );
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      var glyphCalls = 0;
      var tileMode = 'initial';
      var now = DateTime.utc(2026);
      final tileRequests = <RequestOptions>[];
      final adapter = _FakeAdapter((request) {
        if (request.uri.path.startsWith('/glyphs/')) {
          glyphCalls++;
          return ResponseBody.fromBytes(
            utf8.encode('glyph-data-$glyphCalls'),
            200,
            headers: {
              'content-type': ['application/octet-stream'],
            },
          );
        }
        if (request.uri.path == '/martin/campus/14/9/9') {
          tileRequests.add(request);
          if (tileMode == 'initial') {
            return ResponseBody.fromBytes(
              const [1, 2, 3, 4],
              200,
              headers: {
                'content-type': ['application/x-protobuf'],
                'etag': ['"v1"'],
              },
            );
          }
          if (tileMode == '304') {
            return ResponseBody.fromBytes(
              const <int>[],
              304,
              headers: {
                'etag': ['"v1"'],
              },
            );
          }
          throw DioException.connectionError(
            requestOptions: request,
            reason: 'network down',
          );
        }
        return ResponseBody.fromString('not found', 404);
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final proxy = CampusMapProxy(
        dio: dio,
        upstreamOrigin: upstream,
        cacheDirectoryProvider: () async => tempDir,
        now: () => now,
      );
      addTearDown(() async {
        await proxy.close();
        dio.close();
      });

      final origin = await proxy.start();

      // Glyphs: first call hits upstream, second hits disk cache without upstream
      final g1 = await _httpGet(origin.replace(path: '/glyphs/Noto/0-255.pbf'));
      expect(g1.status, 200);
      expect(utf8.decode(g1.body), 'glyph-data-1');
      await _expectDiskCache(proxy, tempDir, 1, now);

      final g2 = await _httpGet(origin.replace(path: '/glyphs/Noto/0-255.pbf'));
      expect(g2.status, 200);
      expect(utf8.decode(g2.body), 'glyph-data-1');
      expect(glyphCalls, 1);

      // Vector tile: initial 200 writes cache
      final t1 = await _httpGet(origin.replace(path: '/martin/campus/14/9/9'));
      expect(t1.status, 200);
      expect(t1.body, equals(const [1, 2, 3, 4]));
      await _expectDiskCache(proxy, tempDir, 2, now);

      // Within fresh TTL: serves directly from disk cache without hitting upstream
      now = now.add(const Duration(minutes: 5));
      final tFresh = await _httpGet(
        origin.replace(path: '/martin/campus/14/9/9'),
      );
      expect(tFresh.status, 200);
      expect(tFresh.body, equals(const [1, 2, 3, 4]));
      expect(tileRequests, hasLength(1));

      // Within SWR stale window: returns cached bytes immediately and revalidates in background with 304
      tileMode = '304';
      now = now.add(CampusMapProxy.vectorTileFreshTtl);
      final t2 = await _httpGet(origin.replace(path: '/martin/campus/14/9/9'));
      expect(t2.status, 200);
      expect(t2.body, equals(const [1, 2, 3, 4]));
      await _expectDiskCache(proxy, tempDir, 1, now);
      expect(tileRequests, hasLength(2));
      expect(tileRequests[1].headers['If-None-Match'], '"v1"');

      // Past stale TTL but within maxOfflineTtl: upstream fails -> falls back to stale cached bytes
      tileMode = 'offline';
      now = now.add(
        CampusMapProxy.vectorTileStaleTtl + const Duration(hours: 1),
      );
      final t3 = await _httpGet(origin.replace(path: '/martin/campus/14/9/9'));
      expect(t3.status, 200);
      expect(t3.body, equals(const [1, 2, 3, 4]));
      expect(tileRequests, hasLength(3));

      // Past maxOfflineTtl: upstream fails -> no longer returns stale bytes (502)
      now = now.add(CampusMapProxy.vectorTileOfflineTtl);
      final tExpired = await _httpGet(
        origin.replace(path: '/martin/campus/14/9/9'),
      );
      expect(tExpired.status, 502);
    });

    test(
      '304 Not Modified only updates metadata and never rewrites .bin file',
      () async {
        final tempDir = await Directory.systemTemp.createTemp(
          'campus_proxy_304_test_',
        );
        addTearDown(() async {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });

        var now = DateTime.utc(2026, 6, 1);
        var callCount = 0;
        final adapter = _FakeAdapter((request) {
          callCount++;
          if (callCount == 1) {
            return ResponseBody.fromBytes(
              const [10, 20, 30, 40, 50],
              200,
              headers: {
                'content-type': ['application/x-protobuf'],
                'etag': ['"tile-v1"'],
              },
            );
          }
          return ResponseBody.fromBytes(
            const <int>[],
            304,
            headers: {
              'etag': ['"tile-v1"'],
            },
          );
        });
        final dio = Dio()..httpClientAdapter = adapter;
        final proxy = CampusMapProxy(
          dio: dio,
          upstreamOrigin: upstream,
          cacheDirectoryProvider: () async => tempDir,
          now: () => now,
        );
        addTearDown(() async {
          await proxy.close();
          dio.close();
        });

        final origin = await proxy.start();
        final r1 = await _httpGet(
          origin.replace(path: '/martin/campus/15/3/4'),
        );
        expect(r1.status, 200);
        await proxy.waitForCacheWrites();

        final binFile = tempDir.listSync().whereType<File>().singleWhere(
          (f) => f.path.endsWith('.bin'),
        );
        final sentinelTime = DateTime.utc(2020, 1, 1);
        binFile.setLastModifiedSync(sentinelTime);

        // 1) SWR 后台 304 刷新不触碰 .bin
        now = now.add(const Duration(minutes: 20));
        final r2 = await _httpGet(
          origin.replace(path: '/martin/campus/15/3/4'),
        );
        expect(r2.status, 200);
        expect(r2.body, equals(const [10, 20, 30, 40, 50]));
        await _expectDiskCache(proxy, tempDir, 1, now);
        expect(binFile.lastModifiedSync().toUtc(), sentinelTime);

        // 2) 超出 staleTtl 后同步 304 刷新仍不触碰 .bin
        now = now.add(
          CampusMapProxy.vectorTileStaleTtl + const Duration(hours: 2),
        );
        final r3 = await _httpGet(
          origin.replace(path: '/martin/campus/15/3/4'),
        );
        expect(r3.status, 200);
        expect(r3.body, equals(const [10, 20, 30, 40, 50]));
        await _expectDiskCache(proxy, tempDir, 1, now);
        expect(binFile.lastModifiedSync().toUtc(), sentinelTime);
        expect(callCount, 3);
      },
    );

    test('SWR deduplicates background revalidation, updates on 200, deletes on 404, respects no-store', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'campus_proxy_swr_test_',
      );
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      var now = DateTime.utc(2026, 6, 1);
      var tileVersion = 1;
      var tileHits = 0;
      Completer<ResponseBody>? slowRevalidate;
      final adapter = _FakeAdapter((request) {
        if (request.uri.path == '/martin/campus/14/1/1') {
          tileHits++;
          if (slowRevalidate != null) {
            final pending = slowRevalidate!;
            slowRevalidate = null;
            return pending.future;
          }
          if (tileVersion == 404) {
            return ResponseBody.fromString('gone', 404);
          }
          return ResponseBody.fromBytes(
            utf8.encode('tile-v$tileVersion'),
            200,
            headers: {
              'content-type': ['application/x-protobuf'],
              'etag': ['"v$tileVersion"'],
            },
          );
        }
        if (request.uri.path == '/martin/campus/14/2/2') {
          return ResponseBody.fromBytes(
            utf8.encode('secret-no-store'),
            200,
            headers: {
              'content-type': ['application/x-protobuf'],
              'cache-control': ['no-store'],
            },
          );
        }
        return ResponseBody.fromString('not found', 404);
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final proxy = CampusMapProxy(
        dio: dio,
        upstreamOrigin: upstream,
        cacheDirectoryProvider: () async => tempDir,
        now: () => now,
      );
      addTearDown(() async {
        await proxy.close();
        dio.close();
      });

      final origin = await proxy.start();
      final initial = await _httpGet(
        origin.replace(path: '/martin/campus/14/1/1'),
      );
      expect(utf8.decode(initial.body), 'tile-v1');
      await proxy.waitForCacheWrites();

      // 进入 SWR 窗口，连续两次请求并发秒返旧数据，但后台只触发一次条件验证。
      now = now.add(const Duration(minutes: 30));
      final revalidateCompleter = Completer<ResponseBody>();
      slowRevalidate = revalidateCompleter;
      final staleA = await _httpGet(
        origin.replace(path: '/martin/campus/14/1/1'),
      );
      final staleB = await _httpGet(
        origin.replace(path: '/martin/campus/14/1/1'),
      );
      expect(utf8.decode(staleA.body), 'tile-v1');
      expect(utf8.decode(staleB.body), 'tile-v1');
      expect(tileHits, 2);

      // 后台验证返回 200 新版本，后续请求直接拿到新内容。
      tileVersion = 2;
      revalidateCompleter.complete(
        ResponseBody.fromBytes(
          utf8.encode('tile-v2'),
          200,
          headers: {
            'content-type': ['application/x-protobuf'],
            'etag': ['"v2"'],
          },
        ),
      );
      await proxy.waitForCacheWrites();
      final updated = await _httpGet(
        origin.replace(path: '/martin/campus/14/1/1'),
      );
      expect(utf8.decode(updated.body), 'tile-v2');
      expect(tileHits, 2);

      // 超出 staleTtl 后上游返回 404，清理旧缓存并返回 404。
      tileVersion = 404;
      now = now.add(
        CampusMapProxy.vectorTileStaleTtl + const Duration(hours: 1),
      );
      final deleted = await _httpGet(
        origin.replace(path: '/martin/campus/14/1/1'),
      );
      expect(deleted.status, 404);
      await proxy.waitForCacheWrites();
      expect(proxy.cachedEntryCount, 0);

      // Cache-Control: no-store 不落盘。
      final noStore = await _httpGet(
        origin.replace(path: '/martin/campus/14/2/2'),
      );
      expect(noStore.status, 200);
      await proxy.waitForCacheWrites();
      expect(proxy.cachedEntryCount, 0);
    });

    test('in-memory LRU evicts least recently used photos/models and reloads index on restart', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'campus_proxy_lru_test_',
      );
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      var now = DateTime.utc(2026, 6, 1);
      final upstreamCalls = <String, int>{};
      final photoA = Uint8List.fromList(List.filled(60, 1));
      final photoB = Uint8List.fromList(List.filled(60, 2));
      final modelC = Uint8List.fromList(List.filled(60, 3));

      final adapter = _FakeAdapter((request) {
        final path = request.uri.path;
        upstreamCalls[path] = (upstreamCalls[path] ?? 0) + 1;
        if (path == '/photos/a.jpg') {
          return ResponseBody.fromBytes(
            photoA,
            200,
            headers: {
              'content-type': ['image/jpeg'],
              'etag': ['"photo-a"'],
            },
          );
        }
        if (path == '/photos/b.jpg') {
          return ResponseBody.fromBytes(
            photoB,
            200,
            headers: {
              'content-type': ['image/jpeg'],
              'etag': ['"photo-b"'],
            },
          );
        }
        if (path == '/models/c.glb') {
          return ResponseBody.fromBytes(
            modelC,
            200,
            headers: {
              'content-type': ['model/gltf-binary'],
              'etag': ['"model-c"'],
            },
          );
        }
        return ResponseBody.fromString('not found', 404);
      });
      final dio = Dio()..httpClientAdapter = adapter;
      // 配额 130 字节：最多容纳 2 个 60 字节文件。
      final proxy = CampusMapProxy(
        dio: dio,
        upstreamOrigin: upstream,
        cacheDirectoryProvider: () async => tempDir,
        maxCacheBytes: 130,
        now: () => now,
      );
      final origin = await proxy.start();

      // 依次写入 a.jpg 与 b.jpg
      final rA1 = await _httpGet(origin.replace(path: '/photos/a.jpg'));
      expect(rA1.status, 200);
      expect(rA1.body, equals(photoA));
      final rB1 = await _httpGet(origin.replace(path: '/photos/b.jpg'));
      expect(rB1.status, 200);
      expect(rB1.body, equals(photoB));
      await proxy.waitForCacheWrites();
      expect(proxy.cachedEntryCount, 2);
      expect(proxy.cachedTotalBytes, 120);

      // 再次访问 a.jpg，使其成为最近使用条目（不触发上游请求）。
      final rA2 = await _httpGet(origin.replace(path: '/photos/a.jpg'));
      expect(rA2.body, equals(photoA));
      expect(upstreamCalls['/photos/a.jpg'], 1);

      // 写入 60 字节的 model c.glb，总计 180 > 130 -> 淘汰最久未用的 b.jpg，保留 a.jpg 与 c.glb。
      final rC1 = await _httpGet(origin.replace(path: '/models/c.glb'));
      expect(rC1.status, 200);
      expect(rC1.body, equals(modelC));
      await proxy.waitForCacheWrites();
      expect(proxy.cachedEntryCount, 2);
      expect(proxy.cachedTotalBytes, 120);

      // a.jpg 仍命中缓存，b.jpg 已被淘汰需重新回源。
      await _httpGet(origin.replace(path: '/photos/a.jpg'));
      expect(upstreamCalls['/photos/a.jpg'], 1);
      await _httpGet(origin.replace(path: '/models/c.glb'));
      expect(upstreamCalls['/models/c.glb'], 1);

      await proxy.close();

      // 留一个残留 .tmp 文件，验证重启代理加载内存索引时能恢复磁盘缓存并清理孤儿临时文件。
      final orphanTmp = File('${tempDir.path}/leftover.bin.1.tmp');
      await orphanTmp.writeAsBytes(const [9, 9, 9]);

      final proxy2 = CampusMapProxy(
        dio: dio,
        upstreamOrigin: upstream,
        cacheDirectoryProvider: () async => tempDir,
        maxCacheBytes: 130,
        now: () => now,
      );
      addTearDown(() async {
        await proxy2.close();
        dio.close();
      });
      final origin2 = await proxy2.start();
      final rC2 = await _httpGet(origin2.replace(path: '/models/c.glb'));
      expect(rC2.status, 200);
      expect(rC2.body, equals(modelC));
      expect(upstreamCalls['/models/c.glb'], 1);
      expect(proxy2.cachedEntryCount, 2);
      expect(await orphanTmp.exists(), isFalse);
    });

    test('5xx fallback safely passes through upstream 5xx when cached .bin is missing', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'campus_proxy_5xx_missing_bin_',
      );
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      var now = DateTime.utc(2026, 6, 1);
      var mode = 'initial';
      final adapter = _FakeAdapter((request) {
        if (request.uri.path == '/photos/err5xx.jpg') {
          if (mode == 'initial') {
            return ResponseBody.fromBytes(
              const [1, 2, 3, 4, 5],
              200,
              headers: {
                'content-type': ['image/jpeg'],
                'etag': ['"v1"'],
              },
            );
          }
          return ResponseBody.fromString(
            'upstream unavailable',
            503,
            headers: {
              'content-type': ['text/plain'],
            },
          );
        }
        return ResponseBody.fromString('not found', 404);
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final proxy = CampusMapProxy(
        dio: dio,
        upstreamOrigin: upstream,
        cacheDirectoryProvider: () async => tempDir,
        now: () => now,
      );
      addTearDown(() async {
        await proxy.close();
        dio.close();
      });

      final origin = await proxy.start();
      final r1 = await _httpGet(origin.replace(path: '/photos/err5xx.jpg'));
      expect(r1.status, 200);
      await proxy.waitForCacheWrites();

      // 人为删除磁盘 .bin 保留 .meta.json，模拟缓存文件被外部清理。
      final binFile = tempDir.listSync().whereType<File>().singleWhere(
        (f) => f.path.endsWith('.bin'),
      );
      await binFile.delete();

      // 推进至超过 staleTtl 但仍在 maxOfflineTtl 内，触发 5xx 降级分支。
      mode = '503';
      now = now.add(CampusMapProxy.photoStaleTtl + const Duration(hours: 1));
      final r2 = await _httpGet(origin.replace(path: '/photos/err5xx.jpg'));
      expect(r2.status, 503);
      expect(utf8.decode(r2.body), 'upstream unavailable');
      await proxy.waitForCacheWrites();
      expect(proxy.cachedEntryCount, 0);
    });

    test('streamable 304 with missing .bin falls back to unconditional fetch without leaving orphan meta', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'campus_proxy_304_missing_bin_',
      );
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      var now = DateTime.utc(2026, 6, 1);
      var version = 1;
      var failUnconditional = false;
      final recordedRequests = <RequestOptions>[];
      final adapter = _FakeAdapter((request) {
        if (request.uri.path == '/photos/missing304.jpg') {
          recordedRequests.add(request);
          if (request.headers['If-None-Match'] != null) {
            return ResponseBody.fromBytes(
              const <int>[],
              304,
              headers: {
                'etag': ['"v$version"'],
              },
            );
          }
          if (failUnconditional) {
            return ResponseBody.fromString('upstream error', 503);
          }
          return ResponseBody.fromBytes(
            utf8.encode('photo-v$version'),
            200,
            headers: {
              'content-type': ['image/jpeg'],
              'etag': ['"v$version"'],
            },
          );
        }
        return ResponseBody.fromString('not found', 404);
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final proxy = CampusMapProxy(
        dio: dio,
        upstreamOrigin: upstream,
        cacheDirectoryProvider: () async => tempDir,
        now: () => now,
      );
      addTearDown(() async {
        await proxy.close();
        dio.close();
      });

      final origin = await proxy.start();
      final r1 = await _httpGet(origin.replace(path: '/photos/missing304.jpg'));
      expect(r1.status, 200);
      expect(utf8.decode(r1.body), 'photo-v1');
      await proxy.waitForCacheWrites();

      // 删除 .bin 后收到 304：应自动清理旧 meta 并发起无条件全量拉取自愈。
      final bin1 = tempDir.listSync().whereType<File>().singleWhere(
        (f) => f.path.endsWith('.bin'),
      );
      await bin1.delete();
      version = 2;
      now = now.add(CampusMapProxy.photoStaleTtl + const Duration(hours: 1));
      final r2 = await _httpGet(origin.replace(path: '/photos/missing304.jpg'));
      expect(r2.status, 200);
      expect(utf8.decode(r2.body), 'photo-v2');
      await proxy.waitForCacheWrites();
      expect(recordedRequests, hasLength(3));
      expect(recordedRequests[1].headers['If-None-Match'], '"v1"');
      expect(recordedRequests[2].headers['If-None-Match'], isNull);
      expect(proxy.cachedEntryCount, 1);

      // 再次删除 .bin，若 304 后的无条件全量拉取失败，磁盘上不得残留旧 .meta.json。
      final bin2 = tempDir.listSync().whereType<File>().singleWhere(
        (f) => f.path.endsWith('.bin'),
      );
      await bin2.delete();
      failUnconditional = true;
      now = now.add(CampusMapProxy.photoStaleTtl + const Duration(hours: 1));
      final r3 = await _httpGet(origin.replace(path: '/photos/missing304.jpg'));
      expect(r3.status, 503);
      await proxy.waitForCacheWrites();
      expect(proxy.cachedEntryCount, 0);
      final remainingMetas = tempDir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.meta.json'))
          .toList();
      expect(remainingMetas, isEmpty);
    });

    test('background SWR 304 does not resurrect evicted cache entry as ghost index', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'campus_proxy_swr_ghost_',
      );
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      var now = DateTime.utc(2026, 6, 1);
      var aCalls = 0;
      final swrStarted = Completer<void>();
      final swrRelease = Completer<ResponseBody>();
      final bytesA1 = Uint8List.fromList(List.filled(60, 1));
      final bytesA2 = Uint8List.fromList(List.filled(60, 9));
      final bytesB = Uint8List.fromList(List.filled(60, 2));
      final bytesC = Uint8List.fromList(List.filled(60, 3));

      final adapter = _FakeAdapter((request) {
        final path = request.uri.path;
        if (path == '/photos/swr_a.jpg') {
          aCalls++;
          if (aCalls == 1) {
            return ResponseBody.fromBytes(
              bytesA1,
              200,
              headers: {
                'content-type': ['image/jpeg'],
                'etag': ['"a1"'],
              },
            );
          }
          if (aCalls == 2) {
            if (!swrStarted.isCompleted) swrStarted.complete();
            return swrRelease.future;
          }
          return ResponseBody.fromBytes(
            bytesA2,
            200,
            headers: {
              'content-type': ['image/jpeg'],
              'etag': ['"a2"'],
            },
          );
        }
        if (path == '/photos/swr_b.jpg') {
          return ResponseBody.fromBytes(
            bytesB,
            200,
            headers: {
              'content-type': ['image/jpeg'],
            },
          );
        }
        if (path == '/photos/swr_c.jpg') {
          return ResponseBody.fromBytes(
            bytesC,
            200,
            headers: {
              'content-type': ['image/jpeg'],
            },
          );
        }
        return ResponseBody.fromString('not found', 404);
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final proxy = CampusMapProxy(
        dio: dio,
        upstreamOrigin: upstream,
        cacheDirectoryProvider: () async => tempDir,
        maxCacheBytes: 130,
        now: () => now,
      );
      addTearDown(() async {
        await proxy.close();
        dio.close();
      });

      final origin = await proxy.start();
      final rA1 = await _httpGet(origin.replace(path: '/photos/swr_a.jpg'));
      expect(rA1.status, 200);
      expect(rA1.body, equals(bytesA1));
      await proxy.waitForCacheWrites();

      // 进入 SWR 窗口，触发后台 304 验证并挂起。
      now = now.add(CampusMapProxy.photoFreshTtl + const Duration(minutes: 5));
      final rAStale = await _httpGet(origin.replace(path: '/photos/swr_a.jpg'));
      expect(rAStale.status, 200);
      expect(rAStale.body, equals(bytesA1));
      await swrStarted.future;

      // 后台验证在途期间写入 B 与 C，触发 LRU 淘汰 swr_a.jpg。
      final rB = await _httpGet(origin.replace(path: '/photos/swr_b.jpg'));
      expect(rB.status, 200);
      final rC = await _httpGet(origin.replace(path: '/photos/swr_c.jpg'));
      expect(rC.status, 200);
      await proxy.waitForInFlightStreams();

      // 放行后台 304 响应：不得回插已被淘汰的 swr_a，也不得落盘孤儿 .meta.json。
      swrRelease.complete(
        ResponseBody.fromBytes(
          const <int>[],
          304,
          headers: {
            'etag': ['"a1"'],
          },
        ),
      );
      await proxy.waitForCacheWrites();
      expect(proxy.cachedEntryCount, 2);
      expect(proxy.cachedTotalBytes, 120);
      final files = tempDir.listSync().whereType<File>().toList();
      expect(files.where((f) => f.path.endsWith('.bin')), hasLength(2));
      expect(files.where((f) => f.path.endsWith('.meta.json')), hasLength(2));

      // 再次请求 swr_a 应正常回源拿到新版本，而非命中幽灵索引。
      final rA2 = await _httpGet(origin.replace(path: '/photos/swr_a.jpg'));
      expect(rA2.status, 200);
      expect(rA2.body, equals(bytesA2));
      expect(aCalls, 3);
    });

    test('truncated .bin whose size mismatches meta.size automatically refetches and self-heals', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'campus_proxy_truncated_bin_',
      );
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      var calls = 0;
      final fullV1 = Uint8List.fromList(List.filled(100, 1));
      final fullV2 = Uint8List.fromList(List.filled(100, 2));
      final adapter = _FakeAdapter((request) {
        if (request.uri.path == '/photos/trunc.jpg') {
          calls++;
          return ResponseBody.fromBytes(
            calls == 1 ? fullV1 : fullV2,
            200,
            headers: {
              'content-type': ['image/jpeg'],
              'etag': ['"t$calls"'],
            },
          );
        }
        return ResponseBody.fromString('not found', 404);
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final proxy = CampusMapProxy(
        dio: dio,
        upstreamOrigin: upstream,
        cacheDirectoryProvider: () async => tempDir,
      );
      addTearDown(() async {
        await proxy.close();
        dio.close();
      });

      final origin = await proxy.start();
      final r1 = await _httpGet(origin.replace(path: '/photos/trunc.jpg'));
      expect(r1.status, 200);
      expect(r1.body, equals(fullV1));
      await proxy.waitForCacheWrites();

      // 截断磁盘 .bin，使其长度与 meta.size(100) 不一致。
      final binFile = tempDir.listSync().whereType<File>().singleWhere(
        (f) => f.path.endsWith('.bin'),
      );
      await binFile.writeAsBytes(List.filled(20, 1));

      // fresh 窗口内读取应发现长度不符，不发截断数据而是安全回源并自愈缓存。
      final r2 = await _httpGet(origin.replace(path: '/photos/trunc.jpg'));
      expect(r2.status, 200);
      expect(r2.body, equals(fullV2));
      expect(calls, 2);
      await proxy.waitForCacheWrites();
      expect(await binFile.length(), 100);

      // 自愈后再次读取直接命中新缓存，不再回源。
      final r3 = await _httpGet(origin.replace(path: '/photos/trunc.jpg'));
      expect(r3.status, 200);
      expect(r3.body, equals(fullV2));
      expect(calls, 2);
    });

    test('eviction waiting on active body read does not delete concurrently rewritten cache entry', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'campus_proxy_evict_rewrite_race_',
      );
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      var aCalls = 0;
      final bytesA1 = Uint8List.fromList(List.filled(60, 1));
      final bytesA2 = Uint8List.fromList(List.filled(60, 9));
      final bytesB = Uint8List.fromList(List.filled(60, 2));
      final bytesC = Uint8List.fromList(List.filled(60, 3));

      final adapter = _FakeAdapter((request) {
        final path = request.uri.path;
        if (path == '/photos/race_a.jpg') {
          aCalls++;
          return ResponseBody.fromBytes(
            aCalls == 1 ? bytesA1 : bytesA2,
            200,
            headers: {
              'content-type': ['image/jpeg'],
              'etag': ['"ra$aCalls"'],
            },
          );
        }
        if (path == '/photos/race_b.jpg') {
          return ResponseBody.fromBytes(
            bytesB,
            200,
            headers: {
              'content-type': ['image/jpeg'],
            },
          );
        }
        if (path == '/photos/race_c.jpg') {
          return ResponseBody.fromBytes(
            bytesC,
            200,
            headers: {
              'content-type': ['image/jpeg'],
            },
          );
        }
        return ResponseBody.fromString('not found', 404);
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final proxy = CampusMapProxy(
        dio: dio,
        upstreamOrigin: upstream,
        cacheDirectoryProvider: () async => tempDir,
        maxCacheBytes: 130,
      );
      addTearDown(() async {
        await proxy.close();
        dio.close();
      });

      final origin = await proxy.start();
      final rInit = await _httpGet(origin.replace(path: '/photos/race_a.jpg'));
      expect(rInit.status, 200);
      expect(rInit.body, equals(bytesA1));
      await proxy.waitForCacheWrites();

      final binA = tempDir.listSync().whereType<File>().singleWhere(
        (f) => f.path.endsWith('.bin'),
      );
      final nameA = binA.uri.pathSegments.last;
      final idA = nameA.substring(0, nameA.length - 4);

      final readEntered = Completer<void>();
      final releaseRead = Completer<void>();
      addTearDown(() {
        if (!releaseRead.isCompleted) releaseRead.complete();
      });
      proxy.debugBeforeBodyReadLeave = (cacheId) async {
        if (cacheId == idA && !readEntered.isCompleted) {
          readEntered.complete();
          await releaseRead.future;
        }
      };

      // 1. 启动 R1 读取 race_a 并停留在读句柄活跃态。
      final r1Future = _httpGet(origin.replace(path: '/photos/race_a.jpg'));
      await readEntered.future;

      // 2. 写入 B 与 C（总计 180 > 130），等待两者落盘并完成索引淘汰（race_a 的删除等待 R1 读句柄释放）。
      expect(
        (await _httpGet(origin.replace(path: '/photos/race_b.jpg'))).status,
        200,
      );
      await proxy.waitForInFlightStreams();
      expect(
        (await _httpGet(origin.replace(path: '/photos/race_c.jpg'))).status,
        200,
      );
      await proxy.waitForInFlightStreams();
      expect(await binA.exists(), isTrue);

      // 3. 在淘汰仍等待读句柄释放期间，并发重写 race_a 为 v2。
      final rRewrite = await _httpGet(
        origin.replace(path: '/photos/race_a.jpg'),
      );
      expect(rRewrite.status, 200);
      expect(rRewrite.body, equals(bytesA2));

      // 4. 放行 R1 并等待全部写/删队列完成，确认新写入的 v2 未被旧淘汰任务误删。
      releaseRead.complete();
      final r1 = await r1Future;
      expect(r1.status, 200);
      expect(r1.body, equals(bytesA1));
      await proxy.waitForCacheWrites();

      proxy.debugBeforeBodyReadLeave = null;
      expect(proxy.cachedEntryCount, 2);
      expect(proxy.cachedTotalBytes, 120);
      expect(await binA.exists(), isTrue);
      expect(await binA.readAsBytes(), equals(bytesA2));

      // 5. 再次请求 race_a 直接命中 v2 缓存，不触发额外上游请求。
      final rVerify = await _httpGet(
        origin.replace(path: '/photos/race_a.jpg'),
      );
      expect(rVerify.status, 200);
      expect(rVerify.body, equals(bytesA2));
      expect(aCalls, 2);
    });

    test('in-flight stream waiters elect a single retry leader without thundering herd', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'campus_proxy_inflight_coalesce_',
      );
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      var calls = 0;
      final firstStarted = Completer<void>();
      final failFirst = Completer<ResponseBody>();
      final secondStarted = Completer<void>();
      final releaseSecond = Completer<ResponseBody>();
      final payload = Uint8List.fromList(utf8.encode('coalesced-photo-body'));

      final adapter = _FakeAdapter((request) {
        if (request.uri.path == '/photos/coalesce.jpg') {
          calls++;
          if (calls == 1) {
            if (!firstStarted.isCompleted) firstStarted.complete();
            return failFirst.future;
          }
          if (calls == 2) {
            if (!secondStarted.isCompleted) secondStarted.complete();
            return releaseSecond.future;
          }
          return ResponseBody.fromBytes(payload, 200);
        }
        return ResponseBody.fromString('not found', 404);
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final proxy = CampusMapProxy(
        dio: dio,
        upstreamOrigin: upstream,
        cacheDirectoryProvider: () async => tempDir,
      );
      addTearDown(() async {
        await proxy.close();
        dio.close();
      });

      final origin = await proxy.start();
      final uri = origin.replace(path: '/photos/coalesce.jpg');
      final f1 = _httpGet(uri);
      await firstStarted.future;
      final f2 = _httpGet(uri);
      final f3 = _httpGet(uri);
      // 等待 f2/f3 进入 _inFlightStreams 等待队列。
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // 首个 leader 失败：f2/f3 中仅选出一个新 leader 回源，另一个继续等待复用缓存。
      failFirst.completeError(
        DioException.connectionError(
          requestOptions: RequestOptions(path: '/photos/coalesce.jpg'),
          reason: 'transient error',
        ),
      );
      await secondStarted.future;
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(calls, 2);

      releaseSecond.complete(
        ResponseBody.fromBytes(
          payload,
          200,
          headers: {
            'content-type': ['image/jpeg'],
          },
        ),
      );
      final results = await Future.wait([f1, f2, f3]);
      expect(results[0].status, 502);
      expect(results[1].status, 200);
      expect(results[1].body, equals(payload));
      expect(results[2].status, 200);
      expect(results[2].body, equals(payload));
      expect(calls, 2);
    });

    test('cold-start index load rejects truncated .bin whose size mismatches meta and self-heals on refetch', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'campus_proxy_cold_trunc_',
      );
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      var truncCalls = 0;
      var legacyCalls = 0;
      final truncV1 = Uint8List.fromList(List.filled(100, 1));
      final truncV2 = Uint8List.fromList(List.filled(100, 2));
      final legacyBytes = Uint8List.fromList(List.filled(80, 7));

      final adapter = _FakeAdapter((request) {
        if (request.uri.path == '/photos/cold_trunc.jpg') {
          truncCalls++;
          return ResponseBody.fromBytes(
            truncCalls == 1 ? truncV1 : truncV2,
            200,
            headers: {
              'content-type': ['image/jpeg'],
              'etag': ['"ct$truncCalls"'],
            },
          );
        }
        if (request.uri.path == '/photos/cold_legacy.jpg') {
          legacyCalls++;
          return ResponseBody.fromBytes(
            legacyBytes,
            200,
            headers: {
              'content-type': ['image/jpeg'],
              'etag': ['"leg$legacyCalls"'],
            },
          );
        }
        return ResponseBody.fromString('not found', 404);
      });
      final dio = Dio()..httpClientAdapter = adapter;
      addTearDown(dio.close);

      final proxy1 = CampusMapProxy(
        dio: dio,
        upstreamOrigin: upstream,
        cacheDirectoryProvider: () async => tempDir,
      );
      final origin1 = await proxy1.start();
      expect(
        (await _httpGet(origin1.replace(path: '/photos/cold_trunc.jpg'))).body,
        equals(truncV1),
      );
      expect(
        (await _httpGet(origin1.replace(path: '/photos/cold_legacy.jpg'))).body,
        equals(legacyBytes),
      );
      await proxy1.waitForCacheWrites();
      await proxy1.close();

      // 定位两个条目：截断 cold_trunc 的 .bin，并移除 cold_legacy 的 size 字段模拟旧版元数据。
      File? truncBin;
      for (final file in tempDir.listSync().whereType<File>()) {
        if (!file.path.endsWith('.meta.json')) continue;
        final raw = Map<String, dynamic>.from(
          jsonDecode(await file.readAsString()) as Map,
        );
        final headers = raw['headers'] as Map?;
        final etag = headers?['etag'];
        if (etag == '"ct1"') {
          final binPath =
              '${file.path.substring(0, file.path.length - 10)}.bin';
          truncBin = File(binPath);
          await truncBin.writeAsBytes(List.filled(20, 1));
        } else if (etag == '"leg1"') {
          raw.remove('size');
          await file.writeAsString(jsonEncode(raw));
        }
      }
      expect(truncBin, isNotNull);

      // 重启新代理实例加载磁盘索引：旧版无 size 条目兼容加载，被截断条目自动剔除清理。
      final proxy2 = CampusMapProxy(
        dio: dio,
        upstreamOrigin: upstream,
        cacheDirectoryProvider: () async => tempDir,
      );
      addTearDown(proxy2.close);
      final origin2 = await proxy2.start();

      final rLegacy = await _httpGet(
        origin2.replace(path: '/photos/cold_legacy.jpg'),
      );
      expect(rLegacy.status, 200);
      expect(rLegacy.body, equals(legacyBytes));
      expect(legacyCalls, 1);
      expect(proxy2.cachedEntryCount, 1);
      expect(proxy2.cachedTotalBytes, 80);

      // 请求被截断条目：不返回残缺数据，回源拉取新版本并自愈缓存。
      final rHealed = await _httpGet(
        origin2.replace(path: '/photos/cold_trunc.jpg'),
      );
      expect(rHealed.status, 200);
      expect(rHealed.body, equals(truncV2));
      expect(truncCalls, 2);
      await proxy2.waitForCacheWrites();
      expect(proxy2.cachedEntryCount, 2);
      expect(proxy2.cachedTotalBytes, 180);
      expect(await truncBin!.length(), 100);

      // 自愈后再次读取命中缓存，不再回源。
      final rCached = await _httpGet(
        origin2.replace(path: '/photos/cold_trunc.jpg'),
      );
      expect(rCached.status, 200);
      expect(rCached.body, equals(truncV2));
      expect(truncCalls, 2);
    });

    test('silent upstream 200 truncation discards temp cache and lets waiter retry as single leader', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'campus_proxy_silent_trunc_',
      );
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      var calls = 0;
      final firstStarted = Completer<void>();
      final firstController = StreamController<Uint8List>();
      addTearDown(() async {
        if (!firstController.isClosed) {
          await firstController.close();
        }
      });
      final fullPayload = Uint8List.fromList(List.filled(100, 5));

      final adapter = _FakeAdapter((request) {
        if (request.uri.path == '/photos/silent_trunc.jpg') {
          calls++;
          if (calls == 1) {
            if (!firstStarted.isCompleted) firstStarted.complete();
            return ResponseBody(
              firstController.stream,
              200,
              headers: {
                'content-type': ['image/jpeg'],
                'content-length': ['100'],
              },
            );
          }
          return ResponseBody.fromBytes(
            fullPayload,
            200,
            headers: {
              'content-type': ['image/jpeg'],
              'content-length': ['100'],
            },
          );
        }
        return ResponseBody.fromString('not found', 404);
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final proxy = CampusMapProxy(
        dio: dio,
        upstreamOrigin: upstream,
        cacheDirectoryProvider: () async => tempDir,
      );
      addTearDown(() async {
        await proxy.close();
        dio.close();
      });

      final origin = await proxy.start();
      final uri = origin.replace(path: '/photos/silent_trunc.jpg');
      final f1Result = _httpGet(uri)
          .then<Object?>((value) => value, onError: (Object error) => error);
      await firstStarted.future;
      final f2 = _httpGet(uri);
      final f3 = _httpGet(uri);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // 上游声明 100 字节却仅发 30 字节就静默关闭：应丢弃残缺临时文件并选举单一新 leader 重试。
      firstController.add(Uint8List.fromList(List.filled(30, 5)));
      await firstController.close();

      await f1Result;
      final r2 = await f2;
      final r3 = await f3;
      expect(r2.status, 200);
      expect(r2.body, equals(fullPayload));
      expect(r3.status, 200);
      expect(r3.body, equals(fullPayload));
      expect(calls, 2);
      await proxy.waitForCacheWrites();
      expect(proxy.cachedEntryCount, 1);
      expect(proxy.cachedTotalBytes, 100);
    });

    test('client disconnect mid-stream without waiters cancels upstream and leaves no .tmp files', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'campus_proxy_abort_solo_',
      );
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final controller = StreamController<Uint8List>();
      addTearDown(() async {
        if (!controller.isClosed) {
          await controller.close();
        }
      });
      final upstreamStarted = Completer<void>();
      final upstreamCancelled = Completer<void>();
      CancelToken? capturedToken;

      final adapter = _FakeAdapter((request) {
        if (request.uri.path == '/photos/abort_solo.jpg') {
          final token = request.cancelToken;
          capturedToken = token;
          if (token != null) {
            unawaited(
              token.whenCancel.then<void>((error) {
                if (!upstreamCancelled.isCompleted) {
                  upstreamCancelled.complete();
                }
                if (!controller.isClosed) {
                  controller.addError(error);
                  unawaited(controller.close());
                }
              }),
            );
          }
          if (!upstreamStarted.isCompleted) upstreamStarted.complete();
          return ResponseBody(
            controller.stream,
            200,
            headers: {
              'content-type': ['image/jpeg'],
            },
          );
        }
        return ResponseBody.fromString('not found', 404);
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final proxy = CampusMapProxy(
        dio: dio,
        upstreamOrigin: upstream,
        cacheDirectoryProvider: () async => tempDir,
      );
      addTearDown(() async {
        await proxy.close();
        dio.close();
      });

      final origin = await proxy.start();
      final socket = await Socket.connect(origin.host, origin.port);
      addTearDown(socket.destroy);
      final receivedHeader = Completer<String>();
      final headerBuf = <int>[];
      final sub = socket.listen((chunk) {
        if (!receivedHeader.isCompleted) {
          headerBuf.addAll(chunk);
          final text = latin1.decode(headerBuf, allowInvalid: true);
          if (text.contains('\r\n\r\n')) {
            receivedHeader.complete(text);
          }
        }
      }, onError: (Object _) {});
      addTearDown(sub.cancel);
      socket.write(
        'GET /photos/abort_solo.jpg HTTP/1.1\r\n'
        'Host: ${origin.host}:${origin.port}\r\n'
        'Connection: close\r\n\r\n',
      );
      await socket.flush();
      await upstreamStarted.future;

      // 发送首块 512 KiB 触发服务端刷新响应头与正文，确认客户端已开始接收。
      controller.add(Uint8List.fromList(List.filled(512 * 1024, 1)));
      final head = await receivedHeader.future.timeout(
        const Duration(seconds: 5),
      );
      expect(head, startsWith('HTTP/1.1 200'));

      // 无并发等待者时客户端硬断 TCP 连接：服务端写出下一批数据时立即感知并取消上游。
      await sub.cancel();
      socket.destroy();

      final probeChunk = Uint8List.fromList(List.filled(512 * 1024, 2));
      for (var i = 0; i < 40 && !upstreamCancelled.isCompleted; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        if (!upstreamCancelled.isCompleted && !controller.isClosed) {
          controller.add(probeChunk);
        }
      }
      await upstreamCancelled.future.timeout(const Duration(seconds: 5));
      expect(capturedToken?.isCancelled, isTrue);

      await proxy.waitForCacheWrites();
      expect(proxy.cachedEntryCount, 0);
      final files = tempDir.listSync().whereType<File>().toList();
      expect(files.where((f) => f.path.endsWith('.tmp')), isEmpty);
      expect(files, isEmpty);
    });

    test('client disconnect mid-stream with concurrent waiter finishes caching and serves complete 200 to waiter', () async {
      final tempDir = await Directory.systemTemp.createTemp(
        'campus_proxy_abort_shared_',
      );
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });

      final chunk1 = Uint8List.fromList(List.filled(512 * 1024, 1));
      final chunk2 = Uint8List.fromList(List.filled(512 * 1024, 2));
      final chunk3 = Uint8List.fromList(List.filled(64 * 1024, 3));
      final fullBody = Uint8List.fromList([...chunk1, ...chunk2, ...chunk3]);

      final controller = StreamController<Uint8List>();
      addTearDown(() async {
        if (!controller.isClosed) {
          await controller.close();
        }
      });
      final upstreamStarted = Completer<void>();
      var upstreamCalls = 0;
      CancelToken? capturedToken;

      final adapter = _FakeAdapter((request) {
        if (request.uri.path == '/photos/abort_shared.jpg') {
          upstreamCalls++;
          capturedToken = request.cancelToken;
          if (!upstreamStarted.isCompleted) upstreamStarted.complete();
          return ResponseBody(
            controller.stream,
            200,
            headers: {
              'content-type': ['image/jpeg'],
              'content-length': ['${fullBody.length}'],
            },
          );
        }
        return ResponseBody.fromString('not found', 404);
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final proxy = CampusMapProxy(
        dio: dio,
        upstreamOrigin: upstream,
        cacheDirectoryProvider: () async => tempDir,
      );
      addTearDown(() async {
        await proxy.close();
        dio.close();
      });

      final origin = await proxy.start();
      final uri = origin.replace(path: '/photos/abort_shared.jpg');
      final openFuture = _openAndAwaitFirstChunk(uri);
      await upstreamStarted.future;

      controller.add(chunk1);
      final leaderConn = await openFuture;
      expect(leaderConn.response.statusCode, 200);

      // 并发等待者加入同 key 等待队列。
      final waiterFuture = _httpGet(uri);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(upstreamCalls, 1);

      // leader 客户端中途断连，但存在等待者：必须继续读完上游并落盘提交。
      await leaderConn.subscription.cancel();
      leaderConn.client.close(force: true);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      controller.add(chunk2);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      controller.add(chunk3);
      await controller.close();

      final waiterRes = await waiterFuture;
      expect(waiterRes.status, 200);
      expect(waiterRes.body, equals(fullBody));
      expect(upstreamCalls, 1);
      expect(capturedToken?.isCancelled, isFalse);

      await proxy.waitForCacheWrites();
      expect(proxy.cachedEntryCount, 1);
      expect(proxy.cachedTotalBytes, fullBody.length);
      final files = tempDir.listSync().whereType<File>().toList();
      expect(files.where((f) => f.path.endsWith('.tmp')), isEmpty);
      expect(files.where((f) => f.path.endsWith('.bin')), hasLength(1));
    });
  });

  group('CampusMapApi resource proxy & VPN error messages', () {
    test(
      'surfaces PortalCredentialError cleanly for unbound off-campus users',
      () async {
        final adapter = _FakeAdapter((request) {
          throw DioException(
            requestOptions: request,
            error: const PortalCredentialError(
              '使用校园 VPN 前请先绑定统一门户',
              code: 'vpn_credential_missing',
              stage: 'vpn.credential',
            ),
          );
        });
        final dio = Dio()..httpClientAdapter = adapter;
        final api = CampusMapApi(
          baseUrl: 'https://map.duohuo.org.cn',
          dio: dio,
        );
        addTearDown(api.close);

        await expectLater(
          api.loadCampus(),
          throwsA(
            isA<CampusMapApiException>()
                .having((e) => e.code, 'code', 'vpn_credential_missing')
                .having((e) => e.message, 'message', contains('绑定统一门户')),
          ),
        );
      },
    );

    test(
      'ensureResourceProxy lazily starts loopback proxy and closes cleanly',
      () async {
        final dio = Dio()
          ..httpClientAdapter = _FakeAdapter(
            (_) => ResponseBody.fromString('{}', 200),
          );
        final api = CampusMapApi(
          baseUrl: 'https://map.duohuo.org.cn',
          dio: dio,
        );
        final origin = await api.ensureResourceProxy();
        expect(origin, isNotNull);
        expect(origin!.host, '127.0.0.1');
        expect(await api.ensureResourceProxy(), origin);

        final rewritten = api.rewriteResourceUri(
          Uri.parse(
            'https://map.duohuo.org.cn/admin/model-viewer.html?building_id=b1',
          ),
        );
        expect(rewritten.origin, origin.origin);
        expect(rewritten.path, '/admin/model-viewer.html');

        api.close();
        dio.close();
      },
    );
  });

  group('Widget proxy wiring', () {
    testWidgets(
      'CampusBuildingModelPage loads proxied URI in WebView while preserving canonical URI',
      (tester) async {
        final previousPlatform = WebViewPlatform.instance;
        final webPlatform = _FakeWebViewPlatform();
        WebViewPlatform.instance = webPlatform;
        addTearDown(() {
          if (previousPlatform != null) {
            WebViewPlatform.instance = previousPlatform;
          }
        });

        final source = _ProxyStubSource(Uri.parse('http://127.0.0.1:51234'));
        final model = CampusBuildingModel(
          url: Uri.parse('https://map.example.test/models/lib.glb'),
          floors: const [CampusModelFloor(levelIndex: 0, displayName: '1F')],
        );
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        try {
          await tester.pumpWidget(
            MaterialApp(
              home: CampusBuildingModelPage(
                source: source,
                buildingId: 'b1',
                buildingName: '图书馆',
                model: model,
              ),
            ),
          );
          await tester.pump();
          await tester.pump();

          final controller = webPlatform.controllers.single;
          expect(
            controller.loaded.toString(),
            'http://127.0.0.1:51234/admin/model-viewer.html?building_id=b1&floor=all',
          );
          expect(
            await controller.delegate.navigation(
              const NavigationRequest(
                url: 'http://127.0.0.1:51234/admin/model-viewer.html?building_id=b1&floor=0',
                isMainFrame: true,
              ),
            ),
            NavigationDecision.navigate,
          );
          expect(
            await controller.delegate.navigation(
              const NavigationRequest(
                url: 'https://evil.example.test/admin/model-viewer.html',
                isMainFrame: true,
              ),
            ),
            NavigationDecision.prevent,
          );

          // Trigger WebView failure and verify canonical link is shown for copy
          controller.delegate.resourceError(
            const WebResourceError(
              errorCode: -2,
              description: 'net::ERR_FAILED',
              isForMainFrame: true,
            ),
          );
          await tester.pump();
          expect(
            find.text(
              'https://map.example.test/admin/model-viewer.html?building_id=b1&floor=all',
            ),
            findsOneWidget,
          );
        } finally {
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );

    testWidgets(
      'CampusBuildingPhotosEntry resolves thumbnail NetworkImage through proxy',
      (tester) async {
        final source = _ProxyStubSource(Uri.parse('http://127.0.0.1:51234'));
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: CampusBuildingPhotosEntry(
                source: source,
                buildingId: 'b1',
                buildingName: '图书馆',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final image =
            tester.widget<Image>(find.byType(Image)).image as ResizeImage;
        final network = image.imageProvider as NetworkImage;
        expect(network.url, 'http://127.0.0.1:51234/photos/library.jpg');
      },
    );
  });
}
