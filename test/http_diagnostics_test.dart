import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:nuist_sta_app/core/config/campus_config.dart';
import 'package:nuist_sta_app/core/debug/debug_environment.dart';
import 'package:nuist_sta_app/core/debug/debug_server_client.dart';
import 'package:nuist_sta_app/core/logging/app_log.dart';
import 'package:nuist_sta_app/core/logging/diagnostic_error.dart';
import 'package:nuist_sta_app/core/logging/diagnostic_redactor.dart';
import 'package:nuist_sta_app/core/logging/diagnostic_worker.dart';
import 'package:nuist_sta_app/core/logging/http_diagnostics.dart';
import 'package:nuist_sta_app/core/network/direct_dio.dart';
import 'package:nuist_sta_app/core/network/vpn_native.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final records = <Map<String, Object?>>[];
  setUp(() async {
    diagnosticMaxPerBodyBufferBytesForTesting = null;
    diagnosticMaxGlobalBufferBytesForTesting = null;
    diagnosticBeforePersistForTesting = null;
    await AppLog.resetForTesting();
    records.clear();
    AppLog.recordListenerForTesting = records.add;
  });
  tearDown(() async {
    diagnosticMaxPerBodyBufferBytesForTesting = null;
    diagnosticMaxGlobalBufferBytesForTesting = null;
    diagnosticBeforePersistForTesting = null;
    await AppLog.resetForTesting();
  });

  Map<String, Object?> exchange() =>
      (records.singleWhere(
                (record) =>
                    record['event'].toString().startsWith('http.exchange'),
              )['attrs']
              as Map)['details']
          as Map<String, Object?>;

  Map<String, Object?> failedOperation(String event) =>
      records.singleWhere((record) => record['event'] == '$event.failed');

  List<Object?> evidenceOf(Map<String, Object?> record) =>
      ((record['attrs'] as Map)['details'] as Map)['evidence'] as List<Object?>;

  test('模拟 PU 503 保留 Dio 状态异常和单条失败日志', () async {
    final adapter = _Adapter((options, _) async {
      expect(options.headers.containsKey('Authorization'), isFalse);
      expect(options.uri.host, 'debug.test');
      return ResponseBody.fromString('服务暂不可用', 503);
    });
    DebugEnvironment.configureForTesting(
      const DebugSettings(mode: DebugMode.server),
      client: DebugServerClient.forTesting(adapter),
    );
    addTearDown(DebugEnvironment.resetForTesting);
    final dio = createPuDio();
    addTearDown(() => dio.close(force: true));
    final request = dio.get(
      'https://apis.pocketuni.net/apis/credit/index',
      options: Options(headers: {'Authorization': 'Bearer synthetic-secret'}),
    );
    await expectLater(
      request,
      throwsA(
        isA<DioException>().having(
          (e) => e.type,
          'type',
          DioExceptionType.badResponse,
        ),
      ),
    );
    expect(exchange()['service'], 'pu');
    expect(exchange()['status_code'], 503);
    expect(records.map((r) => r['event']), contains('http.exchange_failed'));
  });

  test('HTTP 成功后业务解析失败，失败记录直接携带完整响应且不改变实际交流', () async {
    const requestBody =
        '{"password":"synthetic-request-secret","mode":"diagnostic-case"}';
    const responseBody =
        '{"token":"synthetic-response-secret","message":"完整原始响应尾部证据"}';
    String? sent;
    String? received;
    final dio = Dio(BaseOptions(responseType: ResponseType.plain));
    dio.httpClientAdapter = _Adapter((_, stream) async {
      sent = utf8.decode(await stream!.expand((chunk) => chunk).toList());
      return ResponseBody.fromString(
        responseBody,
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    });
    installHttpDiagnostics(dio);
    addTearDown(() => dio.close(force: true));
    await expectLater(
      AppLog.logger('test.business')
          .operation<void>('business.parse', () async {
            final response = await dio.post<String>(
              'https://service.example/business',
              data: requestBody,
              options: Options(contentType: Headers.jsonContentType),
            );
            received = response.data;
            throw const DiagnosticException(
              '业务响应缺少目标列表',
              code: 'response_rows_missing',
            );
          }),
      throwsA(isA<DiagnosticException>()),
    );
    expect(sent, requestBody);
    expect(received, responseBody);
    final failed = failedOperation('business.parse');
    final evidence = jsonEncode(evidenceOf(failed));
    expect(evidence, contains('完整原始响应尾部证据'));
    expect(evidence, contains('diagnostic-case'));
    expect(evidence, isNot(contains('synthetic-request-secret')));
    expect(evidence, isNot(contains('synthetic-response-secret')));
    expect(AppLog.formatDetails(failed), contains('完整原始响应尾部证据'));
  });

  test('同一客户端的并发业务根操作不会互相收集响应正文', () async {
    final entered = Completer<void>();
    final gates = {'alpha': Completer<void>(), 'beta': Completer<void>()};
    var requests = 0;
    final dio = Dio(BaseOptions(responseType: ResponseType.plain));
    dio.httpClientAdapter = _Adapter((options, _) async {
      final operation = options.uri.pathSegments.last;
      if (++requests == 2) entered.complete();
      await gates[operation]!.future;
      return ResponseBody.fromString('raw_body_marker_$operation', 200);
    });
    installHttpDiagnostics(dio);
    addTearDown(() => dio.close(force: true));
    Future<void> query(String name) =>
        AppLog.logger('test.concurrent').operation<void>(name, () async {
          await dio.get<String>('https://service.example/$name');
          throw const DiagnosticException(
            '业务数据不可用',
            code: 'response_schema_mismatch',
          );
        });
    final alpha = expectLater(
      query('alpha'),
      throwsA(isA<DiagnosticException>()),
    );
    final beta = expectLater(
      query('beta'),
      throwsA(isA<DiagnosticException>()),
    );
    await entered.future;
    gates['beta']!.complete();
    gates['alpha']!.complete();
    await Future.wait([alpha, beta]);
    final alphaRecord = failedOperation('alpha');
    final betaRecord = failedOperation('beta');
    expect(alphaRecord['trace_id'], isNot(betaRecord['trace_id']));
    final alphaEvidence = jsonEncode(evidenceOf(alphaRecord));
    final betaEvidence = jsonEncode(evidenceOf(betaRecord));
    expect(alphaEvidence, contains('raw_body_marker_alpha'));
    expect(alphaEvidence, isNot(contains('raw_body_marker_beta')));
    expect(betaEvidence, contains('raw_body_marker_beta'));
    expect(betaEvidence, isNot(contains('raw_body_marker_alpha')));
  });

  test('兄弟操作证据隔离，父操作汇总原始交流时不重复嵌套失败详情', () async {
    final dio = Dio(BaseOptions(responseType: ResponseType.plain));
    dio.httpClientAdapter = _Adapter(
      (options, _) async => ResponseBody.fromString(
        'raw_sibling_marker_${options.uri.pathSegments.last}',
        200,
      ),
    );
    installHttpDiagnostics(dio);
    addTearDown(() => dio.close(force: true));
    final log = AppLog.logger('test.tree');
    await expectLater(
      log.operation<void>('parent', () async {
        await Future.wait([
          for (final name in ['left', 'right'])
            log
                .operation<void>('child.$name', () async {
                  await dio.get<String>('https://service.example/$name');
                  throw const DiagnosticException(
                    '子操作失败',
                    code: 'response_schema_mismatch',
                  );
                })
                .catchError((_) {}),
        ]);
        throw const DiagnosticException(
          '汇总操作失败',
          code: 'child_operation_failed',
        );
      }),
      throwsA(isA<DiagnosticException>()),
    );
    final left = jsonEncode(evidenceOf(failedOperation('child.left')));
    final right = jsonEncode(evidenceOf(failedOperation('child.right')));
    expect(left, contains('raw_sibling_marker_left'));
    expect(left, isNot(contains('raw_sibling_marker_right')));
    expect(right, contains('raw_sibling_marker_right'));
    expect(right, isNot(contains('raw_sibling_marker_left')));
    final parent = jsonEncode(evidenceOf(failedOperation('parent')));
    expect('raw_sibling_marker_left'.allMatches(parent), hasLength(1));
    expect('raw_sibling_marker_right'.allMatches(parent), hasLength(1));
  });

  test('共享登录消费者（独立 Trace 与同父 Trace 兄弟）只附登录证据，不混入对方业务正文', () async {
    Future<void> verify({required bool sameParent}) async {
      records.clear();
      final loginRegistered = Completer<void>();
      final finishLogin = Completer<void>();
      late Future<void> sharedLogin;
      Map<String, Object?>? loginEvidence;
      final dio = Dio(BaseOptions(responseType: ResponseType.plain));
      dio.httpClientAdapter = _Adapter((options, _) async {
        final endpoint = options.uri.pathSegments.last;
        if (endpoint == 'login') await finishLogin.future;
        return ResponseBody.fromString('shared_marker_$endpoint', 200);
      });
      installHttpDiagnostics(dio);
      addTearDown(() => dio.close(force: true));

      Future<void> run() async {
        final log = AppLog.logger('test.shared');
        final owner = log.operation<void>('owner', () async {
          await dio.get<String>('https://service.example/owner_private');
          sharedLogin = log.operation<void>('shared.login', () async {
            final response = await dio.get<String>(
              'https://service.example/login',
            );
            loginEvidence = httpDiagnosticEvidence(response.requestOptions);
            throw const DiagnosticException(
              '共享认证响应无效',
              code: 'login_response_invalid',
            );
          });
          loginRegistered.complete();
          await sharedLogin;
        });
        final ownerFailure = expectLater(
          owner,
          throwsA(isA<DiagnosticException>()),
        );
        await loginRegistered.future;
        final waiter = log.operation<void>('waiter', () async {
          if (sameParent) {
            await dio.get<String>('https://service.example/waiter_private');
          }
          try {
            await sharedLogin;
          } finally {
            if (loginEvidence case final evidence?) {
              AppLog.addEvidence('shared.login', evidence);
            }
          }
        });
        final waiterFailure = expectLater(
          waiter,
          throwsA(isA<DiagnosticException>()),
        );
        finishLogin.complete();
        await Future.wait([ownerFailure, waiterFailure]);
      }

      if (sameParent) {
        await AppLog.logger('test.shared')
            .operation<void>('shared.parent', run);
      } else {
        await run();
      }

      final ownerRecord = failedOperation('owner');
      final waiterRecord = failedOperation('waiter');
      if (sameParent) {
        expect(ownerRecord['trace_id'], waiterRecord['trace_id']);
        expect(ownerRecord['span_id'], isNot(waiterRecord['span_id']));
      } else {
        expect(ownerRecord['trace_id'], isNot(waiterRecord['trace_id']));
      }
      final ownerEvidence = jsonEncode(evidenceOf(ownerRecord));
      final waiterEvidence = jsonEncode(evidenceOf(waiterRecord));
      expect(ownerEvidence, contains('shared_marker_owner_private'));
      expect('shared_marker_login'.allMatches(ownerEvidence), hasLength(1));
      expect('shared_marker_login'.allMatches(waiterEvidence), hasLength(1));
      expect(waiterEvidence, isNot(contains('shared_marker_owner_private')));
      if (sameParent) {
        expect(ownerEvidence, isNot(contains('shared_marker_waiter_private')));
        expect(waiterEvidence, contains('shared_marker_waiter_private'));
      }
    }

    await verify(sameParent: false);
    await verify(sameParent: true);
  });

  test('业务重试后的失败详情同时保留各次原始响应', () async {
    var attempt = 0;
    final dio = Dio(BaseOptions(responseType: ResponseType.plain));
    dio.httpClientAdapter = _Adapter(
      (_, _) async =>
          ResponseBody.fromString('raw_attempt_marker_${++attempt}', 200),
    );
    installHttpDiagnostics(dio);
    addTearDown(() => dio.close(force: true));
    await expectLater(
      AppLog.logger('test.retry').operation<void>('retry', () async {
        await dio.get<String>('https://service.example/query');
        await dio.get<String>('https://service.example/query');
        throw const DiagnosticException(
          '重试后仍然缺少数据',
          code: 'response_rows_missing',
        );
      }),
      throwsA(isA<DiagnosticException>()),
    );
    final evidence = jsonEncode(evidenceOf(failedOperation('retry')));
    expect('raw_attempt_marker_1'.allMatches(evidence), hasLength(1));
    expect('raw_attempt_marker_2'.allMatches(evidence), hasLength(1));
  });

  test('未发请求的输入证据同步脱敏并保存调用时快照', () async {
    final input = <String, Object?>{
      'token': 'synthetic-input-secret',
      'payload': 'original_input_marker',
    };
    await expectLater(
      AppLog.logger('test.input').operation<void>('input.parse', () async {
        AppLog.addEvidence('file.input', input);
        expect(input['token'], 'synthetic-input-secret');
        input['payload'] = 'mutated_after_recording';
        throw const FormatException('本地输入格式错误');
      }),
      throwsA(isA<FormatException>()),
    );
    final evidence = jsonEncode(evidenceOf(failedOperation('input.parse')));
    expect(evidence, contains('original_input_marker'));
    expect(evidence, isNot(contains('mutated_after_recording')));
    expect(evidence, isNot(contains('synthetic-input-secret')));
    expect(
      records.where(
        (record) => record['event'].toString().startsWith('http.exchange'),
      ),
      isEmpty,
    );
  });

  test('JSON 解码失败仍保留完整的解析前正文与原始错误', () async {
    final dio = Dio(BaseOptions(responseType: ResponseType.json));
    dio.httpClientAdapter = _Adapter(
      (_, _) async => ResponseBody.fromString(
        '{"token":"synthetic-secret","data": [broken response tail',
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      ),
    );
    installHttpDiagnostics(dio);
    addTearDown(() => dio.close(force: true));
    await expectLater(
      dio.get('https://service.example/balance'),
      throwsA(isA<DioException>()),
    );
    final detail = exchange();
    expect((detail['response'] as Map)['complete'], isTrue);
    expect(
      (detail['response'] as Map)['body'],
      contains('broken response tail'),
    );
    expect(jsonEncode(records), isNot(contains('synthetic-secret')));
    final failure = records.singleWhere(
      (record) => record['event'] == 'http.exchange_failed',
    );
    expect((failure['attrs'] as Map)['status_code'], 200);
    expect((failure['attrs'] as Map)['error_chain'], isNotEmpty);
  });

  test('VPN 原生原因码和系统码保留，故障上下文不覆盖请求原文', () {
    final native = VpnNativeException.fromResponse({
      'error': 'TLS peer rejected certificate',
      'diagnostic': {
        'code': 'native_start_failed',
        'stage': 'TLS',
        'native_kind': 'Other',
        'os_code': 42,
        'causes': ['CERTIFICATE_VERIFY_FAILED'],
      },
    }, method: 'start');
    AppLog.recordHttpExchange('test.vpn', {
      'request': {
        'url': 'https://service.example/path',
        'logical_body': 'mode=query',
      },
    }, error: native);
    final attrs = records.single['attrs'] as Map;
    expect(attrs['reason_code'], 'native_start_failed');
    expect(attrs['error_kind'], 'tls_handshake');
    expect(attrs['os_code'], 42);
    expect((attrs['details'] as Map)['request']['logical_body'], 'mode=query');
    expect(
      jsonEncode(attrs['error_chain']),
      contains('CERTIFICATE_VERIFY_FAILED'),
    );
  });

  test('TLS 在发送正文前失败仍保留请求输入和底层原因', () async {
    final dio = Dio();
    dio.httpClientAdapter = _Adapter(
      (_, _) async => throw HandshakeException('CERTIFICATE_VERIFY_FAILED'),
    );
    installHttpDiagnostics(dio);
    addTearDown(() => dio.close(force: true));
    await expectLater(
      dio.post(
        'https://service.example/balance',
        data: {'token': 'synthetic-secret', 'action': 'balance'},
      ),
      throwsA(isA<DioException>()),
    );
    final request = exchange()['request'] as Map;
    expect(request['complete'], isFalse);
    expect((request['logical_body'] as Map)['action'], 'balance');
    expect(jsonEncode(records), isNot(contains('synthetic-secret')));
    expect(jsonEncode(records), contains('CERTIFICATE_VERIFY_FAILED'));
  });

  test('完整堆栈保留帧与位置，仅遮蔽其中的认证参数', () {
    AppLog.logger('test.stack').warning(
      'failed',
      error: StateError('可定位的原始错误'),
      stackTrace: StackTrace.fromString(
        '#0 connect (https://service.example/path?ticket=synthetic-ticket:1:2)\n#1 main (package:nuist_sta_app/main.dart:9:2)',
      ),
    );
    final stack = (records.single['attrs'] as Map)['stack_trace'] as String;
    expect(stack, contains('#1 main (package:nuist_sta_app/main.dart:9:2)'));
    expect(stack, isNot(contains('synthetic-ticket')));
    expect(AppLog.formatDetails(records.single), contains('可定位的原始错误'));
  });

  test('共享登录详情关联生产者且不混入其他启动会话', () {
    final related = AppLog.relatedTraceIds([
      {
        'session_id': 'session-a',
        'trace_id': 'consumer',
        'attrs': {'shared_login_id': 7},
      },
      {
        'session_id': 'session-a',
        'trace_id': 'producer',
        'attrs': {'login_id': 7},
      },
      {
        'session_id': 'session-b',
        'trace_id': 'unrelated',
        'attrs': {'login_id': 7},
      },
    ], 'consumer');
    expect(related, {'consumer', 'producer'});
  });

  test('后台原生诊断先持久化再确认，保留原发生时间并再次脱敏', () async {
    final temp = await Directory.systemTemp.createTemp(
      'native_diagnostics_test_',
    );
    const channel = MethodChannel('nuist/diagnostic_logging');
    final at = DateTime.now().toUtc().subtract(const Duration(minutes: 3));
    final milliseconds = at.millisecondsSinceEpoch;
    final acknowledgements = <Object?>[];
    addTearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      await AppLog.resetForTesting();
      await temp.delete(recursive: true);
    });
    await AppLog.initialize(directory: temp);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'readNativeDiagnostics') {
            return [
              {
                'id': 'native-event-a',
                'ts': milliseconds,
                'event': 'background.failed',
                'details': {
                  'stage': 'notification.deliver',
                  'reason_code': 'permission_denied',
                  'native_message': 'Permission denied token=synthetic-secret',
                },
              },
              {
                'id': 'native-icon-event',
                'ts': milliseconds,
                'scope': 'app_icon.native_background',
                'event': 'background.degraded',
                'details': {
                  'stage': 'app_icon.pin_confirmation',
                  'reason_code': 'confirmed_dynamic_cleanup_failed',
                  'native_message': 'Synthetic shortcut cleanup failure',
                },
              },
            ];
          }
          if (call.method == 'acknowledgeNativeDiagnostics') {
            expect(
              (await AppLog.snapshot()).content,
              contains('native-event-a'),
            );
            acknowledgements.add(call.arguments);
          }
          return null;
        });
    await AppLog.collectNativeDiagnosticsForTesting();
    expect(acknowledgements, [
      {
        'ids': ['native-event-a', 'native-icon-event'],
      },
    ]);
    final imported = records.singleWhere(
      (record) => record['scope'] == 'timetable.native_background',
    );
    expect(
      imported['ts'],
      DateTime.fromMillisecondsSinceEpoch(
        milliseconds,
        isUtc: true,
      ).toIso8601String(),
    );
    expect(jsonEncode(imported), contains('Permission denied'));
    expect(jsonEncode(imported), isNot(contains('synthetic-secret')));
    final iconEvent = records.singleWhere(
      (record) => record['scope'] == 'app_icon.native_background',
    );
    expect(iconEvent['event'], 'background.degraded');
    expect(jsonEncode(iconEvent), contains('confirmed_dynamic_cleanup_failed'));
  });

  test('后台诊断写盘失败时保留原生队列，不提前确认删除', () async {
    final temp = await Directory.systemTemp.createTemp(
      'native_diagnostics_failure_test_',
    );
    const channel = MethodChannel('nuist/diagnostic_logging');
    var acknowledged = false;
    addTearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      await AppLog.resetForTesting();
      await temp.delete(recursive: true);
    });
    await AppLog.initialize(directory: temp);
    await AppLog.snapshot();
    final logs = Directory('${temp.path}/nuist_sta_app/logs');
    await logs.delete(recursive: true);
    await File(logs.path).writeAsString('synthetic occupied path');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'readNativeDiagnostics') {
            return [
              {
                'id': 'native-event-b',
                'ts': DateTime.now().millisecondsSinceEpoch,
                'event': 'background.failed',
                'details': {'reason_code': 'permission_denied'},
              },
            ];
          }
          if (call.method == 'acknowledgeNativeDiagnostics') {
            acknowledged = true;
          }
          return null;
        });
    await AppLog.collectNativeDiagnosticsForTesting();
    expect(acknowledged, isFalse);
    expect(AppLog.storageAvailable.value, isFalse);
  });

  test('旁路采集不改变请求和响应，分片中的凭据在完整正文中脱敏', () async {
    String? sent;
    final dio = Dio(BaseOptions(responseType: ResponseType.plain));
    dio.httpClientAdapter = _Adapter((_, stream) async {
      sent = utf8.decode(await stream!.expand((part) => part).toList());
      return ResponseBody(
        Stream.fromIterable([
          Uint8List.fromList(utf8.encode('{"token":"synthetic-')),
          Uint8List.fromList(utf8.encode('secret","message":"原始错误详情"}')),
        ]),
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    });
    installHttpDiagnostics(dio);
    installHttpDiagnostics(dio);
    addTearDown(() => dio.close(force: true));
    final result = await AppLog.logger('test.operation').operation(
      'query',
      () => dio.post(
        'https://service.example/query?ticket=synthetic-ticket&mode=full',
        data: '{"password":"synthetic-password","mode":"full"}',
        options: Options(
          contentType: Headers.jsonContentType,
          headers: {'Authorization': 'Bearer synthetic-auth'},
        ),
      ),
    );
    expect(sent, contains('synthetic-password'));
    expect(result.data, contains('synthetic-secret'));
    final detail = exchange();
    expect((detail['response'] as Map)['body'], contains('原始错误详情'));
    expect((detail['request'] as Map)['url'], contains('mode=full'));
    expect(
      jsonEncode(records),
      isNot(contains(RegExp(r'synthetic-(?:secret|password|auth|ticket)'))),
    );
    final root = records.singleWhere(
      (record) => record['event'] == 'query.completed',
    );
    final request = records.singleWhere(
      (record) => record['event'] == 'http.exchange',
    );
    expect(request['trace_id'], root['trace_id']);
    expect(request['parent_span_id'], root['span_id']);
  });

  test('TLS 最底层错误、系统码与原始堆栈在包装后可查看', () {
    final original = StackTrace.fromString(
      '#0 SecureSocket.secure (dart:io/secure_socket.dart:1:1)',
    );
    final cause = HandshakeException(
      'CERTIFICATE_VERIFY_FAILED: unable to get local issuer certificate',
    );
    AppLog.logger('test.tls').warning(
      'request.failed',
      error: DiagnosticException(
        '门户请求失败',
        code: 'tls_failed',
        stage: 'tls.handshake',
        cause: cause,
        causeStackTrace: original,
      ),
    );
    final attrs = records.single['attrs'] as Map;
    expect(attrs['error_kind'], 'tls_handshake');
    final chain = attrs['error_chain'] as List;
    expect(
      chain.last['message'],
      contains('unable to get local issuer certificate'),
    );
    expect(chain.last['stack_trace'], original.toString());
    expect(
      AppLog.formatDetails(records.single),
      contains('CERTIFICATE_VERIFY_FAILED'),
    );
  });

  test('大响应后台脱敏后才交付业务，解析失败仍包含完整证据', () async {
    final directory = await Directory.systemTemp.createTemp('http-spool-test-');
    addTearDown(() async {
      await AppLog.resetForTesting();
      await directory.delete(recursive: true);
    });
    await AppLog.initialize(directory: directory);
    final body = jsonEncode({
      'rows': List.generate(
        1200,
        (i) => {
          'id': i,
          'message': '完整非敏感正文',
          'token': 'synthetic-large-secret',
        },
      ),
      'tail': '后台处理末尾标记',
    });
    final dio = Dio(BaseOptions(responseType: ResponseType.plain));
    dio.httpClientAdapter = _Adapter(
      (_, _) async => ResponseBody.fromString(
        body,
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      ),
    );
    installHttpDiagnostics(dio);
    addTearDown(() => dio.close(force: true));
    await expectLater(
      AppLog.logger('test.large').operation<void>('parse', () async {
        final response = await dio.get<String>('https://service.example/large');
        expect(response.data, body);
        final evidence = httpDiagnosticEvidence(response.requestOptions);
        expect(
          (evidence!['exchange'] as Map)['response']['body_attachment'],
          isTrue,
        );
        final full = await AppLog.readRecord(
          evidence['record_ref'] as Map<String, Object?>,
        );
        expect(
          records.where((r) => r['event'] == 'capture.attachment_failed'),
          isEmpty,
          reason: jsonEncode(
            records
                .where((r) => r['event'] == 'attachment.write_failed')
                .toList(),
          ),
        );
        expect(jsonEncode(full), contains('后台处理末尾标记'));
        expect(jsonEncode(evidence), isNot(contains('synthetic-large-secret')));
        throw const DiagnosticException('合成解析失败', code: 'schema_changed');
      }),
      throwsA(isA<DiagnosticException>()),
    );
    final failed = failedOperation('parse');
    expect(jsonEncode(evidenceOf(failed)), contains('body_attachment'));
    expect(
      jsonEncode(evidenceOf(failed)),
      isNot(contains('synthetic-large-secret')),
    );
  });

  test('图书馆的大借阅响应不进入诊断附件且完整交付给业务', () async {
    final body = jsonEncode({
      'items': ['synthetic-library-loan' * 4000],
    });
    final dio = Dio(BaseOptions(responseType: ResponseType.plain))
      ..httpClientAdapter = _Adapter(
        (_, _) async => ResponseBody.fromString(body, 200),
      );
    installHttpDiagnostics(dio);
    addTearDown(() => dio.close(force: true));

    final response = await dio.getUri<String>(
      Uri.https(CampusHosts.library, '/meta-local/opac/users/loans'),
    );
    await waitForPendingHttpDiagnostics();
    expect(response.data, body);
    expect(diagnosticCurrentGlobalBufferBytesForTesting, 0);
    final logged = exchange()['response'] as Map;
    expect(logged['body'], DiagnosticRedactor.personal);
    expect(logged['captured_bytes'], utf8.encode(body).length);
    expect(logged['complete'], isTrue);
    expect(logged, isNot(contains('body_attachment')));
    expect(jsonEncode(records), isNot(contains('synthetic-library-loan')));
  });

  test('大流式响应读完后立即失败也保留完整后台诊断', () async {
    final directory = await Directory.systemTemp.createTemp('http-spool-test-');
    addTearDown(() async {
      await AppLog.resetForTesting();
      await directory.delete(recursive: true);
    });
    await AppLog.initialize(directory: directory);
    final body = '${'合成诊断正文' * 6000}流式末尾标记';
    final dio = Dio(BaseOptions(responseType: ResponseType.stream));
    dio.httpClientAdapter = _Adapter(
      (_, _) async => ResponseBody.fromString(body, 200),
    );
    installHttpDiagnostics(dio);
    addTearDown(() => dio.close(force: true));
    await expectLater(
      AppLog.logger('test.stream').operation<void>('stream_parse', () async {
        final response = await dio.get<ResponseBody>(
          'https://service.example/stream',
        );
        await response.data!.stream.drain<void>();
        final evidence = httpDiagnosticEvidence(response.requestOptions)!;
        final full = await AppLog.readRecord(
          evidence['record_ref'] as Map<String, Object?>,
        );
        expect(jsonEncode(full), contains('流式末尾标记'));
        throw const DiagnosticException('合成解析失败', code: 'schema_changed');
      }),
      throwsA(isA<DiagnosticException>()),
    );
    expect(
      jsonEncode(evidenceOf(failedOperation('stream_parse'))),
      contains('body_attachment'),
    );
  });

  test('大响应报错后源流立即关闭，后台诊断不产生关闭后写入异常', () async {
    final directory = await Directory.systemTemp.createTemp('http-spool-test-');
    addTearDown(() async {
      await AppLog.resetForTesting();
      await directory.delete(recursive: true);
    });
    await AppLog.initialize(directory: directory);
    final source = StreamController<Uint8List>();
    final dio = Dio(BaseOptions(responseType: ResponseType.plain));
    dio.httpClientAdapter = _Adapter(
      (_, _) async => ResponseBody(source.stream, 200),
    );
    installHttpDiagnostics(dio);
    addTearDown(() => dio.close(force: true));
    final request = dio.get<String>('https://service.example/broken');
    final failure = expectLater(request, throwsA(isA<DioException>()));
    await Future<void>.delayed(Duration.zero);
    source.add(Uint8List.fromList(utf8.encode('合成中断正文' * 6000)));
    source.addError(const SocketException('synthetic connection reset'));
    await source.close();
    await failure;
    final body = exchange()['response'] as Map;
    expect(body['complete'], isFalse);
    final record = records.singleWhere(
      (r) => r['event'] == 'http.exchange_failed',
    );
    final full = await AppLog.readRecord({
      'session_id': record['session_id'],
      'seq': record['seq'],
    });
    expect(jsonEncode(full), contains('合成中断正文'));
  });

  test('后台诊断无法跨 isolate 复制时明确记录缺口且业务调用正常结束', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final result = await AppLog.recordHttpExchangeAsync('test.capture', {
      'response': {'body': 'x' * 20000},
      'invalid_test_value': server,
    });
    expect(result, isNull);
    expect(records.last['event'], 'capture.failed');
    expect(jsonEncode(records.last), contains('diagnostic_processing_failed'));
  });

  test('可信大二进制文件直接作为附件保存，正文不进入索引且所有字节可导出', () async {
    final directory = await Directory.systemTemp.createTemp(
      'native-body-test-',
    );
    addTearDown(() async {
      await AppLog.resetForTesting();
      await directory.delete(recursive: true);
    });
    await AppLog.initialize(directory: directory);
    final bytes = Uint8List.fromList(
      List.generate(2 * 1024 * 1024, (i) => i % 256),
    );
    final file = File('${directory.path}/synthetic.bin');
    await file.writeAsBytes(bytes);
    await AppLog.recordHttpFileExchange('test.native.file', {
      'response': {'status': 200},
    }, file);
    final summary = records.singleWhere(
      (r) => r['scope'] == 'test.native.file',
    );
    expect(jsonEncode(summary), isNot(contains('body_base64')));
    final preview = await AppLog.snapshot(expandAttachments: false);
    expect(preview.content.length, lessThan(4096));
    final full = await AppLog.readRecord({
      'session_id': summary['session_id'],
      'seq': summary['seq'],
    }, timeout: const Duration(seconds: 30));
    final response =
        ((full!['attrs'] as Map)['details'] as Map)['response'] as Map;
    expect(base64Decode(response['body_base64'] as String), bytes);
    final exported = await AppLog.createExport({});
    expect(await exported.length(), greaterThan(bytes.length));
    expect(await file.exists(), isTrue);
  });

  test('大请求和响应双附件，取消后仍保留已收正文并释放采集临时文件', () async {
    final directory = await Directory.systemTemp.createTemp(
      'cancel-spool-test-',
    );
    addTearDown(() async {
      await AppLog.resetForTesting();
      await directory.delete(recursive: true);
    });
    await AppLog.initialize(directory: directory);
    final source = StreamController<Uint8List>();
    final dio = Dio(BaseOptions(responseType: ResponseType.stream));
    dio.httpClientAdapter = _Adapter((_, request) async {
      await request!.drain<void>();
      return ResponseBody(source.stream, 200);
    });
    installHttpDiagnostics(dio);
    addTearDown(() => dio.close(force: true));
    final response = await dio.post<ResponseBody>(
      'https://service.example/cancel',
      data: '${'请求正文' * 10000}请求末尾',
    );
    final got = Completer<void>();
    final reading = response.data!.stream.listen((_) => got.complete());
    source.add(Uint8List.fromList(utf8.encode('${'响应正文' * 10000}取消末尾')));
    await got.future;
    await reading.cancel();
    // 直接订阅适配器外侧流；Dio 自身包装流在 cancel 时不传递源订阅关闭。
    source.addError(const SocketException('synthetic cancelled capture'));
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final evidence = httpDiagnosticEvidence(response.requestOptions);
    expect(evidence, isNotNull, reason: jsonEncode(records));
    final full = await AppLog.readRecord(
      evidence!['record_ref'] as Map<String, Object?>,
    );
    final detail = (full!['attrs'] as Map)['details'] as Map;
    expect(detail['request']['body'], contains('请求末尾'));
    expect(detail['response']['body'], contains('取消末尾'));
    expect(detail['response']['complete'], isFalse);
    await source.close();
  });

  test('大认证正文按整个端点上下文脱敏，不落入附件凭据', () async {
    final directory = await Directory.systemTemp.createTemp(
      'credential-spool-test-',
    );
    addTearDown(() async {
      await AppLog.resetForTesting();
      await directory.delete(recursive: true);
    });
    await AppLog.initialize(directory: directory);
    final body = jsonEncode({
      'id': 'synthetic-credential-id',
      'padding': '正常诊断' * 20000,
    });
    final file = File('${directory.path}/synthetic.json');
    await file.writeAsString(body);
    await AppLog.recordHttpFileExchange('test.credential.file', {
      'request': {'url': 'https://service.example/authserver/startassertion'},
      'response': {'status': 200},
    }, file);
    final record = records.singleWhere(
      (r) => r['scope'] == 'test.credential.file',
    );
    final full = await AppLog.readRecord({
      'session_id': record['session_id'],
      'seq': record['seq'],
    });
    expect(jsonEncode(full), isNot(contains('synthetic-credential-id')));
    expect(jsonEncode(full), contains('正常诊断'));
  });

  test('写入大块正文途中取消等待当前块结束，不并发关闭后台回执', () async {
    final directory = await Directory.systemTemp.createTemp(
      'inflight-spool-test-',
    );
    addTearDown(() async {
      await AppLog.resetForTesting();
      await directory.delete(recursive: true);
    });
    await AppLog.initialize(directory: directory);
    final source = StreamController<Uint8List>();
    final dio = Dio(BaseOptions(responseType: ResponseType.stream));
    final token = CancelToken();
    dio.httpClientAdapter = _Adapter(
      (_, _) async => ResponseBody(source.stream, 200),
    );
    installHttpDiagnostics(dio);
    addTearDown(() => dio.close(force: true));
    final response = await dio.get<ResponseBody>(
      'https://service.example/inflight',
      cancelToken: token,
    );
    final error = expectLater(
      response.data!.stream.drain<void>(),
      throwsA(isA<DioException>()),
    );
    source.add(Uint8List(512 * 1024));
    await Future<void>.delayed(Duration.zero);
    token.cancel('synthetic cancellation');
    await error;
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await source.close();
    expect(records.any((r) => r['event'] == 'capture.failed'), isFalse);
  });

  test('非流式大正文响应立即交付业务，不等待后台脱敏压缩与附件落盘', () async {
    final directory = await Directory.systemTemp.createTemp('http-async-test-');
    addTearDown(() async {
      diagnosticBeforePersistForTesting = null;
      await AppLog.resetForTesting();
      await directory.delete(recursive: true);
    });
    await AppLog.initialize(directory: directory);
    final allowPersist = Completer<void>();
    final persistStarted = Completer<void>();
    diagnosticBeforePersistForTesting = () {
      if (!persistStarted.isCompleted) persistStarted.complete();
      return allowPersist.future;
    };
    final body = jsonEncode({
      'token': 'synthetic-nonblocking-secret',
      'padding': '非阻塞正文' * 20000,
      'tail': '非阻塞末尾标记',
    });
    final dio = Dio(BaseOptions(responseType: ResponseType.plain));
    dio.httpClientAdapter = _Adapter(
      (_, _) async => ResponseBody.fromString(
        body,
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      ),
    );
    installHttpDiagnostics(dio);
    addTearDown(() => dio.close(force: true));

    final response = await dio.get<String>(
      'https://service.example/nonblocking',
    );
    expect(response.data, body);
    await persistStarted.future;
    expect(allowPersist.isCompleted, isFalse);

    final evidence = httpDiagnosticEvidence(response.requestOptions);
    expect(evidence, isNotNull);
    expect(
      (evidence!['exchange'] as Map)['response']['body_attachment'],
      isTrue,
    );
    final reference = evidence['record_ref'] as Map<String, Object?>;

    allowPersist.complete();
    final full = await AppLog.readRecord(reference);
    expect(full, isNotNull);
    expect(jsonEncode(full), contains('非阻塞末尾标记'));
    expect(jsonEncode(full), isNot(contains('synthetic-nonblocking-secret')));
  });

  test('多次大正文请求复用单一常驻后台 Worker Isolate', () async {
    final directory = await Directory.systemTemp.createTemp(
      'http-worker-test-',
    );
    addTearDown(() async {
      await AppLog.resetForTesting();
      await directory.delete(recursive: true);
    });
    await AppLog.initialize(directory: directory);
    final dio = Dio(BaseOptions(responseType: ResponseType.plain));
    dio.httpClientAdapter = _Adapter(
      (options, _) async => ResponseBody.fromString(
        '${'常驻复用正文' * 15000}-${options.uri.pathSegments.last}',
        200,
        headers: {
          Headers.contentTypeHeader: ['text/plain'],
        },
      ),
    );
    installHttpDiagnostics(dio);
    addTearDown(() => dio.close(force: true));

    final refs = <Map<String, Object?>>[];
    for (var i = 0; i < 3; i++) {
      final response = await dio.get<String>('https://service.example/item$i');
      refs.add(
        httpDiagnosticEvidence(response.requestOptions)!['record_ref']
            as Map<String, Object?>,
      );
    }
    expect(DiagnosticWorker.spawnCountForTesting, 1);
    for (var i = 0; i < 3; i++) {
      final full = await AppLog.readRecord(refs[i]);
      expect(jsonEncode(full), contains('item$i'));
    }
  });

  test('流式响应中断（小正文与大正文背压）均保留已收前缀并标记不完整', () async {
    final directory = await Directory.systemTemp.createTemp(
      'http-backpressure-test-',
    );
    addTearDown(() async {
      await AppLog.resetForTesting();
      await directory.delete(recursive: true);
    });
    await AppLog.initialize(directory: directory);

    // 1. 小正文流中断直接内联保留前缀。
    final smallSource = StreamController<Uint8List>();
    final smallDio = Dio(BaseOptions(responseType: ResponseType.stream))
      ..httpClientAdapter = _Adapter(
        (_, _) async => ResponseBody(
          smallSource.stream,
          200,
          headers: {
            Headers.contentTypeHeader: ['text/plain'],
          },
        ),
      );
    installHttpDiagnostics(smallDio);
    addTearDown(() => smallDio.close(force: true));
    final smallResponse = await smallDio.get<ResponseBody>(
      'https://service.example/stream',
    );
    final smallFailed = expectLater(
      smallResponse.data!.stream.drain<void>(),
      throwsA(isA<SocketException>()),
    );
    smallSource.add(Uint8List.fromList(utf8.encode('partial response')));
    smallSource.addError(const SocketException('connection reset by peer'));
    await smallFailed;
    await Future<void>.delayed(Duration.zero);
    await smallSource.close();
    final smallBody = exchange()['response'] as Map;
    expect(smallBody['complete'], isFalse);
    expect(smallBody['body'], 'partial response');

    // 2. 大正文流触发背压后中断仍完整保留已接收前缀。
    records.clear();
    final source = StreamController<Uint8List>();
    final dio = Dio(BaseOptions(responseType: ResponseType.stream))
      ..httpClientAdapter = _Adapter(
        (_, _) async => ResponseBody(
          source.stream,
          200,
          headers: {
            Headers.contentTypeHeader: ['text/plain'],
          },
        ),
      );
    installHttpDiagnostics(dio);
    addTearDown(() => dio.close(force: true));

    final response = await dio.get<ResponseBody>(
      'https://service.example/backpressure',
    );
    final receivedBytes = <int>[];
    final done = Completer<void>();
    Object? streamError;
    response.data!.stream.listen(
      receivedBytes.addAll,
      onError: (Object error) {
        streamError = error;
        if (!done.isCompleted) done.complete();
      },
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
    );

    final prefix = utf8.encode('${'背压前缀' * 40000}prefix-tail');
    source.add(Uint8List.fromList(prefix));
    source.addError(const SocketException('synthetic backpressure reset'));
    await done.future;
    await source.close();

    expect(streamError, isA<SocketException>());
    expect(receivedBytes.length, prefix.length);
    await waitForPendingHttpDiagnostics();
    final evidence = httpDiagnosticEvidence(response.requestOptions);
    expect(evidence, isNotNull);
    final full = await AppLog.readRecord(
      evidence!['record_ref'] as Map<String, Object?>,
    );
    final detail = (full!['attrs'] as Map)['details']['response'] as Map;
    expect(detail['complete'], isFalse);
    expect(detail['body'], contains('prefix-tail'));
    expect(records.any((r) => r['event'] == 'capture.failed'), isFalse);
  });

  test('非落盘中等正文在后台脱敏或持久化挂起期间报错或查询证据不丢失正文', () async {
    final directory = await Directory.systemTemp.createTemp(
      'http-medium-race-',
    );
    addTearDown(() async {
      diagnosticBeforePersistForTesting = null;
      await AppLog.resetForTesting();
      await directory.delete(recursive: true);
    });
    await AppLog.initialize(directory: directory);
    final reqBody = jsonEncode({
      'password': 'synthetic-medium-req-secret',
      'pad': '请求中等正文' * 2500,
      'tail': '请求尾部标记',
    });
    final resBody = jsonEncode({
      'token': 'synthetic-medium-res-secret',
      'pad': '响应中等正文' * 2500,
      'tail': '响应尾部标记',
    });
    expect(utf8.encode(reqBody).length, inExclusiveRange(16 * 1024, 64 * 1024));
    expect(utf8.encode(resBody).length, inExclusiveRange(16 * 1024, 64 * 1024));

    final allowFinish = Completer<void>();
    diagnosticBeforePersistForTesting = () => allowFinish.future;

    final dio = Dio(BaseOptions(responseType: ResponseType.plain));
    dio.httpClientAdapter = _Adapter((_, stream) async {
      await stream!.drain<void>();
      return ResponseBody.fromString(
        resBody,
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    });
    installHttpDiagnostics(dio);
    addTearDown(() => dio.close(force: true));

    Map<String, Object?>? liveEvidence;
    await expectLater(
      AppLog.logger('test.medium').operation<void>('medium.parse', () async {
        final response = await dio.post<String>(
          'https://service.example/medium',
          data: reqBody,
          options: Options(contentType: Headers.jsonContentType),
        );
        // 让 _finish 进入异步 _describeBodyInBackground / 挂起窗口后再同步读取证据。
        await Future<void>.delayed(const Duration(milliseconds: 20));
        liveEvidence = httpDiagnosticEvidence(response.requestOptions);
        throw const DiagnosticException('中等正文解析失败', code: 'schema_changed');
      }),
      throwsA(isA<DiagnosticException>()),
    );

    final liveJson = jsonEncode(liveEvidence);
    expect(liveJson, contains('请求尾部标记'));
    expect(liveJson, contains('响应尾部标记'));
    expect(liveJson, isNot(contains('synthetic-medium-req-secret')));
    expect(liveJson, isNot(contains('synthetic-medium-res-secret')));

    final failedJson = jsonEncode(evidenceOf(failedOperation('medium.parse')));
    expect(failedJson, contains('请求尾部标记'));
    expect(failedJson, contains('响应尾部标记'));
    expect(failedJson, isNot(contains('synthetic-medium-req-secret')));
    expect(failedJson, isNot(contains('synthetic-medium-res-secret')));

    allowFinish.complete();
    final ref = liveEvidence!['record_ref'] as Map<String, Object?>;
    final full = await AppLog.readRecord(ref);
    final persistedJson = jsonEncode(full);
    expect(persistedJson, contains('请求尾部标记'));
    expect(persistedJson, contains('响应尾部标记'));
    expect(persistedJson, isNot(contains('synthetic-medium-req-secret')));
    expect(persistedJson, isNot(contains('synthetic-medium-res-secret')));
  });

  test('二进制媒体资源自动走 metadataOnly，记录与导出均标明原因且支持策略覆盖', () async {
    final directory = await Directory.systemTemp.createTemp('http-media-test-');
    addTearDown(() async {
      await AppLog.resetForTesting();
      await directory.delete(recursive: true);
    });
    await AppLog.initialize(directory: directory);

    final binaryPayload = Uint8List.fromList(
      List.generate(120 * 1024, (i) => i % 256),
    );
    final dio = Dio(BaseOptions(responseType: ResponseType.bytes));
    dio.httpClientAdapter = _Adapter((options, _) async {
      final path = options.uri.path;
      if (path.endsWith('/tile.pbf')) {
        return ResponseBody.fromBytes(
          binaryPayload,
          200,
          headers: {
            Headers.contentTypeHeader: ['application/vnd.mapbox-vector-tile'],
          },
        );
      }
      if (path.endsWith('/photo.webp')) {
        return ResponseBody.fromBytes(
          binaryPayload,
          200,
          headers: {
            Headers.contentTypeHeader: ['image/webp'],
          },
        );
      }
      if (path.endsWith('/broken.png')) {
        return ResponseBody.fromString(
          '{"token":"synthetic-err-secret","error":"asset missing"}',
          500,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      }
      if (path.endsWith('/icon.svg')) {
        return ResponseBody.fromString(
          '<svg data-token="synthetic-svg-secret"><text>ok</text></svg>',
          200,
          headers: {
            Headers.contentTypeHeader: ['image/svg+xml'],
          },
        );
      }
      if (path.endsWith('/notice.docx')) {
        return ResponseBody.fromBytes(
          binaryPayload,
          200,
          headers: {
            'Content-Type': [
              'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
            ],
          },
        );
      }
      return ResponseBody.fromString(
        '{"status":"ok","note":"custom-policy-body"}',
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json'],
        },
      );
    });
    installHttpDiagnostics(dio);
    addTearDown(() => dio.close(force: true));

    // 1. 矢量瓦片与图片自动走 metadataOnly，业务仍完整收到原始字节。
    final tileRes = await dio.get<List<int>>(
      'https://map.example/martin/tile.pbf',
    );
    expect(tileRes.data, binaryPayload);
    await waitForPendingHttpDiagnostics();
    final tileDetail =
        (httpDiagnosticEvidence(tileRes.requestOptions)!['exchange']
                as Map)['response']
            as Map;
    expect(tileDetail['complete'], isFalse);
    expect(tileDetail['incomplete_reason'], 'binary_media_asset');
    expect(tileDetail['capture_policy'], 'metadata_only');
    expect(tileDetail['captured_bytes'], 0);
    expect(tileDetail['byte_length'], binaryPayload.length);
    expect(tileDetail['content_type'], 'application/vnd.mapbox-vector-tile');
    expect(tileDetail.containsKey('body_base64'), isFalse);
    expect(tileDetail.containsKey('body_attachment'), isFalse);
    final tileCapture = tileDetail['capture'] as Map;
    expect(tileCapture['complete'], isFalse);
    expect(tileCapture['reason'], 'binary_media_asset');
    expect(tileCapture['byte_length'], binaryPayload.length);

    // 2. 单次请求显式 full 策略可强制采集图片正文。
    final forcedPhoto = await dio.get<List<int>>(
      'https://map.example/photos/photo.webp',
      options: Options(
        extra: httpDiagnosticCapturePolicy(HttpBodyCapturePolicy.full),
      ),
    );
    expect(forcedPhoto.data, binaryPayload);
    await waitForPendingHttpDiagnostics();
    final photoRef =
        httpDiagnosticEvidence(forcedPhoto.requestOptions)!['record_ref']
            as Map<String, Object?>;
    final photoFull = await AppLog.readRecord(photoRef);
    final photoResponse =
        ((photoFull!['attrs'] as Map)['details'] as Map)['response'] as Map;
    expect(photoResponse['complete'], isTrue);
    expect(base64Decode(photoResponse['body_base64'] as String), binaryPayload);

    // 3. 500 JSON 错误页（即使路径是 .png）与 SVG 文本仍完整采集并脱敏。
    await expectLater(
      dio.get<List<int>>('https://map.example/photos/broken.png'),
      throwsA(isA<DioException>()),
    );
    final svgRes = await dio.get<List<int>>('https://map.example/icon.svg');
    expect(utf8.decode(svgRes.data!), contains('<svg'));
    await waitForPendingHttpDiagnostics();

    // 3b. 大写 Content-Type 头与 Office 文档同样自动走 metadataOnly。
    final docxRes = await dio.get<List<int>>(
      'https://map.example/files/notice.docx',
    );
    expect(docxRes.data, binaryPayload);
    await waitForPendingHttpDiagnostics();
    final docxDetail =
        (httpDiagnosticEvidence(docxRes.requestOptions)!['exchange']
                as Map)['response']
            as Map;
    expect(docxDetail['complete'], isFalse);
    expect(docxDetail['incomplete_reason'], 'binary_media_asset');
    expect(
      docxDetail['content_type'],
      'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    );
    expect(docxDetail['captured_bytes'], 0);
    expect(docxDetail['byte_length'], binaryPayload.length);

    // 4. 单次请求显式 metadataOnly 策略记录自定义原因。
    final explicitMeta = await dio.get<List<int>>(
      'https://map.example/api/custom',
      options: Options(
        extra: httpDiagnosticCapturePolicy(
          HttpBodyCapturePolicy.metadataOnly,
          reason: 'static_bundle_download',
        ),
      ),
    );
    await waitForPendingHttpDiagnostics();
    final customDetail =
        (httpDiagnosticEvidence(explicitMeta.requestOptions)!['exchange']
                as Map)['response']
            as Map;
    expect(customDetail['complete'], isFalse);
    expect(customDetail['incomplete_reason'], 'static_bundle_download');
    expect(customDetail['captured_bytes'], 0);

    // 5. 导出文件中清晰保留 metadataOnly 原因且不含泄漏密钥。
    final exported = await (await AppLog.createExport({})).readAsString();
    expect(exported, contains('binary_media_asset'));
    expect(exported, contains('static_bundle_download'));
    expect(exported, contains('asset missing'));
    expect(exported, isNot(contains('synthetic-err-secret')));
    expect(exported, isNot(contains('synthetic-svg-secret')));
    expect(diagnosticCurrentGlobalBufferBytesForTesting, 0);
  });

  test('旁路采集绝不暂停业务流，单请求与全局缓冲过载均保留缺口记录且并发收尾互不阻塞', () async {
    final directory = await Directory.systemTemp.createTemp(
      'http-overflow-test-',
    );
    addTearDown(() async {
      diagnosticMaxPerBodyBufferBytesForTesting = null;
      diagnosticMaxGlobalBufferBytesForTesting = null;
      diagnosticBeforePersistForTesting = null;
      await AppLog.resetForTesting();
      await directory.delete(recursive: true);
    });
    await AppLog.initialize(directory: directory);

    // 1. 单请求超过内存预算时不调用 source.pause()，业务完整接收，日志保留精确前缀与过载缺口。
    diagnosticMaxPerBodyBufferBytesForTesting = 80 * 1024;
    var pauseCount = 0;
    final dio = Dio(BaseOptions(responseType: ResponseType.plain));
    dio.httpClientAdapter = _Adapter((_, _) async {
      final controller = StreamController<Uint8List>(
        onPause: () => pauseCount++,
      );
      unawaited(
        Future<void>(() async {
          controller.add(Uint8List.fromList(utf8.encode('A' * (80 * 1024))));
          controller.add(Uint8List.fromList(utf8.encode('B' * (176 * 1024))));
          await controller.close();
        }),
      );
      return ResponseBody(
        controller.stream,
        200,
        headers: {
          Headers.contentTypeHeader: ['text/plain'],
        },
      );
    });
    installHttpDiagnostics(dio);
    addTearDown(() => dio.close(force: true));

    String? capturedTraceId;
    late Response<String> overflowRes;
    await AppLog.logger('test.overflow').operation<void>('fetch_big', () async {
      overflowRes = await dio.get<String>('https://service.example/big');
      await waitForPendingHttpDiagnostics();
      final opRecord = records.firstWhere((r) => r['event'] == 'http.exchange');
      capturedTraceId = opRecord['trace_id'] as String?;
    });
    expect(pauseCount, 0);
    expect(overflowRes.data!.length, 256 * 1024);
    expect(capturedTraceId, isNotNull);
    final overflowRef =
        httpDiagnosticEvidence(overflowRes.requestOptions)!['record_ref']
            as Map<String, Object?>;
    final overflowFull = await AppLog.readRecord(overflowRef);
    expect(overflowFull!['trace_id'], capturedTraceId);
    final overflowBody =
        ((overflowFull['attrs'] as Map)['details'] as Map)['response'] as Map;
    expect(overflowBody['complete'], isFalse);
    expect(overflowBody['incomplete_reason'], 'capture_buffer_overflow');
    expect(overflowBody['captured_bytes'], 80 * 1024);
    expect(overflowBody['byte_length'], 256 * 1024);
    expect(overflowBody['body'], 'A' * (80 * 1024));
    expect(diagnosticCurrentGlobalBufferBytesForTesting, 0);

    // 2. 全局缓冲被挂起的请求 A 占满时，请求 B 不等待 A 即可完成业务并立即落盘缺口记录。
    records.clear();
    diagnosticMaxPerBodyBufferBytesForTesting = 128 * 1024;
    diagnosticMaxGlobalBufferBytesForTesting = 128 * 1024;
    final reqAPersistStarted = Completer<void>();
    final allowReqAPersist = Completer<void>();
    var firstPersist = true;
    diagnosticBeforePersistForTesting = () {
      if (firstPersist) {
        firstPersist = false;
        if (!reqAPersistStarted.isCompleted) reqAPersistStarted.complete();
        return allowReqAPersist.future;
      }
      return Future<void>.value();
    };
    final concurrentDio = Dio(BaseOptions(responseType: ResponseType.plain));
    concurrentDio.httpClientAdapter = _Adapter((options, _) async {
      final tag = options.uri.pathSegments.last;
      final content = tag == 'req-a' ? 'X' * (128 * 1024) : 'Y' * (100 * 1024);
      return ResponseBody.fromString(
        content,
        200,
        headers: {
          Headers.contentTypeHeader: ['text/plain'],
        },
      );
    });
    installHttpDiagnostics(concurrentDio);
    addTearDown(() => concurrentDio.close(force: true));

    final resA = await concurrentDio.get<String>(
      'https://service.example/req-a',
    );
    expect(resA.data!.length, 128 * 1024);
    await reqAPersistStarted.future;
    expect(diagnosticCurrentGlobalBufferBytesForTesting, 128 * 1024);

    // 请求 B 发起时全局池为 0 剩余，且请求 A 仍挂在 persist 前；
    // 请求 B 既不阻塞业务，也不等待请求 A 就能独立完成记录落盘。
    final resB = await concurrentDio.get<String>(
      'https://service.example/req-b',
    );
    expect(resB.data!.length, 100 * 1024);
    // 等待足够微任务让并发 _finish(B) 落盘（此时 A 依然被 allowReqAPersist 卡住）。
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(allowReqAPersist.isCompleted, isFalse);
    final reqBRecords = records.where(
      (r) =>
          r['event'] == 'http.exchange' &&
          (((r['attrs'] as Map)['details'] as Map)['request'] as Map)['url']
              .toString()
              .endsWith('/req-b'),
    );
    expect(reqBRecords, hasLength(1));
    final reqBResponse =
        ((reqBRecords.single['attrs'] as Map)['details'] as Map)['response']
            as Map;
    expect(reqBResponse['complete'], isFalse);
    expect(reqBResponse['incomplete_reason'], 'capture_buffer_overflow');
    expect(reqBResponse['captured_bytes'], 0);
    expect(reqBResponse['byte_length'], 100 * 1024);
    expect((reqBResponse['capture'] as Map)['budget_scope'], 'global');

    allowReqAPersist.complete();
    await waitForPendingHttpDiagnostics();
    expect(diagnosticCurrentGlobalBufferBytesForTesting, 0);
  });

  test('AppLog 异步脱敏下沉保留固定 Trace/Span/序号，Worker 失败时写入明确缺口', () async {
    final directory = await Directory.systemTemp.createTemp(
      'applog-async-redact-',
    );
    addTearDown(() async {
      await AppLog.resetForTesting();
      await directory.delete(recursive: true);
    });
    await AppLog.initialize(directory: directory);
    AppLog.recordListenerForTesting = null;
    AppLog.forceAsyncRedactionForTesting = true;

    await AppLog.logger('test.async_write').operation<void>('sync', () async {
      AppLog.logger('test.async_write').warning(
        'payload.warning',
        fields: {
          'details': {
            'token': 'synthetic-async-secret',
            'student': '202512340001',
            'note': 'preserved-diagnostic-note',
          },
        },
        stackTrace: StackTrace.fromString(
          '#0 fn (https://service.example/x?ticket=synthetic-stack-ticket:1:2)',
        ),
      );
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      AppLog.logger('test.async_write').warning(
        'payload.unserializable',
        fields: {
          'details': {'socket': server},
        },
        stackTrace: StackTrace.fromString(
          '#0 fallback (https://service.example/y?token=synthetic-gap-stack-secret:3:4)',
        ),
      );
    });

    final snapshot = await AppLog.snapshot();
    final rows = const LineSplitter()
        .convert(snapshot.content)
        .map((line) => jsonDecode(line) as Map<String, dynamic>)
        .toList();
    final completed = rows.singleWhere((r) => r['event'] == 'sync.completed');
    final warn = rows.singleWhere((r) => r['event'] == 'payload.warning');
    final gap = rows.singleWhere((r) => r['event'] == 'payload.unserializable');
    expect(warn['trace_id'], completed['trace_id']);
    expect(warn['span_id'], completed['span_id']);
    expect((warn['seq'] as int) < (gap['seq'] as int), isTrue);
    expect(jsonEncode(warn), contains('preserved-diagnostic-note'));
    expect(jsonEncode(warn), isNot(contains('synthetic-async-secret')));
    expect(jsonEncode(warn), isNot(contains('202512340001')));
    expect(jsonEncode(warn), isNot(contains('synthetic-stack-ticket')));

    expect(gap['trace_id'], completed['trace_id']);
    expect(gap['span_id'], completed['span_id']);
    final gapCapture =
        ((gap['attrs'] as Map)['details'] as Map)['capture'] as Map;
    expect(gapCapture['complete'], isFalse);
    expect(gapCapture['reason'], 'async_redaction_failed');
    expect((gap['attrs'] as Map)['stack_trace'], contains('#0 fallback'));
    expect(jsonEncode(gap), isNot(contains('synthetic-gap-stack-secret')));
  });

  group('脱敏边界', () {
    test('HTML 表单控件、无引号属性、表格列/合并表头与全角冒号脱敏', () {
      final quotedInput = DiagnosticRedactor.text(
        '<input name="token" value="synthetic-hidden-token">',
      );
      expect(quotedInput, isNot(contains('synthetic-hidden-token')));
      expect(quotedInput, contains('name="token"'));

      final unquotedAndKv = DiagnosticRedactor.text(
        '<input name=token value=synthetic-unquoted-token>'
        '<table><tr><td>姓名</td><td>synthetic-person</td><td>学号</td><td>202512340001</td></tr></table>',
      );
      expect(unquotedAndKv, isNot(contains('synthetic-unquoted-token')));
      expect(unquotedAndKv, isNot(contains('synthetic-person')));
      expect(unquotedAndKv, contains('name=token'));

      final tdTable = DiagnosticRedactor.text(
        '<table><tr><td>姓名</td><td>状态</td></tr>'
        '<tr><td>synthetic-student-name</td><td>active</td></tr></table>',
      );
      expect(tdTable, isNot(contains('synthetic-student-name')));
      expect(tdTable, contains('状态'));
      expect(tdTable, contains('active'));

      final thTable = DiagnosticRedactor.text(
        '<table><tr><th>姓名</th><th>状态</th></tr>'
        '<tr><td>synthetic-student-name</td><td>active</td></tr></table>',
      );
      expect(thTable, contains('<th>状态</th>'));
      expect(thTable, isNot(contains('synthetic-student-name')));

      final colspanTable = DiagnosticRedactor.text(
        '<table><tr><th>序号</th><th colspan="2">姓名</th><th>成绩</th></tr>'
        '<tr><td>1</td><td>synthetic-cn-name</td><td>synthetic-en-name</td><td>93.5</td></tr></table>',
      );
      expect(colspanTable, isNot(contains('synthetic-')));
      expect(colspanTable, isNot(contains('93.5')));
      expect(colspanTable, contains('<td>1</td>'));

      expect(
        DiagnosticRedactor.text('姓名：synthetic-person；请求失败'),
        isNot(contains('synthetic-person')),
      );
    });

    test('JSON 凭据、CAS 断言与 WebAuthn 内嵌表单脱敏，业务 id 与正常字段保留', () {
      const jsonRaw =
          '{"Cookie":"synthetic-cookie","Authorization":"synthetic-auth",'
          '"JSESSIONID":"synthetic-session","CASTGC":"synthetic-cas",'
          '"x-client-device-id":"synthetic-device", "message":"gateway upstream failed","count":2}';
      final jsonCleaned = DiagnosticRedactor.text(jsonRaw);
      expect(jsonCleaned, isNot(contains('synthetic-')));
      expect(jsonCleaned, contains('gateway upstream failed'));
      expect(jsonCleaned, contains('"count":2'));
      expect(jsonDecode(jsonCleaned), isA<Map>());

      expect(
        DiagnosticRedactor.text(
          '{"datas":{"anonbiometricsd":"synthetic-device-secret"}}',
        ),
        isNot(contains('synthetic-device-secret')),
      );

      final casCleaned = DiagnosticRedactor.value({
        'request': {
          'url': 'https://cas.example/authserver/startAssertion',
          'body': '{"id":"synthetic-device-secret","userId":"synthetic-user"}',
        },
      });
      expect(
        jsonEncode(casCleaned),
        isNot(contains('synthetic-device-secret')),
      );
      expect(
        DiagnosticRedactor.text('{"id":"business-id"}'),
        contains('business-id'),
      );

      final assertion = jsonEncode({
        'id': 'synthetic-credential',
        'type': 'public-key',
        'response': {'signature': 'synthetic-signature'},
      });
      final form = 'responseJson=${Uri.encodeComponent(assertion)}&mode=login';
      final webAuthn = DiagnosticRedactor.text(
        jsonEncode({
          'allowCredentials': [
            {'id': 'synthetic-credential', 'type': 'public-key'},
          ],
          'body': jsonEncode({'token': 'synthetic-token'}),
          'id': 'business-item',
        }),
      );
      expect(webAuthn, contains('business-item'));
      expect(webAuthn, isNot(contains('synthetic-credential')));
      expect(webAuthn, isNot(contains('synthetic-token')));
      expect(
        DiagnosticRedactor.text(form),
        isNot(contains('synthetic-credential')),
      );
      expect(
        DiagnosticRedactor.text(form),
        isNot(contains('synthetic-signature')),
      );
      expect(
        DiagnosticRedactor.text('Bad state: token=synthetic-token'),
        isNot(contains('synthetic-token')),
      );
    });

    test('URL 路由参数、Multipart 多行与 Base64 文本正文脱敏', () {
      const safeRoute =
          'https://service.example/plat-pc/?name=loginTransit&mode=full';
      expect(DiagnosticRedactor.text(safeRoute), safeRoute);
      expect(
        DiagnosticRedactor.text(
          'https://service.example/profile?name=synthetic-person',
        ),
        isNot(contains('synthetic-person')),
      );

      const safeServiceUrl =
          'https://cas.example/login?service=https://business.example/home&mode=normal';
      expect(DiagnosticRedactor.text(safeServiceUrl), safeServiceUrl);

      final hashLanding = DiagnosticRedactor.text(
        'https://service.example/plat-pc/#/login?synjones-auth=synthetic-opaque-secret&mode=full',
      );
      expect(hashLanding, contains('#/login?synjones-auth='));
      expect(hashLanding, contains('mode=full'));
      expect(hashLanding, isNot(contains('synthetic-opaque-secret')));

      final singleMultipart = DiagnosticRedactor.text(
        '--form-boundary\r\nContent-Disposition: form-data; name="password"\r\n\r\n'
        'synthetic-multipart-secret\r\n--form-boundary\r\nContent-Disposition: form-data; name="note"\r\n\r\n'
        'gateway diagnostic details\r\n--form-boundary--\r\n',
      );
      expect(singleMultipart, isNot(contains('synthetic-multipart-secret')));
      expect(singleMultipart, contains('name="password"'));
      expect(singleMultipart, contains('gateway diagnostic details'));

      final multiLineMultipart = DiagnosticRedactor.text(
        '--form-boundary\r\nContent-Disposition: form-data; name="privateKey"\r\n\r\n'
        'synthetic-secret-line-one\r\nsynthetic-secret-line-two\r\n--form-boundary--\r\n',
      );
      expect(multiLineMultipart, isNot(contains('synthetic-secret')));
      expect(multiLineMultipart, contains('name="privateKey"'));
      expect(multiLineMultipart, contains('--form-boundary--'));

      final rawBase64Json = jsonEncode({
        'token': 'synthetic-binary-token',
        'message': '中文说明' * 100,
      });
      final cleanedBase64 = DiagnosticRedactor.value(
        base64Encode(utf8.encode(rawBase64Json)),
        key: 'body_base64',
      ) as String;
      expect(
        utf8.decode(base64Decode(cleanedBase64)),
        isNot(contains('synthetic-binary-token')),
      );
    });

    test('大 JSON 结构化脱敏完整覆盖嵌套 HTML/URL/编码/转义/数字与畸形回退', () {
      final assertion = jsonEncode({
        'id': 'synthetic-encoded-cred',
        'type': 'public-key',
        'response': {'signature': 'synthetic-encoded-sig'},
      });
      final largeJson = jsonEncode({
        'timestamp': 1700000000000,
        'id': 'business-root-id',
        'raw_student_num': 202512340001,
        'raw_phone_num': 13812345678,
        'nested_html': '<input name="token" value="synthetic-html-in-json">',
        'nested_url':
            'https://service.example/cb?ticket=synthetic-url-ticket&mode=view',
        'nested_encoded':
            'responseJson=${Uri.encodeComponent(assertion)}&mode=login',
        'nested_json_str': jsonEncode({
          'inner_json': jsonEncode({
            'token': 'synthetic-deep-json-secret',
            'xh': '202512340001',
            'keep': 'deep-safe-marker',
          }),
        }),
        'nested_malformed':
            '{"password":"synthetic-broken-nested","arr":[broken',
        'rows': List.generate(
          200,
          (i) => {
            'id': 'row-$i',
            'status': 'ok',
            'course': 'synthetic-course-$i',
            'score': '98.5',
            'remark': i == 199 ? '尾部普通说明' : '普通说明',
          },
        ),
      });
      // 手动制造 JSON 字符串内的 < 转义 HTML，确保字符短路不会跳过。
      final escapedHtmlJson = largeJson.replaceFirst('<input', r'\u003cinput');
      expect(escapedHtmlJson, contains(r'\u003cinput'));
      expect(escapedHtmlJson, isNot(contains('<input')));
      final cleaned = DiagnosticRedactor.text(escapedHtmlJson);
      final decoded = jsonDecode(cleaned) as Map<String, dynamic>;
      expect(decoded['timestamp'], 1700000000000);
      expect(decoded['id'], 'business-root-id');
      expect(decoded['raw_student_num'], DiagnosticRedactor.personal);
      expect(decoded['raw_phone_num'], DiagnosticRedactor.personal);
      expect(cleaned, contains('尾部普通说明'));
      expect(cleaned, contains('mode=view'));
      expect(cleaned, contains('deep-safe-marker'));
      expect(cleaned, isNot(contains('synthetic-')));
      expect(cleaned, isNot(contains('202512340001')));
      expect(cleaned, isNot(contains('13812345678')));
      expect(cleaned, isNot(contains('98.5')));

      // JSON 中 18 位数字身份证号、headers.location 重定向 URL、认证端点 id 与 7 字符 Basic 片段均正确处理。
      final extraJson = jsonEncode({
        'raw_idcard_num': 320102200001011234,
        'headers': {
          'location':
              'https://service.example/cb?ticket=synthetic-loc-ticket&step=2',
        },
        'request': {'url': 'https://auth.example/authserver/finishAssertion'},
        'id': 'synthetic-auth-cred-id',
        'short_auth': 'Basic a',
      });
      final extraCleaned = DiagnosticRedactor.text(extraJson);
      final extraDecoded = jsonDecode(extraCleaned) as Map<String, dynamic>;
      expect(extraDecoded['raw_idcard_num'], DiagnosticRedactor.personal);
      expect(extraDecoded['id'], DiagnosticRedactor.secret);
      expect(extraDecoded['short_auth'], DiagnosticRedactor.secret);
      final cleanedLoc = (extraDecoded['headers'] as Map)['location'] as String;
      expect(cleanedLoc, contains('https://service.example/cb'));
      expect(cleanedLoc, contains('step=2'));
      expect(cleanedLoc, isNot(contains('synthetic-loc-ticket')));
      expect(extraCleaned, isNot(contains('320102200001011234')));
      expect(extraCleaned, isNot(contains('synthetic-auth-cred-id')));

      // 顶层 JSON 数组中的 < 转义 HTML 与学号同样脱敏。
      const escapedArrJson =
          r'["\u003cinput name=token value=synthetic-arr-secret>","202512340001","safe"]';
      expect(escapedArrJson, contains(r'\u003cinput'));
      final arrCleaned = DiagnosticRedactor.text(escapedArrJson);
      expect(arrCleaned, isNot(contains('synthetic-arr-secret')));
      expect(arrCleaned, isNot(contains('202512340001')));
      expect(arrCleaned, contains('safe'));

      // 顶层畸形/截断 JSON（含 < 转义 HTML）安全回退并保留错误位置附近上下文。
      const malformedTop =
          r'{"token":"synthetic-top-secret","html":"\u003cinput name=password value=synthetic-top-html>","tail":[broken';
      expect(malformedTop, contains(r'\u003cinput'));
      final malformedCleaned = DiagnosticRedactor.text(malformedTop);
      expect(malformedCleaned, isNot(contains('synthetic-top-secret')));
      expect(malformedCleaned, isNot(contains('synthetic-top-html')));
      expect(malformedCleaned, contains('[broken'));

      // 无敏感内容的大 JSON 走零重编码快速路径且保持原样。
      const cleanJson = '{"status": "ok", "items": [1, 2, 3]}';
      expect(DiagnosticRedactor.text(cleanJson), cleanJson);
    });

    test('body_base64 截断多字节 UTF-8 裁剪后脱敏，二进制与无敏感原文保持不变', () {
      final rawJson =
          '{"token":"synthetic-b64-cut-secret","student":"202512340001","note":"中文诊断说明"}';
      final fullBytes = utf8.encode(rawJson);
      // 刻意截断到最后一个中文字符的第一个字节之后（末尾 1 字节残缺 UTF-8 序列）。
      var cutLen = fullBytes.length - 1;
      while (cutLen > 0 && (fullBytes[cutLen] & 0xC0) != 0x80) {
        cutLen--;
      }
      final truncated = Uint8List.sublistView(
        Uint8List.fromList(fullBytes),
        0,
        cutLen,
      );
      expect(() => utf8.decode(truncated), throwsA(isA<FormatException>()));

      final cleanedB64 = DiagnosticRedactor.value(
        base64Encode(truncated),
        key: 'body_base64',
      ) as String;
      final cleanedText = utf8.decode(base64Decode(cleanedB64));
      expect(cleanedText, contains('中文诊断'));
      expect(cleanedText, isNot(contains('synthetic-b64-cut-secret')));
      expect(cleanedText, isNot(contains('202512340001')));

      // 无敏感信息的截断中文 UTF-8 原样返回，不改写原始字节。
      final benignBytes = utf8.encode('{"status":"ok","msg":"普通中文说明"}');
      final benignTruncated = Uint8List.sublistView(
        Uint8List.fromList(benignBytes),
        0,
        benignBytes.length - 4,
      );
      final benignB64 = base64Encode(benignTruncated);
      expect(
        DiagnosticRedactor.value(benignB64, key: 'body_base64'),
        benignB64,
      );

      // 中间含非法字节的二进制载荷不被误判为文本。
      final binaryBytes = Uint8List.fromList([
        0x89,
        0x50,
        0x4E,
        0x47,
        0x0D,
        0x0A,
        0x1A,
        0x0A,
        0x00,
        0xFF,
        0xFE,
        0xE4,
      ]);
      final binaryB64 = base64Encode(binaryBytes);
      expect(
        DiagnosticRedactor.value(binaryB64, key: 'body_base64'),
        binaryB64,
      );
    });

    test('Unicode 空白（含 BOM U+FEFF）参与键名归一化与特征门控', () {
      expect(
        DiagnosticRedactor.replacementForKey('\uFEFFcookie'),
        DiagnosticRedactor.secret,
      );
      expect(
        DiagnosticRedactor.replacementForKey('pass\u2003word'),
        DiagnosticRedactor.secret,
      );
      expect(
        DiagnosticRedactor.replacementForKey('\u1680token\u202F'),
        DiagnosticRedactor.secret,
      );

      final bomValue = DiagnosticRedactor.value({
        '\uFEFFcookie': 'synthetic-bom-cookie',
        'safe': 'keep-value',
      }) as Map<String, Object?>;
      expect(jsonEncode(bomValue), isNot(contains('synthetic-bom-cookie')));
      expect(bomValue['safe'], 'keep-value');

      final bearerBom = DiagnosticRedactor.text(
        'Bearer\uFEFFsynthetic-bom-token',
      );
      expect(bearerBom, DiagnosticRedactor.secret);
      expect(bearerBom, isNot(contains('synthetic-bom-token')));

      final basicNarrow = DiagnosticRedactor.text(
        'Basic\u202Fsynthetic-narrow-token',
      );
      expect(basicNarrow, DiagnosticRedactor.secret);
      expect(basicNarrow, isNot(contains('synthetic-narrow-token')));

      final jsonBomKey = DiagnosticRedactor.text(
        '{"\uFEFFcookie":"synthetic-json-bom","status":"ok"}',
      );
      expect(jsonBomKey, isNot(contains('synthetic-json-bom')));
      expect(jsonBomKey, contains('"status":"ok"'));
    });

    test('JSON double 个人编号与截断 Passkey JSON 的 credentialContext 脱敏', () {
      const doubleJson =
          '{"student_f":202512340001.0,"phone_f":13812345678.0,'
          '"idcard_f":320102200001011234.0,"ts_f":1700000000000.0,"frac":12345.5}';
      final cleanedDouble = DiagnosticRedactor.text(doubleJson);
      final decodedDouble = jsonDecode(cleanedDouble) as Map<String, dynamic>;
      expect(decodedDouble['student_f'], DiagnosticRedactor.personal);
      expect(decodedDouble['phone_f'], DiagnosticRedactor.personal);
      expect(decodedDouble['idcard_f'], DiagnosticRedactor.personal);
      expect(decodedDouble['ts_f'], 1700000000000.0);
      expect(decodedDouble['frac'], 12345.5);
      expect(cleanedDouble, isNot(contains('202512340001')));
      expect(cleanedDouble, isNot(contains('13812345678')));

      // 截断的 public-key Passkey JSON 即使无法 jsonDecode 也激活 credentialContext。
      const truncatedPublicKey =
          '{"id":"synthetic-trunc-pk-id","type":"public-key","response":{"signature":"synthetic-trunc-sig';
      final cleanedPk = DiagnosticRedactor.text(truncatedPublicKey);
      expect(cleanedPk, isNot(contains('synthetic-trunc-pk-id')));
      expect(cleanedPk, isNot(contains('synthetic-trunc-sig')));

      // 截断的 rawId Passkey JSON 同样激活 credentialContext。
      const truncatedRawId =
          '{"rawId" : "synthetic-trunc-raw","id":"synthetic-trunc-raw-id","tail":[broken';
      final cleanedRawId = DiagnosticRedactor.text(truncatedRawId);
      expect(cleanedRawId, isNot(contains('synthetic-trunc-raw')));
      expect(cleanedRawId, isNot(contains('synthetic-trunc-raw-id')));
      expect(cleanedRawId, contains('[broken'));

      // 非 Passkey 截断 JSON 仍保留普通业务 id。
      const truncatedBiz = '{"id":"business-trunc-id","tail":[broken';
      final cleanedBiz = DiagnosticRedactor.text(truncatedBiz);
      expect(cleanedBiz, contains('business-trunc-id'));
    });

    test('同步写入 sanitizedDetails: true 叠加 DiagnosticError 仍清洗异常自带 details', () {
      const diagError = DiagnosticException(
        'synthetic diagnostic failure',
        code: 'diag_test',
        stage: 'sync.write',
        context: {
          'details': {
            'token': 'synthetic-diag-err-secret',
            'student': '202512340001',
            'note': 'keep-diag-note',
          },
        },
      );
      AppLog.writeForTesting(
        'test.sync_details',
        AppLogLevel.warning,
        'diag.error_only',
        error: diagError,
        sanitizedDetails: true,
      );
      final rec = records.singleWhere((r) => r['event'] == 'diag.error_only');
      final serialized = jsonEncode(rec);
      expect(serialized, contains('keep-diag-note'));
      expect(serialized, isNot(contains('synthetic-diag-err-secret')));
      expect(serialized, isNot(contains('202512340001')));
    });

    test(
      'ResponseType.stream 未消费流在 adapter.close(force: true) 与取消时释放全局缓冲预算',
      () async {
        // 1. POST 流式响应从未消费 stream，close(force: true) 同步归零全局预算并记录缺口。
        final requestPayload = Uint8List.fromList(
          utf8.encode('P' * (40 * 1024)),
        );
        final unconsumedController = StreamController<Uint8List>();
        addTearDown(() {
          unawaited(unconsumedController.close());
        });
        final dio1 = Dio();
        dio1.httpClientAdapter = _Adapter((options, requestStream) async {
          if (requestStream != null) {
            await requestStream.drain<void>();
          }
          return ResponseBody(
            unconsumedController.stream,
            200,
            headers: {
              Headers.contentTypeHeader: ['text/plain'],
            },
          );
        });
        installHttpDiagnostics(dio1);

        final res1 = await dio1.post<ResponseBody>(
          'https://service.example/stream-unconsumed',
          data: Stream.fromIterable([requestPayload]),
          options: Options(
            responseType: ResponseType.stream,
            contentType: 'text/plain',
            headers: {Headers.contentLengthHeader: requestPayload.length},
          ),
        );
        expect(res1.statusCode, 200);
        expect(
          diagnosticCurrentGlobalBufferBytesForTesting,
          requestPayload.length,
        );

        dio1.close(force: true);
        expect(diagnosticCurrentGlobalBufferBytesForTesting, 0);
        await waitForPendingHttpDiagnostics();
        final closedRecord = records.singleWhere(
          (r) =>
              r['event'] == 'http.exchange_failed' &&
              (((r['attrs'] as Map)['details'] as Map)['request'] as Map)['url']
                  .toString()
                  .endsWith('/stream-unconsumed'),
        );
        final closedReq =
            ((closedRecord['attrs'] as Map)['details'] as Map)['request']
                as Map;
        expect(closedReq['complete'], isFalse);
        expect(closedReq['incomplete_reason'], 'capture_buffer_disposed');
        expect(closedReq['byte_length'], requestPayload.length);

        // 2. GET 流式响应消费了部分 chunk 后未 cancel，close(force: true) 立即释放全局预算。
        final partialController = StreamController<Uint8List>();
        final dio2 = Dio();
        dio2.httpClientAdapter = _Adapter(
          (_, _) async => ResponseBody(
            partialController.stream,
            200,
            headers: {
              Headers.contentTypeHeader: ['text/plain'],
            },
          ),
        );
        installHttpDiagnostics(dio2);

        final res2 = await dio2.get<ResponseBody>(
          'https://service.example/stream-partial',
          options: Options(responseType: ResponseType.stream),
        );
        final firstChunkSeen = Completer<void>();
        final sub = res2.data!.stream.listen((_) {
          if (!firstChunkSeen.isCompleted) firstChunkSeen.complete();
        });
        addTearDown(() {
          unawaited(sub.cancel());
          unawaited(partialController.close());
        });
        partialController.add(
          Uint8List.fromList(utf8.encode('R' * (20 * 1024))),
        );
        await firstChunkSeen.future;
        expect(diagnosticCurrentGlobalBufferBytesForTesting, 20 * 1024);

        dio2.close(force: true);
        expect(diagnosticCurrentGlobalBufferBytesForTesting, 0);
        await waitForPendingHttpDiagnostics();

        // 3. CancelToken 在返回未消费流后触发取消，自动释放全局缓冲预算。
        final cancelController = StreamController<Uint8List>();
        addTearDown(() {
          unawaited(cancelController.close());
        });
        final dio3 = Dio();
        dio3.httpClientAdapter = _Adapter((options, requestStream) async {
          if (requestStream != null) {
            await requestStream.drain<void>();
          }
          return ResponseBody(
            cancelController.stream,
            200,
            headers: {
              Headers.contentTypeHeader: ['text/plain'],
            },
          );
        });
        installHttpDiagnostics(dio3);
        addTearDown(() => dio3.close(force: true));

        final cancelToken = CancelToken();
        await dio3.post<ResponseBody>(
          'https://service.example/stream-cancel',
          data: Stream.fromIterable([requestPayload]),
          cancelToken: cancelToken,
          options: Options(
            responseType: ResponseType.stream,
            contentType: 'text/plain',
            headers: {Headers.contentLengthHeader: requestPayload.length},
          ),
        );
        expect(
          diagnosticCurrentGlobalBufferBytesForTesting,
          requestPayload.length,
        );
        cancelToken.cancel('abort_unconsumed_stream');
        await Future<void>.delayed(Duration.zero);
        await waitForPendingHttpDiagnostics();
        expect(diagnosticCurrentGlobalBufferBytesForTesting, 0);
      },
    );

    test('AppLog 异步脱敏兜底发生二次异常时回退最小缺口记录且 persistence 不悬空', () async {
      final directory = await Directory.systemTemp.createTemp(
        'applog-fallback-err-',
      );
      addTearDown(() async {
        await AppLog.resetForTesting();
        await directory.delete(recursive: true);
      });
      await AppLog.initialize(directory: directory);
      AppLog.recordListenerForTesting = null;
      AppLog.forceAsyncRedactionForTesting = true;
      AppLog.asyncFallbackStackRedactorForTesting = (_) =>
          throw StateError('synthetic fallback redactor failure');

      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      final persisted = Completer<bool>();

      await AppLog.logger('test.fallback').operation<void>('op', () async {
        AppLog.writeForTesting(
          'test.fallback',
          AppLogLevel.warning,
          'payload.fallback_double_error',
          fields: {
            'details': {'socket': server},
          },
          stackTrace: StackTrace.fromString(
            '#0 boom (https://service.example/z?token=synthetic-double-fail-secret:9:1)',
          ),
          persistence: persisted,
        );
      });

      expect(await persisted.future, isTrue);
      final snapshot = await AppLog.snapshot();
      final rows = const LineSplitter()
          .convert(snapshot.content)
          .map((line) => jsonDecode(line) as Map<String, dynamic>)
          .toList();
      final completed = rows.singleWhere((r) => r['event'] == 'op.completed');
      final minimalGap = rows.singleWhere(
        (r) => r['event'] == 'payload.fallback_double_error',
      );
      expect(minimalGap['trace_id'], completed['trace_id']);
      expect(minimalGap['span_id'], completed['span_id']);
      final attrs = minimalGap['attrs'] as Map<String, dynamic>;
      expect(attrs.containsKey('stack_trace'), isFalse);
      final capture =
          (attrs['details'] as Map<String, dynamic>)['capture']
              as Map<String, dynamic>;
      expect(capture['complete'], isFalse);
      expect(capture['reason'], 'async_redaction_failed');
      expect(
        jsonEncode(minimalGap),
        isNot(contains('synthetic-double-fail-secret')),
      );
    });

    test('中文 UTF-8 正文在缓冲过载截断落在多字节字符中间时仍按文本脱敏，不退化为未脱敏 base64', () async {
      final directory = await Directory.systemTemp.createTemp(
        'http-utf8-cut-test-',
      );
      addTearDown(() async {
        diagnosticMaxPerBodyBufferBytesForTesting = null;
        await AppLog.resetForTesting();
        await directory.delete(recursive: true);
      });
      await AppLog.initialize(directory: directory);

      // 1. 超过 64 KiB 走附件路径，且预算刻意选在中文 3 字节字符中间。
      final bigJson =
          '{"token":"synthetic-utf8-big-secret","student":"202512340001","text":"${'中' * 35000}"}';
      final bigBytes = utf8.encode(bigJson);
      var bigCut = 70 * 1024;
      while ((bigBytes[bigCut] & 0xC0) != 0x80) {
        bigCut++;
      }
      diagnosticMaxPerBodyBufferBytesForTesting = bigCut;

      final smallJson =
          '{"token":"synthetic-utf8-small-secret","text":"${'汉' * 2000}"}';
      final dio = Dio(BaseOptions(responseType: ResponseType.plain));
      dio.httpClientAdapter = _Adapter(
        (options, _) async => ResponseBody.fromString(
          options.uri.path.endsWith('/big') ? bigJson : smallJson,
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json; charset=utf-8'],
          },
        ),
      );
      installHttpDiagnostics(dio);
      addTearDown(() => dio.close(force: true));

      final bigRes = await dio.get<String>('https://service.example/utf8/big');
      expect(bigRes.data, bigJson);
      await waitForPendingHttpDiagnostics();
      final bigRef =
          httpDiagnosticEvidence(bigRes.requestOptions)!['record_ref']
              as Map<String, Object?>;
      final bigFull = await AppLog.readRecord(bigRef);
      final bigLogged =
          ((bigFull!['attrs'] as Map)['details'] as Map)['response'] as Map;
      expect(bigLogged['complete'], isFalse);
      expect(bigLogged['incomplete_reason'], 'capture_buffer_overflow');
      expect(bigLogged['encoding'], 'utf-8');
      expect(bigLogged.containsKey('body_base64'), isFalse);
      expect(bigLogged['body'], isNot(contains('synthetic-utf8-big-secret')));
      expect(bigLogged['body'], isNot(contains('202512340001')));

      // 2. <= 64 KiB 内联路径截断在多字节字符中间同样按文本脱敏。
      final smallBytes = utf8.encode(smallJson);
      var smallCut = 1024;
      while ((smallBytes[smallCut] & 0xC0) != 0x80) {
        smallCut++;
      }
      diagnosticMaxPerBodyBufferBytesForTesting = smallCut;

      final smallRes = await dio.get<String>(
        'https://service.example/utf8/small',
      );
      expect(smallRes.data, smallJson);
      await waitForPendingHttpDiagnostics();
      final smallRef =
          httpDiagnosticEvidence(smallRes.requestOptions)!['record_ref']
              as Map<String, Object?>;
      final smallFull = await AppLog.readRecord(smallRef);
      final smallLogged =
          ((smallFull!['attrs'] as Map)['details'] as Map)['response'] as Map;
      expect(smallLogged['complete'], isFalse);
      expect(smallLogged['incomplete_reason'], 'capture_buffer_overflow');
      expect(smallLogged['encoding'], 'utf-8');
      expect(smallLogged.containsKey('body_base64'), isFalse);
      expect(
        smallLogged['body'],
        isNot(contains('synthetic-utf8-small-secret')),
      );
      expect(diagnosticCurrentGlobalBufferBytesForTesting, 0);
    });
  });
}

class _Adapter implements HttpClientAdapter {
  _Adapter(this.callback);
  final Future<ResponseBody> Function(RequestOptions, Stream<Uint8List>?)
  callback;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => callback(options, requestStream);

  @override
  void close({bool force = false}) {}
}
