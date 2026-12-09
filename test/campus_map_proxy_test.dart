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

Future<void> _waitForDiskCache(
  Directory directory,
  int expectedEntries,
  DateTime savedAt,
) async {
  final stopwatch = Stopwatch()..start();
  while (stopwatch.elapsed < const Duration(seconds: 10)) {
    // 元数据最后重命名；它出现时，对应的缓存正文已写完。
    var entries = 0;
    await for (final entry in directory.list()) {
      if (entry is! File || !entry.path.endsWith('.meta.json')) continue;
      final metadata = jsonDecode(await entry.readAsString()) as Map;
      if (metadata['savedAtMs'] == savedAt.millisecondsSinceEpoch) entries++;
    }
    if (entries == expectedEntries) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  throw TimeoutException('等待 $expectedEntries 条地图缓存写盘超时');
}

void main() {
  final upstream = Uri.parse('https://map.duohuo.org.cn/');
  final proxyOrigin = Uri.parse('http://127.0.0.1:45678');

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
      await _waitForDiskCache(tempDir, 1, now);

      final g2 = await _httpGet(origin.replace(path: '/glyphs/Noto/0-255.pbf'));
      expect(g2.status, 200);
      expect(utf8.decode(g2.body), 'glyph-data-1');
      expect(glyphCalls, 1);

      // Vector tile: initial 200 writes cache
      final t1 = await _httpGet(origin.replace(path: '/martin/campus/14/9/9'));
      expect(t1.status, 200);
      expect(t1.body, equals(const [1, 2, 3, 4]));
      await _waitForDiskCache(tempDir, 2, now);

      // Second request sends If-None-Match and handles 304 by returning cached 200 bytes
      tileMode = '304';
      now = now.add(const Duration(seconds: 1));
      final t2 = await _httpGet(origin.replace(path: '/martin/campus/14/9/9'));
      expect(t2.status, 200);
      expect(t2.body, equals(const [1, 2, 3, 4]));
      expect(tileRequests[1].headers['If-None-Match'], '"v1"');
      // 等待 304 的后台刷新完成，避免清理目录时仍有写盘操作。
      await _waitForDiskCache(tempDir, 1, now);

      // Third request: upstream fails -> falls back to stale cached bytes
      tileMode = 'offline';
      final t3 = await _httpGet(origin.replace(path: '/martin/campus/14/9/9'));
      expect(t3.status, 200);
      expect(t3.body, equals(const [1, 2, 3, 4]));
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
