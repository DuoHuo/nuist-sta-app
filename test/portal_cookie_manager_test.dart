import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nuist_sta_app/core/auth/campus_transport.dart';
import 'package:nuist_sta_app/core/auth/cas_session.dart';
import 'package:nuist_sta_app/core/auth/nuist_login.dart';
import 'package:nuist_sta_app/core/auth/portal_cookie_manager.dart';
import 'package:nuist_sta_app/core/auth/portal_cookie_store.dart';
import 'package:nuist_sta_app/core/auth/portal_exceptions.dart';
import 'package:nuist_sta_app/core/auth/portal_http.dart';
import 'package:nuist_sta_app/core/auth/safe_message.dart';
import 'package:nuist_sta_app/core/auth/secure_cookie_storage.dart';
import 'package:nuist_sta_app/core/auth/service_auth_spec.dart';
import 'package:nuist_sta_app/core/auth/session_executor.dart';
import 'package:nuist_sta_app/core/auth/student_id_mask.dart';
import 'package:nuist_sta_app/core/logging/diagnostic_error.dart';

class _CookieAdapter implements HttpClientAdapter {
  _CookieAdapter(this.respond);

  final ResponseBody Function(RequestOptions options) respond;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => respond(options);

  @override
  void close({bool force = false}) {}
}

class _MemoryCookieStorage implements Storage {
  final values = <String, String>{};
  int writes = 0;
  @override
  Future<void> init(bool persistSession, bool ignoreExpires) async {}
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async {
    writes++;
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }

  @override
  Future<void> deleteAll(List<String> keys) async {
    for (final key in keys) {
      values.remove(key);
    }
  }
}

Dio _client(
  CookieJar jar,
  ResponseBody Function(RequestOptions options) respond,
) {
  final client = Dio()
    ..httpClientAdapter = _CookieAdapter(respond)
    ..interceptors.add(PortalCookieManager(jar));
  addTearDown(() => client.close(force: true));
  return client;
}

Future<Map<String, String>> _cookies(CookieJar jar, Uri uri) async => {
  for (final cookie in await jar.loadForRequest(uri)) cookie.name: cookie.value,
};

