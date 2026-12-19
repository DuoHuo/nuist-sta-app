import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nuist_sta_app/core/auth/aia_trust.dart';
import 'package:nuist_sta_app/core/config/api_endpoints.dart';
import 'package:nuist_sta_app/core/logging/app_log.dart';
import 'package:nuist_sta_app/core/logging/http_diagnostics.dart';
import 'package:nuist_sta_app/core/network/client_metadata.dart';
import 'package:nuist_sta_app/core/network/direct_dio.dart';
import 'package:nuist_sta_app/core/network/owned_api_client.dart';
import 'package:nuist_sta_app/core/network/shared_http_pool.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_export_api.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_export_models.dart';
import 'package:nuist_sta_app/shell/announcement/announcement_api.dart';
import 'package:nuist_sta_app/shell/profile/about/contributor_api.dart';
import 'package:nuist_sta_app/shell/profile/about/contributor_avatar.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.respond);

  final ResponseBody Function(RequestOptions) respond;
  final requests = <RequestOptions>[];
  bool closed = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return respond(options);
  }

  @override
  void close({bool force = false}) => closed = true;
}

const _metadata = ClientMetadata(
  platform: 'android',
  appPackage: 'org.example.nuist',
  appChannel: 'ci',
  appVersion: '0.2.8+test',
  appVersionCode: 2800,
  clientId: 'abcdefabcdefabcdefabcdefabcdefabcdefabcdefabcdefabcdefabcdefabcd',
  androidVersion: '16',
  androidSdk: 36,
  romName: 'OriginOS',
  romVersion: '5',
);

const _snapshot = TimetableExportSnapshot(
  payload: {'name': '测试课表', 'items': <Object>[]},
  courseCount: 0,
  examCount: 0,
  otherCount: 0,
  skippedItems: [],
  warnings: [],
);

ResponseBody _json(Object value) => ResponseBody.fromString(
  jsonEncode(value),
  200,
  headers: {
    Headers.contentTypeHeader: ['application/json'],
  },
);