void main() {
  final auth = Uri.parse('https://auth.campus.test/auth/login');
  final business = Uri.parse('https://business.campus.test/app/index');

  test('各重定向状态码跨域跳转均不覆盖另一域的同名会话 Cookie', () async {
    for (final status in PortalHttp.redirectCodes) {
      for (final (source, target) in [(auth, business), (business, auth)]) {
        final jar = CookieJar();
        await jar.saveFromResponse(target, [
          Cookie('JSESSIONID', 'target-session')..path = '/',
        ]);
        final client = _client(
          jar,
          (_) => ResponseBody.fromString(
            '',
            status,
            headers: {
              HttpHeaders.locationHeader: [target.toString()],
              HttpHeaders.setCookieHeader: [
                'JSESSIONID=source-session; Path=/',
              ],
            },
          ),
        );

        final response = await client.getUri<dynamic>(
          source,
          options: PortalHttp.options(),
        );

        expect(await _cookies(jar, source), {'JSESSIONID': 'source-session'});
        expect(await _cookies(jar, target), {'JSESSIONID': 'target-session'});
        expect(response.statusCode, status);
        expect(response.headers.value(HttpHeaders.locationHeader), '$target');
        expect(response.headers[HttpHeaders.setCookieHeader], [
          'JSESSIONID=source-session; Path=/',
        ]);
      }
    }
  });

  test('同域跳转不把默认 Path 的 Cookie 复制到目标路径', () async {
    final jar = CookieJar();
    final target = auth.replace(path: '/app/index');
    final client = _client(
      jar,
      (_) => ResponseBody.fromString(
        '',
        302,
        headers: {
          HttpHeaders.locationHeader: [target.path],
          HttpHeaders.setCookieHeader: ['JSESSIONID=auth-session'],
        },
      ),
    );

    await client.getUri<dynamic>(auth, options: PortalHttp.options());

    expect(await _cookies(jar, auth), {'JSESSIONID': 'auth-session'});
    expect(await _cookies(jar, target), isEmpty);
  });

  test('显式 Domain 仍按作用域共享，保留多条 Cookie 和 Expires 解析', () async {
    final jar = CookieJar();
    final client = _client(
      jar,
      (_) => ResponseBody.fromString(
        '',
        302,
        headers: {
          HttpHeaders.locationHeader: ['$business'],
          HttpHeaders.setCookieHeader: [
            'shared=domain-session; Domain=campus.test; Path=/; '
                'Expires=Wed, 09 Jun 2038 10:18:14 GMT; HttpOnly; Secure',
            'JSESSIONID=auth-session; Path=/; HttpOnly',
          ],
        },
      ),
    );

    await client.getUri<dynamic>(auth, options: PortalHttp.options());

    expect(await _cookies(jar, auth), {
      'shared': 'domain-session',
      'JSESSIONID': 'auth-session',
    });
    expect(await _cookies(jar, business), {'shared': 'domain-session'});
    expect(await _cookies(jar, Uri.parse('https://unrelated.test/')), isEmpty);
    final shared = (await jar.loadForRequest(business)).single;
    expect(shared.secure, isTrue);
    expect(shared.httpOnly, isTrue);
    expect(shared.expires, DateTime.utc(2038, 6, 9, 10, 18, 14));
  });

  test('进入 Dio 错误分支的重定向也只保存响应来源的 Cookie', () async {
    final jar = CookieJar();
    final client = _client(
      jar,
      (_) => ResponseBody.fromString(
        '',
        302,
        headers: {
          HttpHeaders.locationHeader: ['$business'],
          HttpHeaders.setCookieHeader: ['JSESSIONID=auth-session; Path=/'],
        },
      ),
    );

    await expectLater(
      client.getUri<dynamic>(
        auth,
        options: Options(
          followRedirects: false,
          validateStatus: (status) => status == 200,
        ),
      ),
      throwsA(isA<DioException>()),
    );

    expect(await _cookies(jar, auth), {'JSESSIONID': 'auth-session'});
    expect(await _cookies(jar, business), isEmpty);
  });

  test('多跳登录每一跳及时保存 Cookie，下一跳只带匹配的会话', () async {
    final jar = CookieJar();
    final callback = business.replace(path: '/callback');
    final visited = <Uri>[];
    final client = _client(jar, (options) {
      visited.add(options.uri);
      if (options.uri == auth) {
        return ResponseBody.fromString(
          '',
          302,
          headers: {
            HttpHeaders.locationHeader: ['$callback'],
            HttpHeaders.setCookieHeader: [
              'JSESSIONID=auth-session; Path=/',
              'CASTGC=synthetic-ticket; Path=/',
            ],
          },
        );
      }
      if (options.uri == callback) {
        expect(options.headers[HttpHeaders.cookieHeader], isNull);
        return ResponseBody.fromString(
          '',
          302,
          headers: {
            HttpHeaders.locationHeader: [business.path],
            HttpHeaders.setCookieHeader: [
              'JSESSIONID=business-session; Path=/',
            ],
          },
        );
      }
      expect(options.uri, business);
      expect(
        options.headers[HttpHeaders.cookieHeader],
        'JSESSIONID=business-session',
      );
      return ResponseBody.fromString('已登录', 200);
    });
    final http = PortalHttp(client);

    final response = await http.followRedirects(await http.get(auth));

    expect(visited, [auth, callback, business]);
    expect(response.data, '已登录');
    expect(response.realUri, business);
    expect(await _cookies(jar, auth), {
      'JSESSIONID': 'auth-session',
      'CASTGC': 'synthetic-ticket',
    });
    expect(await _cookies(jar, business), {'JSESSIONID': 'business-session'});
  });

  for (final status in [200, 302]) {
    test('HTTP $status 响应里 SameSite=None 缺 Secure 的 Cookie 被修正后仍入库', () async {
      final jar = CookieJar();
      final client = _client(
        jar,
        (_) => ResponseBody.fromString(
          '',
          status,
          headers: {
            HttpHeaders.locationHeader: ['$business'],
            HttpHeaders.setCookieHeader: [
              'JSESSIONID=auth-session; Path=/; HttpOnly',
              'legacy=1; Path=/; HttpOnly; SameSite=None',
            ],
          },
        ),
      );

      final response = await client.getUri<dynamic>(
        auth,
        options: PortalHttp.options(),
      );

      expect(response.statusCode, status);
      final cookies = await jar.loadForRequest(auth);
      expect(
        {for (final cookie in cookies) cookie.name: cookie.value},
        {'JSESSIONID': 'auth-session', 'legacy': '1'},
      );
      // 去掉非法属性后按普通 Cookie 保存，原生客户端不区分 SameSite。
      expect(cookies.firstWhere((c) => c.name == 'legacy').sameSite, isNull);
    });
  }

  test('带 Secure 的 SameSite=None 原样保留', () async {
    final jar = CookieJar();
    final client = _client(
      jar,
      (_) => ResponseBody.fromString(
        '',
        200,
        headers: {
          HttpHeaders.setCookieHeader: [
            'strict=1; Path=/; HttpOnly; SameSite=None; Secure',
          ],
        },
      ),
    );

    await client.getUri<dynamic>(auth, options: PortalHttp.options());

    final cookie = (await jar.loadForRequest(auth)).single;
    expect(cookie.sameSite, SameSite.none);
    expect(cookie.secure, isTrue);
  });

  test('无法解析的 Cookie 单条跳过，同响应其它 Cookie 不受影响', () async {
    final jar = CookieJar();
    final client = _client(
      jar,
      (_) => ResponseBody.fromString(
        '',
        200,
        headers: {
          HttpHeaders.setCookieHeader: [
            'good=1; Path=/; HttpOnly',
            'bad-without-equals; Path=/',
          ],
        },
      ),
    );

    final response = await client.getUri<dynamic>(
      auth,
      options: PortalHttp.options(),
    );

    expect(response.statusCode, 200);
    expect(await _cookies(jar, auth), {'good': '1'});
  });

  test('一条 header 合并多个 Cookie 时，只修正非法的那条', () async {
    final jar = CookieJar();
    final client = _client(
      jar,
      (_) => ResponseBody.fromString(
        '',
        200,
        headers: {
          HttpHeaders.setCookieHeader: [
            'good=1; Path=/, bad=2; Path=/; SameSite=None',
          ],
        },
      ),
    );

    await client.getUri<dynamic>(auth, options: PortalHttp.options());

    final cookies = await jar.loadForRequest(auth);
    expect(
      {for (final cookie in cookies) cookie.name: cookie.value},
      {'good': '1', 'bad': '2'},
    );
    expect(cookies.firstWhere((c) => c.name == 'bad').sameSite, isNull);
  });

  test('已取消响应的onResponse与saveCookies都不能写回CAS Cookie', () async {
    final jar = CookieJar();
    final manager = PortalCookieManager(jar);
    final cancel = CancelToken()..cancel('认证已超时');
    final response = Response<dynamic>(
      requestOptions: RequestOptions(
        path: 'https://auth.test/authserver/login',
        cancelToken: cancel,
      ),
      statusCode: 200,
      headers: Headers.fromMap({
        HttpHeaders.setCookieHeader: ['CASTGC=stale; Path=/authserver'],
      }),
    );
    await manager.onResponse(response, ResponseInterceptorHandler());
    await manager.saveCookies(response);
    expect(
      await jar.loadForRequest(Uri.https('auth.test', '/authserver/login')),
      isEmpty,
    );
  });

  test('store模式合并Cookie只受保护解析一次，Expires逗号与坏项均不影响合法Cookie', () async {
    final storage = _MemoryCookieStorage();
    final store = PortalCookieStore(storage: storage);
    final jar = store.openJar();
    final client = _client(
      jar,
      (_) => ResponseBody.fromString(
        '',
        200,
        headers: {
          HttpHeaders.setCookieHeader: [
            'a=1; Expires=Wed, 09 Jun 2038 10:18:14 GMT, b=2; Path=/, =invalid; Path=/',
          ],
        },
      ),
    );
    final managerIndex = client.interceptors.indexWhere(
      (interceptor) => interceptor is PortalCookieManager,
    );
    client.interceptors[managerIndex] = PortalCookieManager(jar, store: store);
    await client.getUri<dynamic>(auth, options: PortalHttp.options());
    final cookies = await jar.loadForRequest(auth);
    expect(
      {for (final cookie in cookies) cookie.name: cookie.value},
      {'a': '1', 'b': '2'},
    );
    expect(
      cookies.singleWhere((cookie) => cookie.name == 'a').expires,
      DateTime.utc(2038, 6, 9, 10, 18, 14),
    );
  });

  test('没有合法SetCookie时store模式直接返回，不调用持久化写入', () async {
    final storage = _MemoryCookieStorage();
    final store = PortalCookieStore(storage: storage);
    final manager = PortalCookieManager(store.openJar(), store: store);
    await manager.saveCookies(
      Response<dynamic>(
        requestOptions: RequestOptions(path: 'https://empty.test/'),
        statusCode: 200,
        headers: Headers.fromMap({
          HttpHeaders.setCookieHeader: ['=invalid; Path=/'],
        }),
      ),
    );
    expect(storage.writes, 0);
    expect(storage.values, isEmpty);
  });

  test('PortalHttp手动重定向终点503保留诊断原因，不泄漏裸DioException', () async {
    final jar = CookieJar();
    final http = PortalHttp(
      _client(
        jar,
        (options) => options.uri.path == '/start'
            ? ResponseBody.fromString(
                '',
                302,
                headers: {
                  HttpHeaders.locationHeader: ['/failed'],
                },
              )
            : ResponseBody.fromString('维护中', 503),
      ),
    );
    final response = await http.get(Uri.https('redirect.test', '/start'));
    await expectLater(
      http.followRedirects(response),
      throwsA(
        isA<DiagnosticException>()
            .having((error) => error.context['status_code'], 'status', 503)
            .having((error) => error.cause, 'cause', isA<DioException>())
            .having((error) => error.causeStackTrace, 'stack', isNotNull),
      ),
    );
  });

  test('学号脱敏 maskStudentId 覆盖 12 位、10 位、短串与空串', () {
    expect(maskStudentId('202512340001'), '2025******01');
    expect(maskStudentId('2023123401'), '2023****01');
    expect(maskStudentId('123456'), '1*****');
    expect(maskStudentId('1'), '1');
    expect(maskStudentId(''), '');
  });

  group('认证诊断与安全错误文案', () {
    const forbidden = [
      '{',
      '<html',
      '<!DOCTYPE',
      'JSESSIONID',
      'CASTGC',
      'Set-Cookie',
    ];

    void expectSafe(Object? data) {
      try {
        NuistLogin.parseStartAssertion(data, statusCode: 502);
        fail('should throw');
      } on PortalException catch (e) {
        final msg = e.message;
        for (final f in forbidden) {
          expect(
            msg.toLowerCase().contains(f.toLowerCase()),
            isFalse,
            reason: 'leaked "$f": $msg',
          );
        }
        expect(msg.length, lessThanOrEqualTo(100));
      }
    }

    test('响应外壳错误与缺少 request 有不同原因码', () {
      expect(
        () => NuistLogin.parseStartAssertion([], statusCode: 200),
        throwsA(
          isA<PortalLoginError>()
              .having((e) => e.code, 'code', 'assertion_response_not_object')
              .having((e) => e.stage, 'stage', 'cas.asserting'),
        ),
      );
      expect(
        () =>
            NuistLogin.parseStartAssertion({'success': true}, statusCode: 200),
        throwsA(
          isA<PortalLoginError>()
              .having((e) => e.code, 'code', 'assertion_request_missing')
              .having((e) => e.context['status_code'], 'status', 200),
        ),
      );
    });

    test('HTTP错误保留状态、Dio原因与原始栈，不误报门户登录失败', () async {
      final dio = Dio();
      addTearDown(() => dio.close(force: true));
      final options = RequestOptions(path: 'https://campus.test/service');
      final originalStack = StackTrace.fromString(
        '#0 syntheticTransport (transport.dart:4:2)',
      );
      final original = DioException(
        requestOptions: options,
        type: DioExceptionType.badResponse,
        response: Response<dynamic>(requestOptions: options, statusCode: 503),
        stackTrace: originalStack,
      );
      try {
        await PortalHttp(dio).send(() => Future.error(original, originalStack));
        fail('应抛出服务响应错误');
      } catch (error, stackTrace) {
        expect(error, isA<DiagnosticException>());
        final diagnostic = error as DiagnosticException;
        expect(diagnostic.code, 'http_status_rejected');
        expect(diagnostic.context['status_code'], 503);
        expect(diagnostic.cause, same(original));
        expect(diagnostic.causeStackTrace, same(originalStack));
        expect(stackTrace.toString(), originalStack.toString());
      }
    });

    test('Dio包裹的门户异常使用原始栈重新抛出', () async {
      final dio = Dio();
      addTearDown(() => dio.close(force: true));
      const original = PortalCredentialError(
        '合成凭据已失效',
        code: 'credential_not_allowed',
        stage: 'cas.signing',
      );
      final originalStack = StackTrace.fromString(
        '#0 syntheticSign (signer.dart:8:2)',
      );
      final wrapped = DioException(
        requestOptions: RequestOptions(path: 'https://campus.test/service'),
        error: original,
        stackTrace: originalStack,
      );
      try {
        await PortalHttp(dio).send(() => Future.error(wrapped));
        fail('应保留凭据错误');
      } catch (error, stackTrace) {
        expect(error, same(original));
        expect(stackTrace.toString(), originalStack.toString());
      }
    });

    test('startAssertion 异常 HTML/JSON/敏感文案响应均不泄漏原始响应', () {
      for (final fixture in [
        'test/fixtures/timetable/gateway_502.html',
        'test/fixtures/timetable/login_redirect_mock.html',
      ]) {
        expectSafe(File(fixture).readAsStringSync());
      }
      const html = '<!DOCTYPE html><html><body>502 Bad Gateway</body></html>';
      for (final payload in [
        {
          'code': 1,
          'datas': {'x': 'JSESSIONID=abc'},
        },
        {
          'success': false,
          'data': {'CASTGC': 'TGT-1'},
        },
        '{"foo":"bar","Set-Cookie":"JSESSIONID=1"}',
        {'success': false, 'message': html},
        {'message': html},
        {'success': false, 'message': 'Set-Cookie: CASTGC=TGT-x'},
        {'message': '错' * 150},
        {
          'success': false,
          'message': {'nested': 1},
        },
      ]) {
        expectSafe(payload);
      }
    });

    test('startAssertion 保留纯文本短提示，safeServerMessage 过滤非纯文本与敏感串', () {
      expect(
        () => NuistLogin.parseStartAssertion({'message': '未查询到设备信息'}),
        throwsA(
          isA<PortalCredentialError>().having(
            (e) => e.message,
            'message',
            startsWith('未查询到设备信息'),
          ),
        ),
      );
      expect(
        () => NuistLogin.parseStartAssertion({
          'success': false,
          'message': '<b>x</b>',
        }),
        throwsA(
          isA<PortalLoginError>().having(
            (e) => e.message,
            'message',
            kLoginFailedText,
          ),
        ),
      );
      expect(safeServerMessage('设备不存在'), '设备不存在');
      expect(safeServerMessage(42), kLoginFailedText);
      expect(safeServerMessage('{"a":1}'), kLoginFailedText);
      expect(safeServerMessage('JSESSIONID=1'), kLoginFailedText);
      expect(prefixedServerMessage('前缀：', '<html>'), kLoginFailedText);
    });
  });

  group('Cookie 内存热缓存与安全保序 Write-Behind', () {
    test('冷启动预热后重复读取全部命中内存，不再触碰底层存储且不读 Passkey 键', () async {
      final backend = _FakeSecureCookieBackend();
      final jwxt = Uri.https('jwxt.test', '/app');
      final iportal = Uri.https('iportal.test', '/home');
      backend.values['nuist_portal_passkey'] = '{"secret":"keep-untouched"}';
      backend.values['portal_cookie_.index'] = jsonEncode([
        jwxt.host,
        iportal.host,
      ]);
      backend.values['portal_cookie_${jwxt.host}'] = jsonEncode({
        '/': {
          'JSESSIONID': SerializableCookie(
            Cookie('JSESSIONID', 'jwxt-1')..path = '/',
          ).toJson(),
        },
      });
      backend.values['portal_cookie_${iportal.host}'] = jsonEncode({
        '/': {
          'MOD_AUTH_CAS': SerializableCookie(
            Cookie('MOD_AUTH_CAS', 'iportal-1')..path = '/',
          ).toJson(),
        },
      });

      final storage = SecureCookieStorage(backend: backend);
      final store = PortalCookieStore(storage: storage);
      final jar = store.openJar();

      expect(await _cookies(jar, jwxt), {'JSESSIONID': 'jwxt-1'});
      expect(await _cookies(jar, iportal), {'MOD_AUTH_CAS': 'iportal-1'});
      final readsAfterWarmup = backend.readCalls.length;
      expect(backend.readCalls, isNot(contains('nuist_portal_passkey')));

      // 并发高频读取 20 次均走内存热缓存，底层读取次数零增长。
      await Future.wait([
        for (var i = 0; i < 10; i++) _cookies(jar, jwxt),
        for (var i = 0; i < 10; i++) _cookies(jar, iportal),
      ]);
      expect(backend.readCalls.length, readsAfterWarmup);
    });

    test('防抖窗口内多次写盘合并为单次批量落盘且内存立即生效', () async {
      final backend = _FakeSecureCookieBackend();
      final storage = SecureCookieStorage(
        backend: backend,
        writeDebounce: const Duration(milliseconds: 80),
      );
      final store = PortalCookieStore(storage: storage);
      final jar = store.openJar();
      final uri = Uri.https('jwxt.test', '/api');

      for (var i = 1; i <= 5; i++) {
        await jar.saveFromResponse(uri, [
          Cookie('JSESSIONID', 'v$i')..path = '/',
        ]);
        expect(await _cookies(jar, uri), {'JSESSIONID': 'v$i'});
      }

      // 窗口到期前尚未触发底层写入。
      expect(backend.writeCalls, isEmpty);
      expect(storage.hasPendingFlush, isTrue);

      await Future<void>.delayed(const Duration(milliseconds: 140));
      await store.flushPending();
      expect(storage.hasPendingFlush, isFalse);

      // 5 次更新在底层只落盘 1 次该 host 的最终版本 v5。
      final hostWrites = backend.writeCalls
          .where((key) => key == 'portal_cookie_${uri.host}')
          .toList();
      expect(hostWrites, hasLength(1));

      final restarted = PortalCookieStore(
        storage: SecureCookieStorage(backend: backend),
      ).openJar();
      expect(await _cookies(restarted, uri), {'JSESSIONID': 'v5'});
    });

    test('登出清空立即取消未落盘旧快照且不误删 Passkey', () async {
      final backend = _FakeSecureCookieBackend();
      backend.values['nuist_portal_passkey'] = '{"secret":"keep-untouched"}';
      final storage = SecureCookieStorage(
        backend: backend,
        writeDebounce: const Duration(milliseconds: 80),
      );
      final store = PortalCookieStore(storage: storage);
      final jar = store.openJar();
      final uri = Uri.https('auth.test', '/authserver/login');

      await jar.saveFromResponse(uri, [
        Cookie('CASTGC', 'stale-ticket')..path = '/authserver',
      ]);
      expect(storage.hasPendingFlush, isTrue);

      await store.clearAll();
      expect(storage.hasPendingFlush, isFalse);

      // 等待超过原防抖窗口，确认旧快照绝不会回写。
      await Future<void>.delayed(const Duration(milliseconds: 140));
      expect(
        backend.values.keys.where((k) => k.startsWith('portal_cookie_')),
        isEmpty,
      );
      expect(
        backend.values['nuist_portal_passkey'],
        '{"secret":"keep-untouched"}',
      );

      final restarted = PortalCookieStore(
        storage: SecureCookieStorage(backend: backend),
      ).openJar();
      expect(await restarted.loadForRequest(uri), isEmpty);
    });

    test('旧快照正在底层落盘途中触发解绑与 deleteAll 时，剩余写入中止且已写条目被彻底清除', () async {
      final firstWriteEntered = Completer<void>();
      final releaseFirstWrite = Completer<void>();
      final backend = _FakeSecureCookieBackend(
        onWrite: (key) async {
          if (!firstWriteEntered.isCompleted) {
            firstWriteEntered.complete();
            await releaseFirstWrite.future;
          }
        },
      );
      final storage = SecureCookieStorage(
        backend: backend,
        writeDebounce: const Duration(milliseconds: 500),
      );
      final store = PortalCookieStore(storage: storage);
      final jar = store.openJar();
      final authUri = Uri.https('auth.test', '/');
      final jwxtUri = Uri.https('jwxt.test', '/');

      await jar.saveFromResponse(authUri, [
        Cookie('CASTGC', 'old')..path = '/',
      ]);
      await jar.saveFromResponse(jwxtUri, [
        Cookie('JSESSIONID', 'old-jwxt')..path = '/',
      ]);

      // 手动启动冲刷并卡在第一条底层写入上。
      final flushing = storage.flushPending();
      await firstWriteEntered.future;

      // 落盘中途用户解绑：先作废账号代次与写盘代次，再排入 deleteAll。
      store.invalidateAccount();
      final deleting = store.deleteAll();

      releaseFirstWrite.complete();
      await Future.wait([flushing, deleting]);

      // 快照包含 .index / auth.test / jwxt.test 三条，但因 epoch 变化，第一条完成后立即中止剩余写入，
      // 紧随其后的 deleteAll 把第一条写入的键也清干净。
      expect(backend.writeCalls.length, 1);
      expect(
        backend.values.keys.where((k) => k.startsWith('portal_cookie_')),
        isEmpty,
      );
      final restarted = PortalCookieStore(
        storage: SecureCookieStorage(backend: backend),
      ).openJar();
      expect(await restarted.loadForRequest(authUri), isEmpty);
      expect(await restarted.loadForRequest(jwxtUri), isEmpty);
    });

    test('clearHost 立即同步落盘且迟到响应受代次、域修订与刷新归属保护', () async {
      final backend = _FakeSecureCookieBackend();
      final storage = SecureCookieStorage(
        backend: backend,
        writeDebounce: const Duration(seconds: 30),
      );
      final store = PortalCookieStore(storage: storage);
      final jar = store.openJar();
      final jwxt = Uri.https('jwxt.test', '/');
      final auth = Uri.https('auth.test', '/');

      await jar.saveFromResponse(auth, [Cookie('CASTGC', 'keep')..path = '/']);
      await jar.saveFromResponse(jwxt, [
        Cookie('JSESSIONID', 'old')..path = '/',
      ]);
      final staleGen = store.generation;
      final staleRev = store.hostRevision(jwxt.host);

      await store.clearHost(jwxt);
      expect(storage.hasPendingFlush, isFalse);
      expect(backend.values.containsKey('portal_cookie_${jwxt.host}'), isFalse);

      // 1) 旧域修订的迟到响应被拦截，既不入内存也不触发脏写。
      await store.saveForRevision(
        jwxt,
        [Cookie('JSESSIONID', 'late-rev')..path = '/'],
        generation: staleGen,
        hostRevision: staleRev,
      );
      expect(await jar.loadForRequest(jwxt), isEmpty);
      expect(storage.hasPendingFlush, isFalse);

      // 2) 非刷新 owner 的响应在刷新窗口内被拦截。
      await store.runRefreshing([jwxt.host], () async {
        await store.saveForRevision(
          jwxt,
          [Cookie('JSESSIONID', 'intruder')..path = '/'],
          generation: store.generation,
          hostRevision: store.hostRevision(jwxt.host),
          refreshOwner: Object(),
        );
      });
      expect(await jar.loadForRequest(jwxt), isEmpty);

      // 3) 账号解绑后旧代次响应抛出 PortalLoginError 且不落盘。
      store.invalidateAccount();
      await expectLater(
        store.saveForRevision(
          auth,
          [Cookie('CASTGC', 'late-gen')..path = '/'],
          generation: staleGen,
          hostRevision: 0,
        ),
        throwsA(isA<PortalLoginError>()),
      );
      expect(storage.hasPendingFlush, isFalse);

      // 重启验证 clearHost 保留了 auth.test 且清除了 jwxt.test。
      final restarted = PortalCookieStore(
        storage: SecureCookieStorage(backend: backend),
      ).openJar();
      expect(await _cookies(restarted, auth), {'CASTGC': 'keep'});
      expect(await restarted.loadForRequest(jwxt), isEmpty);
    });

    test('关键业务会话建立完成后立即同步落盘，不依赖防抖定时器', () async {
      final backend = _FakeSecureCookieBackend();
      final storage = SecureCookieStorage(
        backend: backend,
        writeDebounce: const Duration(seconds: 30),
      );
      final store = PortalCookieStore(storage: storage);
      final serviceUri = Uri.https('jwxt.test', '/landing');
      final dio = Dio()
        ..httpClientAdapter = _CookieAdapter(
          (_) => ResponseBody.fromString(
            'ok',
            200,
            headers: {
              HttpHeaders.setCookieHeader: ['JSESSIONID=fresh-session; Path=/'],
            },
          ),
        );
      addTearDown(() => dio.close(force: true));
      final transport = CampusTransport.authenticated(
        dio: dio,
        cookieStore: store,
      );
      final executor = SessionExecutor(
        transport: transport,
        cookieStore: store,
        authenticate: (service, {forceFreshWebAuthn = false}) async =>
            CasAuthenticationResult(landingUri: serviceUri),
      );
      final spec = _FlushTestSpec(serviceUri.toString());

      await executor.ensureSession(spec);
      // 无需等待 30 秒防抖窗口，也不手动调 flush：新会话已经立即落盘。
      expect(storage.hasPendingFlush, isFalse);
      final restarted = PortalCookieStore(
        storage: SecureCookieStorage(backend: backend),
      ).openJar();
      expect(await _cookies(restarted, serviceUri), {
        'JSESSIONID': 'fresh-session',
      });
    });

    test('底层存储读写与删除失败时静默降级为内存会话，不中断业务', () async {
      final failing = _FailingSecureCookieBackend();
      final storage = SecureCookieStorage(
        backend: failing,
        writeDebounce: const Duration(milliseconds: 20),
      );
      final store = PortalCookieStore(storage: storage);
      final jar = store.openJar();
      final uri = Uri.https('fallback.test', '/');

      expect(await jar.loadForRequest(uri), isEmpty);
      await jar.saveFromResponse(uri, [Cookie('SID', 'mem-only')..path = '/']);
      expect(await _cookies(jar, uri), {'SID': 'mem-only'});
      await store.flushPending();
      await store.clearAll();
      expect(await store.openJar().loadForRequest(uri), isEmpty);
    });

    test('冷启动读取 .index 途中触发解绑与 deleteAll，旧 host 键仍被彻底删除', () async {
      final indexReadEntered = Completer<void>();
      final releaseIndexRead = Completer<void>();
      final backend = _FakeSecureCookieBackend(
        onRead: (key) async {
          if (key == 'portal_cookie_.index' && !indexReadEntered.isCompleted) {
            indexReadEntered.complete();
            await releaseIndexRead.future;
          }
        },
      );
      final jwxt = Uri.https('jwxt.test', '/app');
      backend.values['nuist_portal_passkey'] = '{"secret":"keep-untouched"}';
      backend.values['portal_cookie_.index'] = jsonEncode([jwxt.host]);
      backend.values['portal_cookie_${jwxt.host}'] = jsonEncode({
        '/': {
          'JSESSIONID': SerializableCookie(
            Cookie('JSESSIONID', 'stale-cold')..path = '/',
          ).toJson(),
        },
      });

      final storage = SecureCookieStorage(backend: backend);
      final store = PortalCookieStore(storage: storage);
      final jar = store.openJar();

      final pendingLoad = jar.loadForRequest(jwxt);
      await indexReadEntered.future;

      store.invalidateAccount();
      final deleting = store.deleteAll();
      releaseIndexRead.complete();

      await expectLater(pendingLoad, throwsA(isA<PortalLoginError>()));
      await deleting;

      expect(
        backend.values.keys.where((k) => k.startsWith('portal_cookie_')),
        isEmpty,
      );
      expect(
        backend.values['nuist_portal_passkey'],
        '{"secret":"keep-untouched"}',
      );
    });

    test('delete 底层临时失败时保留已知键，后续 deleteAll 仍清理该孤儿键', () async {
      var failOnce = true;
      final backend = _FakeSecureCookieBackend(
        onDelete: (key) async {
          if (key == 'portal_cookie_orphan.test' && failOnce) {
            failOnce = false;
            throw StateError('transient keystore delete error');
          }
        },
      );
      backend.values['nuist_portal_passkey'] = '{"secret":"keep-untouched"}';

      final storage = SecureCookieStorage(
        backend: backend,
        writeDebounce: Duration.zero,
      );
      await storage.write('orphan.test', '{"v":1}');
      await storage.write('normal.test', '{"v":2}');
      await storage.flushPending();
      expect(backend.values.containsKey('portal_cookie_orphan.test'), isTrue);
      expect(backend.values.containsKey('portal_cookie_normal.test'), isTrue);

      // 底层删除 orphan.test 临时失败：内存已置空，但仍保留在 _knownKeys 中等待兜底清理。
      await storage.delete('orphan.test');
      expect(await storage.read('orphan.test'), isNull);
      expect(backend.values.containsKey('portal_cookie_orphan.test'), isTrue);

      // normal.test 删除成功：底层与 _knownKeys 均移除。
      await storage.delete('normal.test');
      expect(backend.values.containsKey('portal_cookie_normal.test'), isFalse);

      backend.deleteCalls.clear();
      await storage.deleteAll(const []);

      expect(backend.values.containsKey('portal_cookie_orphan.test'), isFalse);
      expect(backend.deleteCalls, contains('portal_cookie_orphan.test'));
      expect(backend.deleteCalls, isNot(contains('portal_cookie_normal.test')));
      expect(
        backend.values['nuist_portal_passkey'],
        '{"secret":"keep-untouched"}',
      );
    });
  });
}