(Dio, _Adapter) _client(
  ResponseBody Function(RequestOptions) respond, {
  BaseOptions? options,
}) {
  final adapter = _Adapter(respond);
  final dio = createOwnedApiDio(
    options: options,
    metadataProvider: () async => _metadata,
  )..httpClientAdapter = adapter;
  addTearDown(() => dio.close(force: true));
  return (dio, adapter);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('公告、贡献者、分享与同域头像均通过相同元数据协议', () async {
    final (dio, adapter) = _client((request) {
      if (request.path.endsWith('/announcement')) return _json({'items': []});
      if (request.path.endsWith('/contributors')) {
        return _json({'code': 0, 'data': []});
      }
      if (request.path.endsWith('/wakeup-share')) {
        return _json({
          'code': 0,
          'data': {'shareText': '测试口令'},
        });
      }
      return ResponseBody.fromBytes([1, 2, 3], 200);
    });
    final announcements = AnnouncementApi(dio: dio);
    final contributors = ContributorApi(dio: dio);
    final exports = TimetableExportApi(dio: dio);
    final avatars = ContributorAvatarLoader(dio: dio);
    await announcements.fetch(etag: '"existing"');
    await contributors.fetch(null);
    await exports.generate(_snapshot);
    expect(await avatars.load('$kContributorsEndpoint/avatars/sample'), [
      1,
      2,
      3,
    ]);
    expect(adapter.requests, hasLength(4));
    for (final request in adapter.requests) {
      for (final entry in _metadata.headers.entries) {
        expect(request.headers[entry.key], entry.value);
      }
      expect(request.followRedirects, isTrue);
      expect(
        request.headers.keys.map((e) => e.toLowerCase()),
        isNot(contains('cookie')),
      );
    }
    expect(adapter.requests.first.headers['If-None-Match'], '"existing"');
    expect(adapter.requests[2].data, _snapshot.payload);
    expect(adapter.requests[2].method, 'POST');
    announcements.close();
    contributors.close();
    exports.close();
    avatars.close();
    expect(adapter.closed, isFalse);
  });

  test('外域、假后缀域、HTTP、非标准端口与带用户信息的地址被拒绝', () async {
    final (dio, adapter) = _client((_) => _json({}));
    final origin = Uri.parse(kApiBase);
    for (final url in [
      'https://example.com/api',
      'https://${origin.host}.example.com/api',
      'http://${origin.host}/api',
      'https://${origin.host}:444/api',
      'https://user@${origin.host}/api',
    ]) {
      await expectLater(dio.get<Object?>(url), throwsA(isA<DioException>()));
    }
    expect(adapter.requests, isEmpty);
  });

  test('添加元数据时保留调用方的普通扩展头和其他请求头', () async {
    final (dio, adapter) = _client((_) => _json({}));
    const headers = {
      'X-App-Feature': 'test-feature',
      'x-device-feature': 'test-device-feature',
      'Authorization': 'test-credential',
      'Cookie': 'test-session',
      'traceparent': 'test-trace',
      'tracestate': 'test-state',
    };
    await dio.get<Object?>(
      kAnnouncementEndpoint,
      options: Options(headers: headers),
    );
    final request = adapter.requests.single;
    expect(request.headers['X-Client-ID'], _metadata.clientId);
    expect(request.headers['X-App-Channel'], 'ci');
    for (final entry in headers.entries) {
      expect(request.headers[entry.key], entry.value);
    }
  });

  test('保留客户端默认重定向设置并允许单次请求覆盖', () async {
    final (dio, adapter) = _client(
      (_) => _json({}),
      options: BaseOptions(followRedirects: false, maxRedirects: 2),
    );
    await dio.get<Object?>(kAnnouncementEndpoint);
    await dio.get<Object?>(
      kAnnouncementEndpoint,
      options: Options(followRedirects: true, maxRedirects: 4),
    );
    await dio.get<Object?>(
      kAnnouncementEndpoint,
      options: Options(followRedirects: false, maxRedirects: 1),
    );
    expect(adapter.requests[0].followRedirects, isFalse);
    expect(adapter.requests[0].maxRedirects, 2);
    expect(adapter.requests[1].followRedirects, isTrue);
    expect(adapter.requests[1].maxRedirects, 4);
    expect(adapter.requests[2].followRedirects, isFalse);
    expect(adapter.requests[2].maxRedirects, 1);
  });

  test('元数据加载失败不阻断业务，也不把异常正文写入日志', () async {
    final records = <Map<String, Object?>>[];
    await AppLog.resetForTesting();
    AppLog.recordListenerForTesting = records.add;
    addTearDown(AppLog.resetForTesting);
    final adapter = _Adapter((_) => _json({}));
    final dio = createOwnedApiDio(
      metadataProvider: () async {
        throw StateError('private-header-${_metadata.clientId}');
      },
    )..httpClientAdapter = adapter;
    addTearDown(() => dio.close(force: true));
    await dio.get<Object?>(kAnnouncementEndpoint);
    expect(adapter.requests.single.headers['X-Client-Metadata-Version'], '1');
    expect(adapter.requests.single.headers.containsKey('X-Client-ID'), isFalse);
    expect(jsonEncode(records), isNot(contains(_metadata.clientId!)));
    expect(jsonEncode(records), isNot(contains('private-header')));
  });

  test('头像请求合并、版本不变复用且失败不缓存', () async {
    var fail = false;
    final (dio, adapter) = _client(
      (_) => fail
          ? ResponseBody.fromString('', 503)
          : ResponseBody.fromBytes([1], 200),
    );
    final avatars = ContributorAvatarLoader(dio: dio);
    addTearDown(avatars.close);
    const url = '$kContributorsEndpoint/avatars/sample';
    await Future.wait([avatars.load(url), avatars.load(url)]);
    expect(adapter.requests, hasLength(1));
    await avatars.load(url);
    expect(adapter.requests, hasLength(1));
    fail = true;
    expect(await avatars.load(url, crc32: '11111111'), isNull);
    fail = false;
    expect(await avatars.load(url, crc32: '11111111'), [1]);
    expect(adapter.requests, hasLength(3));
    expect(await avatars.load('https://example.com/a.png'), isNull);
    expect(adapter.requests, hasLength(3));
  });

  test('WakeUp POST 失败只请求一次，已取消请求不发出', () async {
    final (dio, adapter) = _client((_) => ResponseBody.fromString('', 503));
    final api = TimetableExportApi(dio: dio);
    await expectLater(
      api.generate(_snapshot),
      throwsA(isA<TimetableExportException>()),
    );
    expect(adapter.requests, hasLength(1));
    final cancel = CancelToken()..cancel();
    await expectLater(
      api.generate(_snapshot, cancelToken: cancel),
      throwsA(isA<DioException>()),
    );
    expect(adapter.requests, hasLength(1));
  });

  test('关闭头像加载器取消自己的在途请求，不关闭借用客户端或回写缓存', () async {
    final started = Completer<void>();
    final body = StreamController<Uint8List>();
    final (dio, adapter) = _client((_) {
      started.complete();
      return ResponseBody(body.stream, 200);
    });
    final avatars = ContributorAvatarLoader(dio: dio);
    const url = '$kContributorsEndpoint/avatars/pending';
    final pending = avatars.load(url);
    await started.future;
    avatars.close();
    body.add(Uint8List.fromList([1, 2, 3]));
    unawaited(body.close());
    expect(await pending, isNull);
    expect(await avatars.load(url), isNull);
    expect(adapter.closed, isFalse);
    expect(adapter.requests, hasLength(1));
  });

  test('图片解码失败驱逐后可以重新获取；超大响应不缓存', () async {
    var oversized = false;
    final (dio, adapter) = _client(
      (_) => ResponseBody.fromBytes(
        oversized ? Uint8List(2 * 1024 * 1024 + 1) : [1, 2, 3],
        200,
      ),
    );
    final avatars = ContributorAvatarLoader(dio: dio);
    const url = '$kContributorsEndpoint/avatars/decode-failure';
    await avatars.load(url);
    avatars.evict(url);
    await avatars.load(url);
    expect(adapter.requests, hasLength(2));
    avatars.evict(url);
    oversized = true;
    expect(await avatars.load(url), isNull);
    oversized = false;
    expect(await avatars.load(url), [1, 2, 3]);
    expect(adapter.requests, hasLength(4));
  });

  group('共享底层传输连接池与安全边界', () {
    test('自有服务与公网直连分池共享传输适配器，各业务仍保留独立 Dio 边界', () {
      final owned1 = createOwnedApiDio(
        options: BaseOptions(connectTimeout: const Duration(seconds: 3)),
      );
      final owned2 = createOwnedApiDio(
        options: BaseOptions(connectTimeout: const Duration(seconds: 8)),
      );
      final pu = createPuDio();
      final shuttle = createShuttleDio();
      addTearDown(() {
        owned1.close(force: true);
        owned2.close(force: true);
        pu.close(force: true);
        shuttle.close(force: true);
      });

      expect(identical(owned1, owned2), isFalse);
      expect(owned1.options.connectTimeout, const Duration(seconds: 3));
      expect(owned2.options.connectTimeout, const Duration(seconds: 8));

      final ownedAdapter1 = unwrapHttpDiagnostics(
        owned1.httpClientAdapter,
      ) as SharedHttpClientAdapter;
      final ownedAdapter2 = unwrapHttpDiagnostics(
        owned2.httpClientAdapter,
      ) as SharedHttpClientAdapter;
      final puAdapter = unwrapHttpDiagnostics(
        pu.httpClientAdapter,
      ) as SharedHttpClientAdapter;
      final shuttleAdapter = unwrapHttpDiagnostics(
        shuttle.httpClientAdapter,
      ) as SharedHttpClientAdapter;

      expect(ownedAdapter1.pool, same(CoreHttpPools.ownedApi));
      expect(ownedAdapter2.pool, same(CoreHttpPools.ownedApi));
      expect(puAdapter.pool, same(CoreHttpPools.directPublic));
      expect(shuttleAdapter.pool, same(CoreHttpPools.directPublic));
      expect(ownedAdapter1.pool, isNot(same(puAdapter.pool)));
    });

    test('单个业务关闭 Dio 仅解绑自身句柄不误杀共享池，统一 reset 可失效并自动重建', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        request.response.write(request.headers.value('x-biz') ?? 'none');
        await request.response.close();
      });

      var createdClients = 0;
      final pool = SharedHttpClientPool(
        createHttpClient: () {
          createdClients++;
          return HttpOverrides.runWithHttpOverrides(
            HttpClient.new,
            _DirectHttpOverrides(),
          );
        },
      );
      addTearDown(() => pool.reset(force: true));

      final dioA = Dio()
        ..httpClientAdapter = pool.acquire()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              options.headers['x-biz'] = 'biz-a';
              handler.next(options);
            },
          ),
        );
      final dioB = Dio()
        ..httpClientAdapter = pool.acquire()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              options.headers['x-biz'] = 'biz-b';
              handler.next(options);
            },
          ),
        );
      addTearDown(() {
        dioA.close(force: true);
        dioB.close(force: true);
      });

      final url = 'http://127.0.0.1:${server.port}/ping';
      expect(pool.activeHandles, 2);
      expect((await dioA.get<String>(url)).data, 'biz-a');
      expect((await dioB.get<String>(url)).data, 'biz-b');
      expect(createdClients, 1);
      expect(pool.hasUnderlyingAdapter, isTrue);

      // 关闭业务 A 后，A 不能再发请求，但底层共享池仍存活且业务 B 正常复用。
      dioA.close(force: true);
      dioA.close(force: true); // 重复关闭幂等，不重复扣减引用计数。
      expect(pool.activeHandles, 1);
      expect(pool.hasUnderlyingAdapter, isTrue);
      await expectLater(dioA.get<String>(url), throwsA(isA<DioException>()));
      expect((await dioB.get<String>(url)).data, 'biz-b');
      expect(createdClients, 1);

      // 统一失效重置后，底层适配器被清空，业务 B 下次请求自动懒重建新连接池。
      pool.reset(force: true);
      expect(pool.resetCount, 1);
      expect(pool.hasUnderlyingAdapter, isFalse);
      expect((await dioB.get<String>(url)).data, 'biz-b');
      expect(pool.hasUnderlyingAdapter, isTrue);
      expect(createdClients, 2);
    });

    test(
      'SharedHttpClientAdapter.resetClients 优雅关闭不强杀同池并发在途请求并立即为新请求重建',
      () async {
        final slowEntered = Completer<void>();
        final releaseSlow = Completer<void>();
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() async {
          if (!releaseSlow.isCompleted) releaseSlow.complete();
          await server.close(force: true);
        });
        server.listen((request) async {
          if (request.uri.path == '/slow') {
            if (!slowEntered.isCompleted) slowEntered.complete();
            await releaseSlow.future;
            request.response.write('slow-ok');
          } else {
            request.response.write('fast-ok');
          }
          await request.response.close();
        });

        var createdClients = 0;
        final pool = SharedHttpClientPool(
          createHttpClient: () {
            createdClients++;
            return HttpOverrides.runWithHttpOverrides(
              HttpClient.new,
              _DirectHttpOverrides(),
            );
          },
        );
        addTearDown(() => pool.reset(force: true));

        final adapterA = pool.acquire();
        final adapterB = pool.acquire();
        final dioA = Dio()..httpClientAdapter = adapterA;
        final dioB = Dio()..httpClientAdapter = adapterB;
        addTearDown(() {
          dioA.close(force: true);
          dioB.close(force: true);
        });

        final inFlight = dioA.get<String>(
          'http://127.0.0.1:${server.port}/slow',
        );
        await slowEntered.future;

        // 业务 B 触发 resetClients，只优雅关闭空闲连接并清空池引用，不得强杀 A 的在途请求。
        adapterB.resetClients();
        expect(pool.resetCount, 1);
        expect(pool.hasUnderlyingAdapter, isFalse);

        // 业务 B 发起新请求立即懒建新连接池。
        final fast = await dioB.get<String>(
          'http://127.0.0.1:${server.port}/fast',
        );
        expect(fast.data, 'fast-ok');
        expect(createdClients, 2);
        expect(pool.hasUnderlyingAdapter, isTrue);

        // 放行 A 的在途请求，应正常读完响应。
        releaseSlow.complete();
        expect((await inFlight).data, 'slow-ok');
      },
    );

    test('SharedHttpClientPool 感知 SecurityContext 对象切换并自动优雅轮换底层适配器', () async {
      final slowEntered = Completer<void>();
      final releaseSlow = Completer<void>();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        if (!releaseSlow.isCompleted) releaseSlow.complete();
        await server.close(force: true);
      });
      server.listen((request) async {
        if (request.uri.path == '/slow') {
          if (!slowEntered.isCompleted) slowEntered.complete();
          await releaseSlow.future;
          request.response.write('slow-ok');
        } else {
          request.response.write('fast-ok');
        }
        await request.response.close();
      });

      final ctx1 = SecurityContext(withTrustedRoots: false);
      final ctx2 = SecurityContext(withTrustedRoots: false);
      var currentContext = ctx1;
      final observedContexts = <SecurityContext>[];
      final pool = SharedHttpClientPool(
        securityContextProvider: () => currentContext,
        createHttpClient: () {
          observedContexts.add(currentContext);
          return HttpOverrides.runWithHttpOverrides(
            () => HttpClient(context: currentContext),
            _DirectHttpOverrides(),
          );
        },
      );
      addTearDown(() => pool.reset(force: true));

      final dioA = Dio()..httpClientAdapter = pool.acquire();
      final dioB = Dio()..httpClientAdapter = pool.acquire();
      addTearDown(() {
        dioA.close(force: true);
        dioB.close(force: true);
      });

      final fastUrl = 'http://127.0.0.1:${server.port}/fast';
      final slowUrl = 'http://127.0.0.1:${server.port}/slow';

      expect((await dioA.get<String>(fastUrl)).data, 'fast-ok');
      expect((await dioB.get<String>(fastUrl)).data, 'fast-ok');
      expect(observedContexts, [same(ctx1)]);
      expect(pool.boundContext, same(ctx1));
      expect(pool.resetCount, 0);

      // A 持有在途请求期间切换 SecurityContext，B 发起新请求时自动优雅轮换且不杀 A。
      final inFlight = dioA.get<String>(slowUrl);
      await slowEntered.future;
      currentContext = ctx2;

      expect((await dioB.get<String>(fastUrl)).data, 'fast-ok');
      expect(pool.resetCount, 1);
      expect(observedContexts, [same(ctx1), same(ctx2)]);
      expect(pool.boundContext, same(ctx2));

      // 同一新上下文的后续请求不再重复重置。
      expect((await dioB.get<String>(fastUrl)).data, 'fast-ok');
      expect(pool.resetCount, 1);

      releaseSlow.complete();
      expect((await inFlight).data, 'slow-ok');

      // 确认校园引导池已接入 AiaTrust.shared.context 提供者。
      expect(
        CoreHttpPools.campusBootstrap.securityContextProvider?.call(),
        same(AiaTrust.shared.context),
      );
    });
  });
}

class _DirectHttpOverrides extends HttpOverrides {}