class _FakeSecureCookieBackend implements SecureCookieBackend {
  _FakeSecureCookieBackend({this.onRead, this.onWrite, this.onDelete});

  final values = <String, String>{};
  final readCalls = <String>[];
  final writeCalls = <String>[];
  final deleteCalls = <String>[];
  final Future<void> Function(String key)? onRead;
  final Future<void> Function(String key)? onWrite;
  final Future<void> Function(String key)? onDelete;

  @override
  Future<String?> read(String key) async {
    readCalls.add(key);
    if (onRead != null) await onRead!(key);
    return values[key];
  }

  @override
  Future<void> write(String key, String value) async {
    writeCalls.add(key);
    if (onWrite != null) await onWrite!(key);
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    deleteCalls.add(key);
    if (onDelete != null) await onDelete!(key);
    values.remove(key);
  }
}

class _FailingSecureCookieBackend implements SecureCookieBackend {
  @override
  Future<String?> read(String key) async =>
      throw StateError('simulated keystore read error');

  @override
  Future<void> write(String key, String value) async =>
      throw StateError('simulated keystore write error');

  @override
  Future<void> delete(String key) async =>
      throw StateError('simulated keystore delete error');
}

class _FlushTestSpec extends ServiceAuthSpec<void> {
  const _FlushTestSpec(this.casServiceUrl);

  @override
  final String casServiceUrl;

  @override
  String get id => 'flush_test';

  @override
  List<String> get cookieHosts => [Uri.parse(casServiceUrl).host];

  @override
  Future<void> establish(CampusTransport transport, Uri casLandingUri) async {
    await transport.get(casLandingUri);
  }
}
