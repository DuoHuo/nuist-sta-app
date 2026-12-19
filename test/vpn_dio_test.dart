import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:asn1lib/asn1lib.dart';
// ignore: depend_on_referenced_packages
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nuist_sta_app/core/auth/aia_trust.dart';
import 'package:nuist_sta_app/core/auth/cas_session.dart';
import 'package:nuist_sta_app/core/auth/passkey_bundle.dart';
import 'package:nuist_sta_app/core/auth/portal_http.dart';
import 'package:nuist_sta_app/core/auth/portal_exceptions.dart';
import 'package:nuist_sta_app/core/auth/campus_transport.dart';
import 'package:nuist_sta_app/core/auth/portal_cookie_manager.dart';
import 'package:nuist_sta_app/core/auth/portal_cookie_store.dart';
import 'package:nuist_sta_app/core/logging/app_log.dart';
import 'package:nuist_sta_app/core/logging/diagnostic_error.dart';
import 'package:nuist_sta_app/core/logging/http_diagnostics.dart';
import 'package:nuist_sta_app/core/network/campus_network_probe.dart';
import 'package:nuist_sta_app/core/network/shared_http_pool.dart';
import 'package:nuist_sta_app/core/network/vpn_dio.dart';
import 'package:nuist_sta_app/core/network/vpn_auth.dart';
import 'package:nuist_sta_app/core/network/vpn_gateway.dart';
import 'package:nuist_sta_app/core/network/vpn_http_adapter.dart';
import 'package:nuist_sta_app/core/network/vpn_log.dart';
import 'package:nuist_sta_app/core/network/vpn_native.dart';
import 'package:nuist_sta_app/core/network/vpn_spa.dart';

class LocalConnector implements VpnConnector {
  int connections = 0;
  bool fail = false;

  @override
  Future<ConnectionTask<Socket>> connect(Uri uri) {
    connections++;
    if (fail) throw const SocketException('模拟 VPN 连接失败');
    return Socket.startConnect(InternetAddress.loopbackIPv4, uri.port);
  }
}

class _CountingDirectPool implements DirectPoolResettable {
  int discards = 0;

  @override
  void discardDirectPool() {
    discards++;
  }
}

class _CountingSharedVpnTransportPool extends SharedVpnTransportPool {
  _CountingSharedVpnTransportPool({required super.owned});

  int directDiscards = 0;

  @override
  void discardDirectPool({bool force = true, int? expectedGeneration}) {
    directDiscards++;
    super.discardDirectPool(
      force: force,
      expectedGeneration: expectedGeneration,
    );
  }
}

class _PortRedirectConnector implements VpnConnector {
  _PortRedirectConnector(this.targetPort, {this.onConnect});
  final int targetPort;
  final void Function()? onConnect;

  @override
  Future<ConnectionTask<Socket>> connect(Uri uri) {
    onConnect?.call();
    return Socket.startConnect(InternetAddress.loopbackIPv4, targetPort);
  }
}

class _ScriptedAdapter implements HttpClientAdapter {
  _ScriptedAdapter(this.respond);
  final Future<ResponseBody> Function(RequestOptions, Stream<Uint8List>?)
  respond;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? stream,
    Future<void>? cancelled,
  ) => respond(options, stream);
  @override
  void close({bool force = false}) {}
}

class _SyntheticAiaCertificate implements X509Certificate {
  _SyntheticAiaCertificate(this.der);
  @override
  final Uint8List der;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RepairCounterTrust extends AiaTrust {
  int repairs = 0;
  @override
  Future<bool> tryRepair(
    String host, {
    FutureOr<HttpClient> Function()? createFetchClient,
  }) async {
    repairs++;
    return true;
  }
}

Uint8List _aiaCertificate(
  Uint8List original, {
  String? issuerUrl,
  DateTime? expires,
}) {
  final certificate = ASN1Parser(original).nextObject() as ASN1Sequence;
  final parsed = certificate.elements.first as ASN1Sequence;
  final tbs = ASN1Sequence();
  for (final element in parsed.elements) {
    tbs.add(element);
  }
  final offset = tbs.elements.first.tag == 0xa0 ? 1 : 0;
  // 合成非自签证书的名称，仅供缓存/拒绝路径测试，不用于建立真实信任。
  tbs.elements[offset + 4] = ASN1Sequence()
    ..add(
      ASN1Set()..add(
        ASN1Sequence()
          ..add(ASN1ObjectIdentifier.fromComponentString('2.5.4.3'))
          ..add(ASN1UTF8String('Synthetic Intermediate')),
      ),
    );
  if (expires != null) {
    tbs.elements[offset + 3] = ASN1Sequence()
      ..add(ASN1UtcTime(DateTime.utc(2020)))
      ..add(ASN1UtcTime(expires));
  }
  if (issuerUrl != null) {
    final extension = ASN1Sequence()
      ..add(ASN1ObjectIdentifier.fromComponentString('1.3.6.1.5.5.7.1.1'))
      ..add(
        ASN1OctetString(
          (ASN1Sequence()..add(
                ASN1Sequence()
                  ..add(
                    ASN1ObjectIdentifier.fromComponentString(
                      '1.3.6.1.5.5.7.48.2',
                    ),
                  )
                  ..add(ASN1OctetString(ascii.encode(issuerUrl), tag: 0x86)),
              ))
              .encodedBytes,
        ),
      );
    tbs.add(ASN1Sequence(tag: 0xa3)..add(ASN1Sequence()..add(extension)));
  }
  return (ASN1Sequence()
        ..add(tbs)
        ..add(certificate.elements[1])
        ..add(certificate.elements[2]))
      .encodedBytes;
}

class LocalSessionConnector extends LocalConnector
    implements VpnSessionConnector {
  @override
  int? sessionId = 1;
}

VpnSession _testSession(int id) => VpnSession(
  engineId: id,
  proxyPort: 0,
  establishedAt: DateTime(2026),
  generation: id,
);

class ChangingPreparedConnector extends LocalSessionConnector
    implements VpnPreparedConnector {
  @override
  Future<VpnSession> prepare() async {
    final locked = _testSession(sessionId!);
    scheduleMicrotask(() => sessionId = locked.engineId + 1);
    return locked;
  }
}

class DrainingDuringPreparationGateway extends VpnGateway {
  DrainingDuringPreparationGateway({
    required super.native,
    required super.auth,
  });
  bool first = true;
  @override
  Future<VpnSession> prepare() async {
    final locked = await super.prepare();
    if (first) {
      first = false;
      await onNativeEvent({
        'engineId': locked.engineId,
        'event': 'draining',
        'reason': 'receive_terminal',
      });
    }
    return locked;
  }
}

class PreparedLocalConnector extends LocalSessionConnector
    implements VpnPreparedConnector {
  int preparations = 0;
  @override
  Future<VpnSession> prepare() async {
    preparations++;
    if (preparations == 2) sessionId = 2;
    return _testSession(sessionId!);
  }
}

class WaitingLocalConnector extends LocalSessionConnector
    implements VpnPreparedConnector {
  final entered = Completer<void>();
  final ready = Completer<void>();
  @override
  Future<VpnSession> prepare() {
    if (!entered.isCompleted) entered.complete();
    return ready.future.then((_) => _testSession(sessionId!));
  }
}

class FakeNative extends VpnNative {
  FakeNative(this.port);
  final int port;
  final controller = StreamController<Map<String, dynamic>>.broadcast(
    sync: true,
  );
  @override
  Stream<Map<String, dynamic>> get events => controller.stream;
  int starts = 0;
  int probes = 0;
  int reservations = 0;
  final stopped = <int>[];
  Completer<void>? startGate;
  bool healthy = true;
  @override
  Future<Map<String, dynamic>> call(Map<String, dynamic> request) async {
    switch (request['method']) {
      case 'version':
        return {'abi': 2};
      case 'prepareStart':
        return {'startId': ++reservations};
      case 'cancelStart':
        return {};
      case 'start':
        final id = ++starts;
        await startGate?.future;
        return {'engineId': id, 'proxyPort': port, 'virtualIp': '10.0.0.2'};
      case 'probe':
        probes++;
        return {'alive': true, 'healthy': healthy};
      case 'stop':
        stopped.add(request['id'] as int);
        return {};
      default:
        throw StateError('未知测试操作');
    }
  }
}

class FakeAuth extends VpnAuth {
  int logins = 0;
  bool fail = false;
  Completer<void>? obtainGate;
  @override
  Future<VpnCredentials> obtain() async {
    logins++;
    await obtainGate?.future;
    if (fail) throw const SocketException('合成认证连接失败');
    return const VpnCredentials(
      host: 'campus.test',
      port: 443,
      user: 'synthetic',
      token: 'test-token',
    );
  }

  @override
  Future<void> register(String virtualIp, String gateway) async {}
}

class ConnectProxy {
  final sockets = <Socket>[];
  late HttpServer server;
  int connects = 0;
  int proxyRequests = 0;
  int authorizationHeaders = 0;
  int? rejectOnceStatus;
  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      if (request.headers.value('proxy-authorization') != null) {
        authorizationHeaders++;
      }
      if (request.method != 'CONNECT') {
        request.response.statusCode = 405;
        await request.response.close();
        return;
      }
      proxyRequests++;
      final rejection = rejectOnceStatus;
      rejectOnceStatus = null;
      if (rejection != null) {
        final rejected = await request.response.detachSocket(
          writeHeaders: false,
        );
        sockets.add(rejected);
        rejected.write(
          'HTTP/1.1 $rejection Proxy Failure\r\nContent-Length: 0\r\n\r\n',
        );
        await rejected.flush();
        rejected.destroy();
        return;
      }
      connects++;
      final port = int.parse(request.headers.value('host')!.split(':').last);
      final remote = await Socket.connect(InternetAddress.loopbackIPv4, port);
      final local = await request.response.detachSocket(writeHeaders: false);
      sockets.addAll([local, remote]);
      local.write('HTTP/1.1 200 Connection Established\r\n\r\n');
      await local.flush();
      local.listen(
        remote.add,
        onError: (_) => remote.destroy(),
        onDone: () => remote.close(),
      );
      remote.listen(
        local.add,
        onError: (_) => local.destroy(),
        onDone: () => local.close(),
      );
    });
  }

  Future<void> close() async {
    for (final socket in sockets) {
      socket.destroy();
    }
    await server.close(force: true);
  }
}

class RecoverableLocalConnector extends LocalSessionConnector
    implements VpnRecoverableConnector {
  final invalidated = <int>[];
  Completer<void>? replayGate;
  Completer<void>? replayEntered;
  @override
  Future<VpnSession> prepare() async {
    sessionId ??= invalidated.length + 1;
    if (invalidated.isNotEmpty && replayGate != null) {
      if (replayEntered?.isCompleted == false) replayEntered!.complete();
      await replayGate!.future;
    }
    return _testSession(sessionId!);
  }

  @override
  Future<void> invalidate(
    int engineId, {
    String reason = 'transport_failed',
  }) async {
    invalidated.add(engineId);
    if (sessionId == engineId) sessionId = null;
  }
}

List<int> pem(String label, List<int> bytes) => utf8.encode(
  '-----BEGIN $label-----\n${base64Encode(bytes)}\n-----END $label-----\n',
);

void main() {
  group('AIA 缓存与预补链', () {
    test('补链成功仍握手失败时同一请求最多重试一次，不重放更多POST', () async {
      final trust = _RepairCounterTrust();
      var requests = 0;
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (options, handler) {
              requests++;
              handler.reject(
                DioException(
                  requestOptions: options,
                  error: const HandshakeException('合成不完整链仍验证失败'),
                  type: DioExceptionType.connectionError,
                ),
                true,
              );
            },
          ),
        );
      try {
        await expectLater(
          PortalHttp(
            dio,
            trust: trust,
          ).post(Uri.parse('https://synthetic.test/'), data: 'read-only-query'),
          throwsA(isA<PortalNetworkError>()),
        );
        expect(requests, 2);
        expect(trust.repairs, 1);
      } finally {
        dio.close(force: true);
      }
    });
    test('坏AIA长度字段安全拒绝，合法URI仍可解析', () {
      final prefix = [
        0x06,
        0x08,
        0x2b,
        0x06,
        0x01,
        0x05,
        0x05,
        0x07,
        0x30,
        0x02,
        0x86,
      ];
      for (final suffix in [
        [0x84],
        [0x80],
        [0x85, 1, 2, 3, 4, 5],
        [0x82, 0xff],
      ]) {
        expect(
          AiaTrust.caIssuersUrlForTesting(
            Uint8List.fromList([...prefix, ...suffix]),
          ),
          isNull,
        );
      }
      final uri = ascii.encode('http://127.0.0.1/issuer.der');
      expect(
        AiaTrust.caIssuersUrlForTesting(
          Uint8List.fromList([...prefix, uri.length, ...uri]),
        ),
        'http://127.0.0.1/issuer.der',
      );
    });

    test('同主机并发补链合流，同叶子新握手失败可重新取证书，过期issuer不加入信任', () async {
      final original = await File('test/fixtures/vpn/certificate.der')
          .readAsBytes();
      final issuer = _aiaCertificate(original, expires: DateTime.utc(2021));
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var requests = 0;
      final gate = Completer<void>();
      server.listen((request) async {
        requests++;
        await gate.future;
        request.response.add(issuer);
        await request.response.close();
      });
      final leaf = _SyntheticAiaCertificate(
        _aiaCertificate(
          original,
          issuerUrl: 'http://127.0.0.1:${server.port}/issuer.der',
        ),
      );
      final trust = AiaTrust(withTrustedRoots: false);
      try {
        expect(trust.onBadCertificate(leaf, 'synthetic.test', 443), isFalse);
        final first = trust.tryRepair(
          'synthetic.test',
          createFetchClient: () => HttpClient()..findProxy = (_) => 'DIRECT',
        );
        final second = trust.tryRepair('synthetic.test');
        expect(second, same(first));
        await Future<void>.delayed(const Duration(milliseconds: 20));
        gate.complete();
        expect(await first, isFalse, reason: '过期证书不可加入信任');
        expect(requests, 1);
        trust.onBadCertificate(leaf, 'synthetic.test', 443);
        expect(
          await trust.tryRepair(
            'synthetic.test',
            createFetchClient: () => HttpClient()..findProxy = (_) => 'DIRECT',
          ),
          isFalse,
        );
        expect(requests, 2, reason: '下一次同叶子失败允许重新下载');
      } finally {
        if (!gate.isCompleted) gate.complete();
        await server.close(force: true);
      }
    });

    test('缓存证书到期重建上下文，根证书缓存不导入；预探测不发送HTTP正文', () async {
      final original = await File('test/fixtures/vpn/certificate.der')
          .readAsBytes();
      final key = await File('test/fixtures/vpn/private_key.der').readAsBytes();
      final directory = await Directory.systemTemp.createTemp('aia_test');
      var now = DateTime.utc(2026, 11, 17);
      final intermediate = _aiaCertificate(
        original,
        expires: DateTime.utc(2027),
      );
      await File('${directory.path}/issuer.der').writeAsBytes(intermediate);
      final trust = AiaTrust(
        withTrustedRoots: false,
        now: () => now,
        resolveCacheDir: () async => directory,
      );
      final before = trust.context;
      await trust.preload();
      expect(trust.context, same(before));
      now = DateTime.utc(2028);
      await trust.preload();
      expect(trust.context, isNot(same(before)));
      expect(await File('${directory.path}/issuer.der').exists(), isFalse);
      await File('${directory.path}/root.der').writeAsBytes(original);
      final cold = AiaTrust(
        withTrustedRoots: false,
        resolveCacheDir: () async => directory,
      );
      await cold.preload();
      expect(await File('${directory.path}/root.der').exists(), isFalse);
      final https = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        SecurityContext()
          ..useCertificateChainBytes(pem('CERTIFICATE', original))
          ..usePrivateKeyBytes(pem('PRIVATE KEY', key)),
      );
      var requests = 0;
      https.listen((request) async {
        requests++;
        await request.response.close();
      }, onError: (_) {});
      try {
        final probe = AiaTrust(withTrustedRoots: false);
        expect(
          await probe.prepareHost(
            Uri.parse('https://127.0.0.1:${https.port}/'),
          ),
          isFalse,
        );
        expect(requests, 0, reason: '预探测不能发送业务HTTP或凭据');
        final localConnector = LocalConnector();
        final routed = VpnHttpClientAdapter(
          connector: localConnector,
          detectCampusNetwork: () async => CampusNetworkState.offCampus,
          securityContextProvider: () => probe.context,
          createHttpClient: probe.createHttpClient,
          onBadCertificate: probe.onBadCertificate,
        );
        try {
          await probe.prepareHost(
            Uri.parse('https://campus.test:${https.port}/'),
            createProbeClient: routed.createPreparationClient,
            createFetchClient: routed.createPreparationClient,
          );
          expect(localConnector.connections, 1, reason: '未知/校外预补仍走原VPN连接工厂');
          expect(requests, 0);
        } finally {
          routed.close(force: true);
        }
      } finally {
        await https.close(force: true);
        await directory.delete(recursive: true);
      }
    });
  });
  test('原生错误保留阶段、系统类别和底层原因且兼容 SocketException', () {
    final error = VpnNativeException.fromResponse({
      'ok': false,
      'error': '合成握手失败',
      'diagnostic': {
        'code': 'native_start_failed',
        'stage': 'TLS',
        'native_kind': 'InvalidData',
        'causes': ['合成证书验证失败'],
      },
    }, method: 'start');
    expect(error, isA<SocketException>());
    expect(error.message, '合成握手失败');
    expect(error.diagnosticContext['native_stage'], 'tls');
    expect(error.diagnosticContext['native_kind'], 'InvalidData');
    expect(error.cause.toString(), '合成证书验证失败');
    final legacy = VpnNativeException.fromResponse({
      'error': '旧版错误',
    }, method: 'open');
    expect(legacy.diagnosticContext['native_diagnostics_available'], isFalse);
  });
  late HttpServer server;
  late LocalConnector connector;
  late Dio client;
  late Uri url;
  late int requests;
  late int responseStatus;
  late List<Map<String, Object?>> logRecords;

  setUp(() async {
    logRecords = [];
    AppLog.recordListenerForTesting = logRecords.add;
    requests = 0;
    responseStatus = 200;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      requests++;
      final body = await request.fold<List<int>>([], (a, b) => a..addAll(b));
      request.response.headers.contentType = ContentType.json;
      request.response.statusCode = responseStatus;
      request.response.write(
        jsonEncode({
          'method': request.method,
          'body': utf8.decode(body),
          'host': request.headers.host,
          'forceVpn': request.headers.value('forceVpn'),
        }),
      );
      await request.response.close();
    });
    url = Uri.parse('http://127.0.0.1:${server.port}/');
    connector = LocalConnector();
    client = vpnDio(connector: connector);
  });

  tearDown(() async {
    AppLog.recordListenerForTesting = null;
    client.close(force: true);
    await server.close(force: true);
  });

  test('未知环境使用 VPN，保留 JSON、表单与下载语义', () async {
    final json = await client.postUri<Map<String, dynamic>>(
      url,
      data: {'message': '校园'},
    );
    expect(json.data!['body'], '{"message":"校园"}');
    final form = await client.postUri<Map<String, dynamic>>(
      url,
      data: FormData.fromMap({'token': 'synthetic'}),
    );
    expect(form.data!['body'], contains('name="token"'));
    expect(form.data!['body'], contains('synthetic'));
    final dir = await Directory.systemTemp.createTemp('vpn-dio-');
    try {
      final path = '${dir.path}/response.json';
      await client.downloadUri(url, path);
      expect(jsonDecode(await File(path).readAsString())['method'], 'GET');
    } finally {
      await dir.delete(recursive: true);
    }
    expect(connector.connections, greaterThan(0));
  });

  test('VPN 日志与完整HTTP原文关联且凭据被脱敏', () async {
    final messages = <String>[];
    await client.postUri(
      url.replace(path: '/private-student', query: 'ticket=secret-ticket'),
      data: {'token': 'secret-token'},
    );
    final requests = logRecords
        .where((record) => record['scope'] == 'core.network.vpn')
        .where((record) => '${record['event']}'.startsWith('http.'))
        .toList();
    expect(requests, hasLength(2));
    final completed = requests.last;
    final attrs = (completed['attrs'] as Map).cast<String, Object?>();
    expect(completed['event'], 'http.completed');
    expect(attrs['route'], 'VPN');
    expect(attrs['status_code'], 200);
    expect(attrs['request_id'], (requests.first['attrs'] as Map)['request_id']);
    final exchange = logRecords.singleWhere(
      (record) => record['event'] == 'http.exchange',
    );
    expect(exchange['trace_id'], completed['trace_id']);
    expect((exchange['attrs'] as Map)['request_id'], attrs['request_id']);
    final logs = jsonEncode(logRecords);
    expect(logs, contains('private-student'));
    for (final secret in ['secret-ticket', 'secret-token']) {
      expect(logs, isNot(contains(secret)));
    }
    messages.clear();
    final previousLogger = portalLogger;
    portalLogger = messages.add;
    try {
      client.interceptors.add(PortalCookieManager(CookieJar()));
      await PortalHttp(client).get(
        url.replace(path: '/private-student', query: 'ticket=secret-ticket'),
      );
      final portalLogs = messages.join('\n');
      expect(portalLogs, isEmpty);
      expect(jsonEncode(logRecords), contains('private-student'));
      expect(jsonEncode(logRecords), isNot(contains('secret-ticket')));
    } finally {
      portalLogger = previousLogger;
    }
  });

  test('并发请求日志能按编号对应，重用 RequestOptions 也分配新编号', () async {
    CampusTransport.fromDio(client);
    client.interceptors.add(PortalCookieManager(CookieJar()));
    await Future.wait([
      client.getUri(url),
      client.postUri(url, data: 'synthetic'),
    ]);
    final starts = logRecords
        .where((record) => record['event'] == 'http.started')
        .toList();
    expect(starts, hasLength(2));
    final ids = {
      for (final start in starts) (start['attrs'] as Map)['request_id'],
    };
    expect(ids, hasLength(2));
    for (final id in ids) {
      final lines = logRecords
          .where((record) => record['scope'] == 'core.network.vpn')
          .where((record) => (record['attrs'] as Map?)?['request_id'] == id)
          .toList();
      expect(lines, hasLength(2));
      expect(lines.last['event'], 'http.completed');
      expect((lines.last['attrs'] as Map)['status_code'], 200);
      expect((lines.last['attrs'] as Map)['preparation_ms'], isA<int>());
    }
    logRecords.clear();
    final options = RequestOptions(path: url.toString());
    await client.fetch<dynamic>(options);
    await client.fetch<dynamic>(options);
    final reused = logRecords
        .where((record) => record['event'] == 'http.started')
        .toList();
    expect(reused, hasLength(2));
    expect(
      (reused.first['attrs'] as Map)['request_id'],
      isNot((reused.last['attrs'] as Map)['request_id']),
    );
  });

  test('403 与 500 保留状态码，传输失败只输出一次请求结果', () async {
    final messages = <String>[];
    final previousLogger = portalLogger;
    portalLogger = messages.add;
    try {
      client.interceptors.add(PortalCookieManager(CookieJar()));
      responseStatus = 403;
      expect((await PortalHttp(client).get(url)).statusCode, 403);
      expect(
        logRecords.where(
          (record) =>
              record['event'] == 'http.completed' &&
              (record['attrs'] as Map)['status_code'] == 403,
        ),
        hasLength(1),
      );
      messages.clear();
      logRecords.clear();
      responseStatus = 500;
      await expectLater(
        PortalHttp(client).get(url),
        throwsA(
          isA<DiagnosticException>().having(
            (error) => error.code,
            'code',
            'http_status_rejected',
          ),
        ),
      );
      expect(
        logRecords.where(
          (record) =>
              record['event'] == 'http.failed' &&
              (record['attrs'] as Map)['status_code'] == 500,
        ),
        hasLength(1),
      );
      messages.clear();
      logRecords.clear();
      connector.fail = true;
      (unwrapHttpDiagnostics(client.httpClientAdapter) as VpnHttpClientAdapter)
          .resetClients();
      await expectLater(
        PortalHttp(client).get(url),
        throwsA(isA<PortalNetworkError>()),
      );
      final requestLines = logRecords
          .where((record) => record['scope'] == 'core.network.vpn')
          .where((record) => '${record['event']}'.startsWith('http.'))
          .toList();
      expect(requestLines, hasLength(2));
      expect(requestLines.last['event'], 'http.failed');
      expect(
        (requestLines.last['attrs'] as Map)['error_kind'],
        'connection_error',
      );
    } finally {
      portalLogger = previousLogger;
    }
  });

  test('内部快速步骤不刷屏，等待与超时仍可定位且不展开异常', () {
    fakeAsync((async) {
      var fastDone = false;
      vpnStage('快速步骤', () async {}).then((_) => fastDone = true);
      async.flushMicrotasks();
      expect(fastDone, isTrue);
      expect(logRecords, isEmpty);

      final gate = Completer<void>();
      var waitingDone = false;
      vpnStage('测试等待', () => gate.future).then((_) => waitingDone = true);
      async.elapse(const Duration(seconds: 5));
      expect(logRecords.single['event'], 'stage.waiting');
      gate.complete();
      async.flushMicrotasks();
      expect(waitingDone, isTrue);
      expect(logRecords.last['event'], 'stage.completed');
      expect(
        (logRecords.first['attrs'] as Map)['stage_id'],
        (logRecords.last['attrs'] as Map)['stage_id'],
      );

      logRecords.clear();
      Object? caught;
      vpnStage<void>(
        '测试超时',
        () => Completer<void>().future,
        timeout: const Duration(milliseconds: 10),
      ).catchError((Object error) {
        caught = error;
      });
      async.elapse(const Duration(milliseconds: 10));
      expect(caught, isA<TimeoutException>());
      expect(logRecords.single['event'], 'stage.failed');
      expect((logRecords.single['attrs'] as Map)['error_kind'], 'timeout');
    });
  });

  test('直连与强制 VPN 的连接池隔离，单次参数不影响其他请求', () async {
    client.close(force: true);
    client = vpnDio(
      connector: connector,
      detectCampusNetwork: () async => CampusNetworkState.onCampus,
    );
    await client.getUri(url);
    expect(connector.connections, 0);
    final forced = await client.getUri<Map<String, dynamic>>(
      url,
      options: Options(extra: {forceVpnKey: true}),
    );
    expect(connector.connections, 1);
    expect(forced.data!['forceVpn'], isNull);
    await client.getUri(url);
    expect(connector.connections, 1);
    (unwrapHttpDiagnostics(client.httpClientAdapter) as VpnHttpClientAdapter)
        .resetClients();
    await client.getUri(url, options: Options(extra: {forceVpnKey: true}));
    expect(connector.connections, 2);
  });

  test('客户端强制参数可覆盖，强制模式不执行校园网检测', () async {
    client.close(force: true);
    var detections = 0;
    client = vpnDio(
      connector: connector,
      forceVpn: true,
      detectCampusNetwork: () async {
        detections++;
        return CampusNetworkState.onCampus;
      },
    );
    await client.getUri(url);
    expect(detections, 0);
    expect(connector.connections, 1);
    await client.getUri(url, options: Options(extra: {forceVpnKey: false}));
    expect(detections, 1);
    expect(connector.connections, 1);
  });

  test('隧道变化后同一客户端丢弃旧连接池并重新建连', () async {
    client.close(force: true);
    final session = LocalSessionConnector();
    client = vpnDio(connector: session, forceVpn: true);
    await client.getUri(url);
    expect(session.connections, 1);
    session.sessionId = 2;
    await client.getUri(url);
    expect(session.connections, 2);
    expect(requests, 2);
  });

  test('缓存 HTTP 连接复用前也等待准备，恢复换代后旧池不再发送请求', () async {
    client.close(force: true);
    final session = PreparedLocalConnector();
    client = vpnDio(connector: session, forceVpn: true);
    await client.getUri(url);
    await client.getUri(url);
    expect(session.preparations, 2);
    expect(session.connections, 2);
    expect(requests, 2);
  });

  test('等待共享恢复时取消一个 HTTP 请求，其余消费者完成且不重放请求', () async {
    client.close(force: true);
    final session = WaitingLocalConnector();
    client = vpnDio(connector: session, forceVpn: true);
    final token = CancelToken();
    final cancelled = client.getUri(url, cancelToken: token);
    final rejection = expectLater(
      cancelled,
      throwsA(
        isA<DioException>().having(
          (error) => error.type,
          'type',
          DioExceptionType.cancel,
        ),
      ),
    );
    final retained = client.getUri(url);
    await session.entered.future;
    token.cancel();
    await rejection;
    expect(session.connections, 0);
    expect(requests, 0);
    session.ready.complete();
    await retained;
    expect(session.connections, 1);
    expect(requests, 1);
  });

  test('强制 VPN 失败不直连、不重放 POST', () async {
    connector.fail = true;
    await expectLater(
      client.postUri(
        url,
        data: '不得重放',
        options: Options(extra: {forceVpnKey: true}),
      ),
      throwsA(isA<DioException>()),
    );
    expect(requests, 0);
    expect(connector.connections, 1);
  });

  test('校园网检测等待期间取消请求不会建立连接', () async {
    client.close(force: true);
    final detector = Completer<CampusNetworkState>();
    client = vpnDio(
      connector: connector,
      detectCampusNetwork: () => detector.future,
    );
    final token = CancelToken();
    final request = client.getUri(url, cancelToken: token);
    await Future<void>.delayed(Duration.zero);
    token.cancel();
    await expectLater(
      request,
      throwsA(
        isA<DioException>().having(
          (e) => e.type,
          'type',
          DioExceptionType.cancel,
        ),
      ),
    );
    detector.complete(CampusNetworkState.offCampus);
    await Future<void>.delayed(Duration.zero);
    expect(connector.connections, 0);
  });

  test('VPN 内层 HTTPS 对原始域名校验证书，拒绝错误证书', () async {
    // 仅限本地测试的合成证书和私钥，不对应任何真实服务。
    final certificate = await File('test/fixtures/vpn/certificate.der')
        .readAsBytes();
    final key = await File('test/fixtures/vpn/private_key.der').readAsBytes();
    final serverContext = SecurityContext()
      ..useCertificateChainBytes(pem('CERTIFICATE', certificate))
      ..usePrivateKeyBytes(pem('PRIVATE KEY', key));
    final https = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      serverContext,
    );
    https.listen((request) async {
      request.response.write(request.headers.host);
      await request.response.close();
    }, onError: (_) {});
    final trust = AiaTrust(withTrustedRoots: false);
    trust.context.setTrustedCertificatesBytes(pem('CERTIFICATE', certificate));
    final proxy = ConnectProxy();
    await proxy.start();
    final native = FakeNative(proxy.server.port);
    final gateway = VpnGateway(native: native, auth: FakeAuth());
    final secureClient = vpnDio(
      connector: gateway,
      securityContext: trust.context,
      onBadCertificate: trust.onBadCertificate,
    );
    try {
      final response = await secureClient.get<String>(
        'https://campus.test:${https.port}/',
      );
      expect(response.data, 'campus.test');
      await expectLater(
        PortalHttp(secureClient)
            .get(Uri.parse('https://wrong.test:${https.port}/')),
        throwsA(isA<PortalNetworkError>()),
      );
      expect(gateway.sessionId, 1);
      expect(native.stopped, isEmpty);
      expect(native.starts, 1);
    } finally {
      secureClient.close(force: true);
      await gateway.dispose();
      await native.controller.close();
      await proxy.close();
      await https.close(force: true);
    }
  });

  test('SPA 与 Python PoC 的固定向量一致', () {
    final encoded = VpnSpa.encode(
      '202512340001',
      salt: Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8]),
      timestamp: 1700000000,
      randomValue: '1043321819600133',
    );
    expect(
      ascii.decode(encoded),
      '8BAgMEBQYHCP+okvuIjojwJJtyRtVHdFsa7VNrRHNUnv1POq3fPGbt1mhnRIF7dsBRLDWoWA914s7ddaXLtfkLKZ/DmJENWKy93v10iYs0iVIIqmmHrOGEi1WWrxGvG/ODTu7t4O0QL4pAZd03C4zRP/BjOEMoRh0CJeTC03PK1vzs4gVyAr6jx45g5ru8sxrtHkNfTfz3vs',
    );
  });

  test('常驻CONNECT代理HTTP转发可复用连接池，免口令建连且保留代理拒绝状态码', () async {
    final proxy = ConnectProxy();
    await proxy.start();
    final native = FakeNative(proxy.server.port);
    final gateway = VpnGateway(native: native, auth: FakeAuth());
    final proxied = vpnDio(connector: gateway);
    try {
      expect(
        (await proxied.getUri<Map<String, dynamic>>(
          url.replace(host: 'campus.test'),
        )).data!['method'],
        'GET',
      );
      await proxied.getUri(url.replace(host: 'campus.test'));
      expect(proxy.connects, 1);
      expect(proxy.authorizationHeaders, 0, reason: '本机回环代理不设口令');
      proxy.rejectOnceStatus = 503;
      final rejected = await connectVpnProxy(
        VpnSession(
          engineId: 1,
          proxyPort: proxy.server.port,
          establishedAt: DateTime.now(),
          generation: 1,
        ),
        url.replace(host: 'campus.test'),
      );
      await expectLater(
        rejected.socket,
        throwsA(
          isA<VpnProxyException>().having((e) => e.statusCode, 'status', 503),
        ),
      );
    } finally {
      proxied.close(force: true);
      await gateway.dispose();
      await native.controller.close();
      await proxy.close();
    }
  });

  test('无状态Dio的默认状态校验允许手动重定向，307保留POST而303清空正文', () async {
    final redirectServer = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    final seen = <String>[];
    redirectServer.listen((request) async {
      final body = await utf8.decoder.bind(request).join();
      seen.add('${request.method}:${request.uri.path}:$body');
      if (request.uri.path == '/307' || request.uri.path == '/303') {
        request.response.statusCode = int.parse(request.uri.path.substring(1));
        request.response.headers.set('location', '/target');
      } else {
        request.response.write('ok');
      }
      await request.response.close();
    });
    final transport = CampusTransport.stateless(dio: Dio());
    final origin = 'http://127.0.0.1:${redirectServer.port}';
    try {
      final preserved = await transport.dio.post<String>(
        '$origin/307',
        data: 'query=one',
      );
      expect(preserved.data, 'ok');
      expect(preserved.redirects, hasLength(1));
      expect(seen, ['POST:/307:query=one', 'POST:/target:query=one']);
      seen.clear();
      await transport.dio.post('$origin/303', data: 'query=two');
      expect(seen, ['POST:/303:query=two', 'GET:/target:']);
    } finally {
      transport.close(force: true);
      await redirectServer.close(force: true);
    }
    final unsafe = Dio()..interceptors.add(PortalCookieManager(CookieJar()));
    expect(() => CampusTransport.stateless(dio: unsafe), throwsArgumentError);
    unsafe.close(force: true);
  });

  test('启动结果前收到原生退出事件时拒绝发布Ready，下一主动请求可恢复', () async {
    final native = FakeNative(0)..startGate = Completer<void>();
    final gateway = VpnGateway(native: native, auth: FakeAuth());
    final rejected = expectLater(
      gateway.prepare(),
      throwsA(isA<SocketException>()),
    );
    while (native.starts == 0) {
      await Future<void>.delayed(Duration.zero);
    }
    await gateway.onNativeEvent({
      'engineId': 1,
      'event': 'exited',
      'reason': 'eof',
    });
    native.startGate!.complete();
    await rejected;
    expect(gateway.state, isA<VpnDisconnected>());
    await gateway.prepare();
    expect(gateway.sessionId, 2);
    expect(native.stopped, contains(1));
    await gateway.dispose();
    await native.controller.close();
  });

  test('AIA补链重试克隆已finalize的FormData，Stream请求不重放', () async {
    final bodies = <String>[];
    final trust = _RepairCounterTrust();
    final mock = Dio()
      ..httpClientAdapter = _ScriptedAdapter((options, stream) async {
        bodies.add(
          utf8.decode(
            await stream!.fold<List<int>>([], (all, part) => all..addAll(part)),
          ),
        );
        if (bodies.length == 1) throw const HandshakeException('合成缺链');
        return ResponseBody.fromString('ok', 200);
      });
    final http = PortalHttp(mock, trust: trust);
    try {
      expect(
        (await http.post(
          Uri.parse('https://synthetic.test/query'),
          data: FormData.fromMap({'query': 'read-only-value'}),
        )).data,
        'ok',
      );
      expect(bodies, hasLength(2));
      expect(bodies[1], bodies[0]);
      expect(RegExp('name="query"').allMatches(bodies[1]), hasLength(1));
      expect(bodies[1], contains('read-only-value'));
      expect(trust.repairs, 1);
    } finally {
      mock.close(force: true);
    }
    var streamCalls = 0;
    final noReplayTrust = _RepairCounterTrust();
    final streamDio = Dio()
      ..httpClientAdapter = _ScriptedAdapter((options, stream) async {
        streamCalls++;
        await stream!.drain<void>();
        throw const HandshakeException('合成Stream缺链');
      });
    try {
      await expectLater(
        PortalHttp(streamDio, trust: noReplayTrust).post(
          Uri.parse('https://synthetic.test/query'),
          data: Stream<Uint8List>.value(Uint8List.fromList([1, 2, 3])),
        ),
        throwsA(isA<PortalNetworkError>()),
      );
      expect(streamCalls, 1);
      expect(noReplayTrust.repairs, 0);
    } finally {
      streamDio.close(force: true);
    }
  });

  test('AIA预探测失败不能缓存，成功后才复用标记', () async {
    final trust = AiaTrust();
    var probes = 0;
    HttpClient failed() {
      probes++;
      return HttpClient()
        ..connectionFactory = (uri, host, port) =>
            throw const SocketException('合成探测失败');
    }

    expect(await trust.prepareHost(url, createProbeClient: failed), isFalse);
    expect(await trust.prepareHost(url, createProbeClient: failed), isFalse);
    expect(probes, 2);
    await trust.prepareHost(
      url,
      createProbeClient: () {
        probes++;
        return HttpClient();
      },
    );
    await trust.prepareHost(url, createProbeClient: failed);
    expect(probes, 3);
    expect(requests, 0);
  });

  test('301/302/303 重定向保持 RFC 方法语义并清理跨跳重放状态', () async {
    for (final code in [301, 302, 303]) {
      for (final method in ['HEAD', 'PUT', 'POST']) {
        if (code == 303 && method == 'POST') continue;
        final seen = <RequestOptions>[];
        bool guard(int? status) => status == 200;
        final dio = Dio()
          ..httpClientAdapter = _ScriptedAdapter((options, stream) async {
            await stream?.drain<void>();
            seen.add(options);
            return options.uri.path == '/start'
                ? ResponseBody.fromString(
                    '',
                    code,
                    headers: {
                      'location': ['/next'],
                    },
                  )
                : ResponseBody.fromString('', 200);
          });
        final transport = CampusTransport.stateless(dio: dio);
        try {
          final result = await transport.dio.request(
            'http://synthetic.test/start',
            data: 'body=kept',
            options: Options(
              method: method,
              extra: {
                '_vpnReplayed': true,
                '_aiaRepaired': true,
                '_redirectValidateStatus': guard,
                'vpnDio.engineId': 77,
              },
            ),
          );
          expect(result.statusCode, 200, reason: '$code $method');
          expect(seen, hasLength(2), reason: '$code $method');
          final expectedGet = code == 303 ? method != 'HEAD' : method == 'POST';
          expect(
            seen[1].method,
            expectedGet ? 'GET' : method,
            reason: '$code $method',
          );
          expect(
            seen[1].data,
            expectedGet ? null : 'body=kept',
            reason: '$code $method',
          );
          for (final key in [
            '_vpnReplayed',
            '_aiaRepaired',
            'vpnDio.engineId',
          ]) {
            expect(
              seen[1].extra.containsKey(key),
              isFalse,
              reason: '$code $method $key',
            );
          }
          expect(seen[1].extra['_redirectValidateStatus'], isNot(same(guard)));
          expect(result.redirects, hasLength(1));
        } finally {
          transport.close(force: true);
        }
      }
    }
  });

  test('非法Location重定向抛出诊断异常并保留原始解析原因', () async {
    final invalidDio = Dio()
      ..httpClientAdapter = _ScriptedAdapter(
        (options, stream) async => ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': ['http://bad.test:invalid/'],
          },
        ),
      );
    final invalid = CampusTransport.stateless(dio: invalidDio);
    try {
      await expectLater(
        invalid.get(Uri.parse('http://synthetic.test/start')),
        throwsA(
          isA<PortalLoginError>()
              .having((e) => e.code, 'code', 'redirect_location_invalid')
              .having((e) => e.cause, 'cause', isA<FormatException>()),
        ),
      );
    } finally {
      invalid.close(force: true);
    }
  });

  test('prepare返回后全局代次变化仍使用锁定会话，未知失败ID不关闭活跃池', () async {
    final changing = ChangingPreparedConnector();
    final atomicClient = vpnDio(connector: changing, forceVpn: true);
    try {
      final first = await atomicClient.getUri(url);
      expect(first.requestOptions.extra['vpnDio.engineId'], 1);
      expect(changing.sessionId, 2);
      final second = await atomicClient.getUri(url);
      expect(second.requestOptions.extra['vpnDio.engineId'], 2);
      expect(changing.connections, 2);
    } finally {
      atomicClient.close(force: true);
    }
    final stable = PreparedLocalConnector();
    final pooled = vpnDio(connector: stable);
    try {
      await pooled.getUri(url);
      final adapter = unwrapHttpDiagnostics(
        pooled.httpClientAdapter,
      ) as VpnHttpClientAdapter;
      adapter.discardVpnPool(null);
      stable.preparations = 2;
      await pooled.getUri(url);
      expect(stable.connections, 1);
    } finally {
      pooled.close(force: true);
    }
  });

  test('prepare之后Draining不能把请求归属转交给新引擎', () async {
    final proxy = ConnectProxy();
    await proxy.start();
    final native = FakeNative(proxy.server.port);
    final gateway = DrainingDuringPreparationGateway(
      native: native,
      auth: FakeAuth(),
    );
    final lockedClient = vpnDio(connector: gateway);
    try {
      final result = await lockedClient.getUri(
        url.replace(host: 'campus.test'),
      );
      expect(result.requestOptions.extra['vpnDio.engineId'], 1);
      expect(native.starts, 1);
      expect(gateway.state, isA<VpnDraining>());
    } finally {
      lockedClient.close(force: true);
      await gateway.dispose();
      await native.controller.close();
      await proxy.close();
    }
  });

  test('CONNECT 502/504/503 不误杀健康隧道', () async {
    for (final status in [502, 504, 503]) {
      final proxy = ConnectProxy()..rejectOnceStatus = status;
      await proxy.start();
      final native = FakeNative(proxy.server.port);
      final gateway = VpnGateway(native: native, auth: FakeAuth());
      final query = vpnDio(connector: gateway);
      try {
        final result = query.getUri(url.replace(host: 'campus.test'));
        await expectLater(
          result,
          throwsA(
            isA<DioException>().having(
              (e) => (e.error as VpnProxyException).statusCode,
              'proxy_status',
              status,
            ),
          ),
        );
        expect(proxy.proxyRequests, 1, reason: 'status=$status');
        expect(gateway.sessionId, 1, reason: 'status=$status');
        expect(native.stopped, isEmpty, reason: 'status=$status');
        expect(native.starts, 1, reason: 'status=$status');
      } finally {
        query.close(force: true);
        await gateway.dispose();
        await native.controller.close();
        await proxy.close();
      }
    }
  });

  test('connectionTimeout也触发唯一一次恢复', () async {
    final proxy = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final sockets = <Socket>[];
    proxy.listen((socket) {
      sockets.add(socket);
      socket.listen((_) {});
    });
    final native = FakeNative(proxy.port);
    final gateway = VpnGateway(native: native, auth: FakeAuth());
    final timed = vpnDio(
      connector: gateway,
      options: BaseOptions(connectTimeout: const Duration(milliseconds: 60)),
    );
    try {
      await expectLater(
        timed.get('http://campus.test/'),
        throwsA(isA<DioException>()),
      );
      expect(native.starts, 2);
      expect(native.stopped, [1, 2]);
    } finally {
      timed.close(force: true);
      await gateway.dispose();
      await native.controller.close();
      for (final socket in sockets) {
        socket.destroy();
      }
      await proxy.close();
    }
  });

  test('重放准备中取消一个请求不取消共享准备或其他请求', () async {
    final failing = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var attempts = 0;
    failing.listen((request) async {
      attempts++;
      if (attempts == 1) {
        (await request.response.detachSocket(writeHeaders: false)).destroy();
      } else {
        request.response.write('retained');
        await request.response.close();
      }
    });
    final shared = RecoverableLocalConnector()
      ..replayGate = Completer<void>()
      ..replayEntered = Completer<void>();
    final replay = vpnDio(connector: shared);
    final token = CancelToken();
    try {
      final cancelled = replay.get<String>(
        'http://127.0.0.1:${failing.port}/',
        cancelToken: token,
      );
      final rejected = expectLater(
        cancelled,
        throwsA(
          isA<DioException>().having(
            (e) => e.type,
            'type',
            DioExceptionType.cancel,
          ),
        ),
      );
      await shared.replayEntered!.future;
      final retained = replay.get<String>('http://127.0.0.1:${failing.port}/');
      token.cancel();
      await rejected.timeout(const Duration(seconds: 1));
      expect(shared.replayGate!.isCompleted, isFalse);
      shared.replayGate!.complete();
      expect((await retained).data, 'retained');
      expect(attempts, 2);
      expect(shared.invalidated, [1]);
    } finally {
      replay.close(force: true);
      await failing.close(force: true);
    }
  });

  test('scheduler_stall保留原生DNS探活机会而不是立即停止引擎', () async {
    final native = FakeNative(0);
    final gateway = VpnGateway(native: native, auth: FakeAuth());
    await gateway.setForeground(false);
    await gateway.prepare();
    await gateway.onNativeEvent({
      'engineId': 1,
      'event': 'unhealthy',
      'reason': 'scheduler_stall',
    });
    expect(gateway.sessionId, 1);
    expect(native.stopped, isEmpty);
    await gateway.onNativeEvent({
      'engineId': 1,
      'event': 'healthy',
      'reason': 'probe_completed',
    });
    expect(gateway.sessionId, 1);
    await gateway.onNativeEvent({
      'engineId': 1,
      'event': 'exited',
      'reason': 'recovery_timeout',
    });
    expect(gateway.state, isA<VpnDisconnected>());
    expect(native.stopped, [1]);
    await gateway.dispose();
    await native.controller.close();
  });

  test('五个并发请求共享启动，网络变化不取消正在建立的隧道', () async {
    final native = FakeNative(0)..startGate = Completer<void>();
    final auth = FakeAuth();
    final gateway = VpnGateway(native: native, auth: auth);
    final waiting = List.generate(5, (_) => gateway.ensureReady());
    while (native.starts == 0) {
      await Future<void>.delayed(Duration.zero);
    }
    final networkChange = gateway.networkChanged();
    native.startGate!.complete();
    await networkChange;
    expect(native.probes, 1);
    final sessions = await Future.wait(waiting);
    expect(auth.logins, 1);
    expect(native.starts, 1);
    expect(
      sessions.every((session) => identical(session, sessions.first)),
      isTrue,
    );
    expect(gateway.state, isA<VpnReady>());
    await gateway.dispose();
    await native.controller.close();
  });

  test('启动超时只拒绝本次等待，主动请求立即重建且迟到结果不恢复旧会话', () async {
    final native = FakeNative(0);
    final auth = FakeAuth()..obtainGate = Completer<void>();
    final gateway = VpnGateway(
      native: native,
      auth: auth,
      startTimeout: const Duration(milliseconds: 50),
    );
    await Future.wait([
      for (var i = 0; i < 3; i++)
        expectLater(gateway.prepare(), throwsA(isA<SocketException>())),
    ]);
    expect(auth.logins, 1);
    auth.obtainGate!.complete();
    await gateway.prepare();
    expect(auth.logins, 2);
    expect(native.starts, 1);
    await gateway.dispose();
    await native.controller.close();
  });

  test('reset不等待卡住的握手，迟到引擎关闭且不清空Cookie', () async {
    final native = FakeNative(0)..startGate = Completer<void>();
    final gateway = VpnGateway(native: native, auth: FakeAuth());
    final rejected = expectLater(
      gateway.prepare(),
      throwsA(isA<SocketException>()),
    );
    while (native.starts == 0) {
      await Future<void>.delayed(Duration.zero);
    }
    await gateway.reset().timeout(const Duration(seconds: 1));
    native.startGate!.complete();
    await rejected;
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(native.stopped, contains(1));
    await gateway.prepare();
    expect(gateway.sessionId, 2);
    await gateway.invalidate(1);
    expect(gateway.sessionId, 2);
    await gateway.dispose();
    await native.controller.close();
  });

  test('原生排空和退出事件推动状态，后台退避不阻挡主动重试', () async {
    final native = FakeNative(0);
    final auth = FakeAuth();
    final gateway = VpnGateway(native: native, auth: auth);
    await gateway.setForeground(false);
    await gateway.prepare();
    await gateway.onNativeEvent({
      'engineId': 1,
      'event': 'draining',
      'reason': 'eof',
    });
    expect(gateway.state, isA<VpnDraining>());
    await gateway.prepare();
    expect(gateway.sessionId, 2);
    expect(native.stopped, isNot(contains(1)));
    await gateway.onNativeEvent({'engineId': 1, 'event': 'exited'});
    expect(gateway.sessionId, 2);
    native.healthy = false;
    await gateway.checkHealth();
    expect(gateway.state, isA<VpnDisconnected>());
    auth.fail = true;
    await expectLater(gateway.prepare(), throwsA(isA<SocketException>()));
    auth.fail = false;
    await gateway.prepare();
    expect(gateway.state, isA<VpnReady>());
    await gateway.dispose();
    await native.controller.close();
  });

  test('真实 Rust FFI 支持多个实例并发调用与错误回调', () async {
    const first = VpnNative();
    const second = VpnNative();
    final versions = await Future.wait([
      first.call({'method': 'version'}),
      second.call({'method': 'version'}),
    ]);
    expect(versions.map((response) => response['abi']), everyElement(2));
    await expectLater(
      first.call({'method': 'start'}),
      throwsA(isA<SocketException>()),
    );
    expect((await second.call({'method': 'version'}))['abi'], 2);
  }, skip: const String.fromEnvironment('VPN_NATIVE_LIBRARY').isEmpty);

  test('VPN 原生主动状态事件广播给所有共享网关订阅者', () async {
    const first = VpnNative();
    const second = VpnNative();
    final firstEvent = first.events.first;
    final secondEvent = second.events.first;
    const event = <String, dynamic>{
      'engineId': 42,
      'event': 'draining',
      'reason': 'remote_fin',
    };

    VpnNative.debugPublishEventForTesting(event);

    expect(await firstEvent, event);
    expect(await secondEvent, event);
  });

  for (final method in ['GET', 'POST', 'WRITE', 'FAIL']) {
    test('VPN断连：$method按幂等声明恢复并最多重放一次', () async {
      final failingServer = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      var attempts = 0;
      failingServer.listen((request) async {
        attempts++;
        if (attempts == 1 || method == 'FAIL') {
          final socket = await request.response.detachSocket(
            writeHeaders: false,
          );
          if (method == 'GET') {
            socket.write(
              'HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\npartial',
            );
            await socket.flush();
          }
          socket.destroy();
        } else {
          request.response.write('recovered');
          await request.response.close();
        }
      });
      final recovering = RecoverableLocalConnector();
      final retryClient = vpnDio(connector: recovering);
      try {
        final result = retryClient.request<String>(
          'http://127.0.0.1:${failingServer.port}/',
          data: method == 'GET' ? null : 'query=data',
          options: Options(
            method: method == 'GET' ? 'GET' : 'POST',
            responseType: ResponseType.plain,
            // 默认幂等重放一次，仅显式标记 idempotent: false 的写请求不重放。
            extra: method == 'WRITE' ? {'idempotent': false} : null,
          ),
        );
        if (method == 'WRITE' || method == 'FAIL') {
          await expectLater(result, throwsA(isA<DioException>()));
          expect(attempts, method == 'WRITE' ? 1 : 2);
        } else {
          expect((await result).data, 'recovered');
          expect(attempts, 2);
        }
        expect(recovering.invalidated, method == 'FAIL' ? [1, 2] : [1]);
      } finally {
        retryClient.close(force: true);
        await failingServer.close(force: true);
      }
    });
  }

  test(
    'Wi-Fi 切流量竞态下直连失败作废探针缓存，默认 POST 切 VPN 重放，显式 idempotent:false 不重放',
    () async {
      final closed = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final unreachableDirectPort = closed.port;
      await closed.close(force: true);

      var vpnConnects = 0;
      final vpnConnector = _PortRedirectConnector(
        server.port,
        onConnect: () => vpnConnects++,
      );

      var probeCalls = 0;
      final probe = CampusNetworkProbe(
        probeRequest: (_, _) async {
          probeCalls++;
          // 首次探测模拟刚切网前的过期校内缓存；失效后重探返回 offCampus。
          return probeCalls == 1
              ? CampusNetworkState.onCampus
              : CampusNetworkState.offCampus;
        },
      );
      addTearDown(probe.dispose);

      final routedClient = vpnDio(connector: vpnConnector, campusProbe: probe);
      addTearDown(() => routedClient.close(force: true));

      // 默认 POST（未设 idempotent）直连建连失败 -> 作废探针 -> 切 VPN 重放一次成功。
      final response = await routedClient.postUri<Map<String, dynamic>>(
        Uri.parse('http://127.0.0.1:$unreachableDirectPort/query'),
        data: 'payload=default-idempotent',
      );
      expect(response.statusCode, 200);
      expect(response.data!['body'], 'payload=default-idempotent');
      expect(probe.networkEpoch, 1);
      expect(probeCalls, 2);
      expect(vpnConnects, 1);

      // 显式 idempotent: false：再次制造过期 onCampus 缓存后直连失败 -> 作废探针但不重放。
      final writeProbe = CampusNetworkProbe(
        probeRequest: (_, _) async => CampusNetworkState.onCampus,
      );
      addTearDown(writeProbe.dispose);
      var writeVpnConnects = 0;
      final writeClient = vpnDio(
        connector: _PortRedirectConnector(
          server.port,
          onConnect: () => writeVpnConnects++,
        ),
        campusProbe: writeProbe,
      );
      addTearDown(() => writeClient.close(force: true));

      await expectLater(
        writeClient.postUri<dynamic>(
          Uri.parse('http://127.0.0.1:$unreachableDirectPort/submit'),
          data: 'write=once',
          options: Options(extra: {'idempotent': false}),
        ),
        throwsA(isA<DioException>()),
      );
      expect(writeProbe.networkEpoch, 1, reason: '非幂等请求直连失败也应作废过期探针缓存');
      expect(writeVpnConnects, 0, reason: '显式 idempotent: false 不得切 VPN 重放');
    },
  );

  test(
    '校内 onCampus 下未绑定统一门户仍拦截抛 PortalCredentialError，普通 mock 连接器兼容直连',
    () async {
      final probe = CampusNetworkProbe(
        probeRequest: (_, _) async => CampusNetworkState.onCampus,
      );
      addTearDown(probe.dispose);

      final unboundGateway = VpnGateway(
        native: FakeNative(server.port),
        auth: VpnAuth(readCredential: () async => null),
        campusNetworkDetector: probe.detect,
      );
      addTearDown(unboundGateway.dispose);

      await expectLater(
        unboundGateway.prepare(),
        throwsA(
          isA<PortalCredentialError>()
              .having((e) => e.code, 'code', 'vpn_credential_missing')
              .having((e) => e.stage, 'stage', 'vpn.credential'),
        ),
      );

      final unboundClient = vpnDio(
        connector: unboundGateway,
        campusProbe: probe,
      );
      addTearDown(() => unboundClient.close(force: true));

      await expectLater(
        unboundClient.getUri<dynamic>(url),
        throwsA(
          isA<DioException>().having(
            (e) => e.error,
            'error',
            isA<PortalCredentialError>()
                .having((e) => e.code, 'code', 'vpn_credential_missing')
                .having((e) => e.stage, 'stage', 'vpn.credential'),
          ),
        ),
      );
      expect(requests, 0, reason: '未绑定门户时不得经校内直连放行业务请求');
      expect(probe.networkEpoch, 0, reason: '未绑定拦截不得误作废探针缓存');

      // 单测中注入的普通 mock connector（未实现 VpnBoundConnector）在 onCampus 下仍可直接直连。
      final mockDirectClient = vpnDio(
        connector: LocalConnector(),
        detectCampusNetwork: () async => CampusNetworkState.onCampus,
      );
      addTearDown(() => mockDirectClient.close(force: true));
      final ok = await mockDirectClient.getUri<Map<String, dynamic>>(url);
      expect(ok.statusCode, 200);
      expect(requests, 1);
    },
  );

  test('stopForDirect 校验会话与在途请求：不取消新建连、不误杀新隧道、存在在途请求时延迟释放', () async {
    final proxy = ConnectProxy();
    await proxy.start();
    addTearDown(proxy.close);

    final requestArrived = Completer<void>();
    final releaseBody = Completer<void>();
    final slowServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => slowServer.close(force: true));
    slowServer.listen((request) async {
      await utf8.decoder.bind(request).join();
      if (!requestArrived.isCompleted) requestArrived.complete();
      await releaseBody.future;
      request.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'ok': true}));
      await request.response.close();
    });

    final native = FakeNative(proxy.server.port)..startGate = Completer<void>();
    addTearDown(native.controller.close);
    final gateway = VpnGateway(native: native, auth: FakeAuth());
    addTearDown(gateway.dispose);

    // 1. 正在 VpnConnecting 建立新隧道时，stopForDirect 不得取消当前启动。
    final starting = gateway.ensureReady();
    await Future<void>.delayed(Duration.zero);
    expect(gateway.state, isA<VpnConnecting>());
    await gateway.stopForDirect();
    expect(gateway.state, isA<VpnConnecting>());
    expect(native.stopped, isEmpty);

    native.startGate!.complete();
    native.startGate = null;
    final session1 = await starting;
    expect(session1.engineId, 1);

    // 2. 重建为 engineId=2 后，迟到的 stopForDirect(expectedEngineId: 1) 不得误杀新隧道。
    await gateway.invalidate(1, reason: 'stale');
    final session2 = await gateway.ensureReady();
    expect(session2.engineId, 2);
    await gateway.stopForDirect(expectedEngineId: 1);
    expect(gateway.state, isA<VpnReady>());
    expect(gateway.sessionId, 2);
    expect(native.stopped, [1]);

    // 3. 存在活跃在途 VPN 请求（含 forceVpn: true / idempotent: false）时不硬切隧道，
    // 待在途请求完整结束归零后再自动释放空闲的旧隧道。
    final vpnClient = vpnDio(connector: gateway, forceVpn: true);
    addTearDown(() => vpnClient.close(force: true));
    final inFlight = vpnClient.postUri<Map<String, dynamic>>(
      Uri.parse('http://campus.test:${slowServer.port}/write'),
      data: 'step=submit',
      options: Options(extra: {'idempotent': false}),
    );
    await requestArrived.future;
    expect(gateway.activeVpnRequests, 1);

    await gateway.stopForDirect(expectedEngineId: 2);
    expect(gateway.state, isA<VpnReady>(), reason: '仍有在途 VPN 请求活跃时不得硬切隧道');
    expect(gateway.sessionId, 2);
    expect(native.stopped, [1]);

    releaseBody.complete();
    final response = await inFlight;
    expect(response.statusCode, 200);
    expect(response.data!['ok'], isTrue);
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(gateway.activeVpnRequests, 0);
    expect(gateway.state, isA<VpnDisconnected>());
    expect(native.stopped, [1, 2]);

    // 4. 在途延迟释放期间若又有新业务调用 ensureReady() 复用该隧道，则请求结束后不再误停。
    final session3 = await gateway.ensureReady();
    expect(session3.engineId, 3);
    gateway.beginVpnRequest();
    await gateway.stopForDirect(expectedEngineId: 3);
    expect(gateway.state, isA<VpnReady>());
    await gateway.ensureReady();
    gateway.endVpnRequest();
    await Future<void>.delayed(Duration.zero);
    expect(gateway.activeVpnRequests, 0);
    expect(gateway.state, isA<VpnReady>());
    expect(gateway.sessionId, 3);
    expect(native.stopped, [1, 2]);
  });

  test('receiveDataWhenStatusError 为 false 且上游返回 500 时归还在途计数并允许释放隧道', () async {
    final proxy = ConnectProxy();
    await proxy.start();
    addTearDown(proxy.close);

    final native = FakeNative(proxy.server.port);
    addTearDown(native.controller.close);
    final gateway = VpnGateway(native: native, auth: FakeAuth());
    addTearDown(gateway.dispose);

    responseStatus = 500;
    final vpnClient = vpnDio(connector: gateway, forceVpn: true);
    addTearDown(() => vpnClient.close(force: true));

    await expectLater(
      vpnClient.getUri<dynamic>(
        url.replace(host: 'campus.test'),
        options: Options(receiveDataWhenStatusError: false),
      ),
      throwsA(
        isA<DioException>()
            .having((e) => e.type, 'type', DioExceptionType.badResponse)
            .having((e) => e.response?.statusCode, 'statusCode', 500),
      ),
    );

    expect(gateway.activeVpnRequests, 0);
    expect(gateway.state, isA<VpnReady>());

    await gateway.stopForDirect(expectedEngineId: gateway.sessionId);
    expect(gateway.state, isA<VpnDisconnected>());
    expect(native.stopped, [1]);
  });

  test('cancelFuture 在 fetch 返回与流监听前取消时归还在途 VPN 请求计数', () async {
    final proxy = ConnectProxy();
    await proxy.start();
    addTearDown(proxy.close);

    final native = FakeNative(proxy.server.port);
    addTearDown(native.controller.close);
    final gateway = VpnGateway(native: native, auth: FakeAuth());
    addTearDown(gateway.dispose);

    final adapter = VpnHttpClientAdapter(connector: gateway, forceVpn: true);
    addTearDown(() => adapter.close(force: true));

    final cancel = Completer<void>();
    final responseBody = await adapter.fetch(
      RequestOptions(path: url.replace(host: 'campus.test').toString()),
      null,
      cancel.future,
    );
    expect(responseBody.statusCode, 200);
    expect(gateway.activeVpnRequests, 1);

    cancel.complete();
    await Future<void>.delayed(Duration.zero);
    expect(gateway.activeVpnRequests, 0);

    await gateway.stopForDirect(expectedEngineId: gateway.sessionId);
    expect(gateway.state, isA<VpnDisconnected>());
    expect(native.stopped, [1]);
  });

  test('单次 direct_transport_failed 仅关闭当前适配器直连池，不清空同进程其他并发适配器直连池', () async {
    final closed = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final unreachableDirectPort = closed.port;
    await closed.close(force: true);

    final concurrentArrived = Completer<void>();
    final releaseConcurrent = Completer<void>();
    final concurrentServer = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    addTearDown(() => concurrentServer.close(force: true));
    concurrentServer.listen((request) async {
      if (!concurrentArrived.isCompleted) concurrentArrived.complete();
      await releaseConcurrent.future;
      request.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'stream': 'intact'}));
      await request.response.close();
    });

    var probeCalls = 0;
    final probe = CampusNetworkProbe(
      probeRequest: (_, _) async {
        probeCalls++;
        return probeCalls == 1
            ? CampusNetworkState.onCampus
            : CampusNetworkState.offCampus;
      },
    );
    addTearDown(probe.dispose);

    final otherPool = _CountingDirectPool();
    probe.attachDirectPool(otherPool);

    final concurrentClient = vpnDio(
      connector: LocalConnector(),
      campusProbe: probe,
    );
    addTearDown(() => concurrentClient.close(force: true));
    final failedClient = vpnDio(
      connector: _PortRedirectConnector(server.port),
      campusProbe: probe,
    );
    addTearDown(() => failedClient.close(force: true));

    // 模块 B 正在执行健康直连请求并进入传输中。
    final concurrentReq = concurrentClient.getUri<Map<String, dynamic>>(
      Uri.parse('http://127.0.0.1:${concurrentServer.port}/healthy'),
    );
    await concurrentArrived.future;

    // 模块 A 触发单次 direct_transport_failed 并重放切 VPN 成功。
    final recovered = await failedClient.getUri<Map<String, dynamic>>(
      Uri.parse('http://127.0.0.1:$unreachableDirectPort/retry'),
    );
    expect(recovered.statusCode, 200);
    expect(probe.networkEpoch, 1);
    expect(
      otherPool.discards,
      0,
      reason: '单请求 direct_transport_failed 不得联动清空全进程其他直连连接池',
    );

    // 模块 B 的并发直连请求不受误伤，正常读完响应。
    releaseConcurrent.complete();
    final healthyResp = await concurrentReq;
    expect(healthyResp.statusCode, 200);
    expect(healthyResp.data!['stream'], 'intact');

    // 真实切网时仍必须统一清空全进程失效直连连接池。
    probe.onConnectivityChanged([ConnectivityResult.mobile]);
    expect(otherPool.discards, 1);
  });

  test('请求准备超时归为网络错误，迟到的准备结果不能发送请求', () async {
    final gate = Completer<void>();
    client.interceptors.add(
      VpnPreparationInterceptor(
        client,
        beforeRequest: () => gate.future,
        timeout: const Duration(milliseconds: 50),
      ),
    );
    await expectLater(
      PortalHttp(client).get(url),
      throwsA(isA<PortalNetworkError>()),
    );
    gate.complete();
    await Future<void>.delayed(Duration.zero);
    expect(requests, 0);
    await client.getUri(url);
    expect(requests, 1);
  });

  test('请求准备期间取消不会发送请求或影响其他客户端', () async {
    final gate = Completer<void>();
    client.interceptors.add(
      VpnPreparationInterceptor(client, beforeRequest: () => gate.future),
    );
    final token = CancelToken();
    final request = client.getUri(url, cancelToken: token);
    final rejected = expectLater(
      request,
      throwsA(
        isA<DioException>().having(
          (error) => error.type,
          'type',
          DioExceptionType.cancel,
        ),
      ),
    );
    await Future<void>.delayed(Duration.zero);
    token.cancel();
    await rejected;
    gate.complete();
    await Future<void>.delayed(Duration.zero);
    expect(requests, 0);
  });

  test('校园传输按信任域分池共享，隔离 Cookie 边界且单业务关闭不误杀其他共享业务', () async {
    final authed = CampusTransport.authenticated();
    final stateless = CampusTransport.stateless();
    final defaultVpn1 = vpnDio();
    final defaultVpn2 = vpnDio();
    final isolated = vpnDio(connector: connector);
    addTearDown(() {
      authed.close(force: true);
      stateless.close(force: true);
      defaultVpn1.close(force: true);
      defaultVpn2.close(force: true);
      isolated.close(force: true);
    });

    // 认证与无状态校园传输保留独立 Dio 与 Cookie 拦截器边界，仅共享底层 trusted 池。
    expect(identical(authed.dio, stateless.dio), isFalse);
    expect(
      authed.dio.interceptors.any((i) => i is PortalCookieManager),
      isTrue,
    );
    expect(
      stateless.dio.interceptors.any((i) => i is PortalCookieManager),
      isFalse,
    );
    final authedAdapter = unwrapHttpDiagnostics(
      authed.dio.httpClientAdapter,
    ) as VpnHttpClientAdapter;
    final statelessAdapter = unwrapHttpDiagnostics(
      stateless.dio.httpClientAdapter,
    ) as VpnHttpClientAdapter;
    final defaultAdapter1 = unwrapHttpDiagnostics(
      defaultVpn1.httpClientAdapter,
    ) as VpnHttpClientAdapter;
    final defaultAdapter2 = unwrapHttpDiagnostics(
      defaultVpn2.httpClientAdapter,
    ) as VpnHttpClientAdapter;
    final isolatedAdapter = unwrapHttpDiagnostics(
      isolated.httpClientAdapter,
    ) as VpnHttpClientAdapter;

    expect(authedAdapter.pool, same(CoreHttpPools.campusVpnTrusted));
    expect(statelessAdapter.pool, same(CoreHttpPools.campusVpnTrusted));
    expect(defaultAdapter1.pool, same(CoreHttpPools.campusVpnDefault));
    expect(defaultAdapter2.pool, same(CoreHttpPools.campusVpnDefault));
    expect(authedAdapter.pool, isNot(same(defaultAdapter1.pool)));
    expect(isolatedAdapter.pool.owned, isTrue);

    // 共享 VpnTransportPool 下：A 关闭不误杀 B，且按 engineId 精准作废与 resetClients 生效。
    final sharedPool = SharedVpnTransportPool(owned: false);
    final stable = LocalSessionConnector();
    final clientA = vpnDio(connector: stable, sharedPool: sharedPool);
    final clientB = vpnDio(connector: stable, sharedPool: sharedPool);
    addTearDown(() {
      clientA.close(force: true);
      clientB.close(force: true);
      sharedPool.resetClients(force: true);
    });

    await clientA.getUri(url);
    expect(stable.connections, 1);
    expect(sharedPool.activeHandles, 2);
    expect(sharedPool.hasVpnAdapter, isTrue);

    // A 关闭后自身拒绝请求，B 继续复用同一底层 VPN 连接池。
    clientA.close(force: true);
    expect(sharedPool.activeHandles, 1);
    expect(sharedPool.hasVpnAdapter, isTrue);
    await expectLater(clientA.getUri(url), throwsA(isA<DioException>()));
    await clientB.getUri(url);
    expect(stable.connections, 1);

    // 迟到请求的旧 engineId 不误杀当前活跃池；匹配 engineId 才会作废并触发重建。
    final adapterB = unwrapHttpDiagnostics(
      clientB.httpClientAdapter,
    ) as VpnHttpClientAdapter;
    adapterB.discardVpnPool(999);
    await clientB.getUri(url);
    expect(stable.connections, 1);

    adapterB.discardVpnPool(1);
    expect(sharedPool.hasVpnAdapter, isFalse);
    await clientB.getUri(url);
    expect(stable.connections, 2);

    // resetClients 统一失效后下次请求自动重建。
    adapterB.resetClients();
    expect(sharedPool.resetCount, 1);
    await clientB.getUri(url);
    expect(stable.connections, 3);
  });

  test('VpnAuth.cancel 仅取消本代在途请求且不破坏共享引导连接池', () async {
    final started = Completer<void>();
    final release = Completer<void>();
    CancelToken? capturedToken;
    final store = PortalCookieStore(storage: _MemoryStorageForVpnTest());
    await store.openJar().saveFromResponse(Uri.parse(VpnAuth.controller), [
      Cookie('ENSSESSIONID', 'sid-1')..path = '/',
      Cookie(
        'clientInfo',
        base64Encode(
          utf8.encode(
            jsonEncode({
              'userId': '0123456789abcdef0123456789abcdef',
              'username': '202512340001',
            }),
          ),
        ),
      )..path = '/',
    ]);
    final cas = CasSession(cookies: store);
    final auth = VpnAuth(
      cas: cas,
      readCredential: () async => PasskeyBundle(
        rpId: 'auth.campus.test',
        credentialId: 'synthetic-cred',
        privateKeyPkcs8Pem: 'synthetic-key',
        userId: '202512340001',
        anonbiometricsd: 'synthetic-bio',
        deviceName: 'test-device',
        createdAt: DateTime.utc(2026),
      ),
      createHttp: (jar) {
        final dio = Dio()
          ..httpClientAdapter = _ScriptedAdapter((options, _) async {
            capturedToken = options.cancelToken;
            if (!started.isCompleted) started.complete();
            await Future.any<Object?>([
              release.future,
              if (options.cancelToken != null)
                options.cancelToken!.whenCancel.then<Object?>(
                  (error) => error,
                  onError: (_) => null,
                ),
            ]);
            if (options.cancelToken?.isCancelled == true) {
              throw DioException.requestCancelled(
                requestOptions: options,
                reason: 'cancelled',
              );
            }
            return ResponseBody.fromString('{"code":"200","data":{}}', 200);
          })
          ..interceptors.add(PortalCookieManager(jar));
        return PortalHttp(dio);
      },
    );

    final pending = auth.obtain();
    await started.future;
    auth.cancel();
    await expectLater(pending, throwsA(isA<SocketException>()));
    expect(capturedToken?.isCancelled, isTrue);
    release.complete();
  });

  test('共享 VpnTransportPool 调用 resetClients 优雅关闭不强杀并发在途请求，私有池仍强制断开', () async {
    final slowEntered = Completer<void>();
    final releaseSlow = Completer<void>();
    final privateSlowEntered = Completer<void>();
    final releasePrivateSlow = Completer<void>();
    final customServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() async {
      if (!releaseSlow.isCompleted) releaseSlow.complete();
      if (!releasePrivateSlow.isCompleted) releasePrivateSlow.complete();
      await customServer.close(force: true);
    });
    customServer.listen((request) async {
      if (request.uri.path == '/slow') {
        if (!slowEntered.isCompleted) slowEntered.complete();
        await releaseSlow.future;
        request.response.write('slow-ok');
      } else if (request.uri.path == '/private-slow') {
        if (!privateSlowEntered.isCompleted) privateSlowEntered.complete();
        await releasePrivateSlow.future;
        request.response.write('private-ok');
      } else {
        request.response.write('fast-ok');
      }
      await request.response.close();
    });

    final slowUri = Uri.parse('http://127.0.0.1:${customServer.port}/slow');
    final fastUri = Uri.parse('http://127.0.0.1:${customServer.port}/fast');
    final privateSlowUri = Uri.parse(
      'http://127.0.0.1:${customServer.port}/private-slow',
    );

    // 1) 共享池：A 有并发在途请求时，B 调用 resetClients 走优雅关闭，不强杀 A 且 B 立即建新连接。
    final sharedPool = SharedVpnTransportPool(owned: false);
    final stable = LocalSessionConnector();
    final clientA = vpnDio(connector: stable, sharedPool: sharedPool);
    final clientB = vpnDio(connector: stable, sharedPool: sharedPool);
    addTearDown(() {
      clientA.close(force: true);
      clientB.close(force: true);
      sharedPool.resetClients(force: true);
    });

    final inFlight = clientA.getUri<String>(slowUri);
    await slowEntered.future;
    expect(stable.connections, 1);

    final adapterB = unwrapHttpDiagnostics(
      clientB.httpClientAdapter,
    ) as VpnHttpClientAdapter;
    adapterB.resetClients();
    expect(sharedPool.resetCount, 1);
    expect(sharedPool.hasVpnAdapter, isFalse);

    final fast = await clientB.getUri<String>(fastUri);
    expect(fast.data, 'fast-ok');
    expect(stable.connections, 2);

    releaseSlow.complete();
    expect((await inFlight).data, 'slow-ok');

    // 2) 私有池：resetClients 保持 force: true，立即中断在途连接。
    final privateConnector = LocalSessionConnector();
    final privateClient = vpnDio(connector: privateConnector);
    addTearDown(() => privateClient.close(force: true));
    final privateAdapter = unwrapHttpDiagnostics(
      privateClient.httpClientAdapter,
    ) as VpnHttpClientAdapter;
    expect(privateAdapter.pool.owned, isTrue);

    final privateInFlight = privateClient.getUri<String>(
      privateSlowUri,
      options: Options(extra: const {'idempotent': false}),
    );
    final privateRejected = expectLater(
      privateInFlight,
      throwsA(isA<DioException>()),
    );
    await privateSlowEntered.future;
    privateAdapter.resetClients();
    await privateRejected;
  });

  test(
    'SharedVpnTransportPool 感知 SecurityContext 切换并在直连与 VPN 通道自动优雅重建',
    () async {
      final directSlowEntered = Completer<void>();
      final releaseDirectSlow = Completer<void>();
      final vpnSlowEntered = Completer<void>();
      final releaseVpnSlow = Completer<void>();
      final customServer = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      addTearDown(() async {
        if (!releaseDirectSlow.isCompleted) releaseDirectSlow.complete();
        if (!releaseVpnSlow.isCompleted) releaseVpnSlow.complete();
        await customServer.close(force: true);
      });
      customServer.listen((request) async {
        if (request.uri.path == '/direct-slow') {
          if (!directSlowEntered.isCompleted) directSlowEntered.complete();
          await releaseDirectSlow.future;
          request.response.write('direct-slow-ok');
        } else if (request.uri.path == '/vpn-slow') {
          if (!vpnSlowEntered.isCompleted) vpnSlowEntered.complete();
          await releaseVpnSlow.future;
          request.response.write('vpn-slow-ok');
        } else {
          request.response.write('fast-ok');
        }
        await request.response.close();
      });

      final fastUri = Uri.parse('http://127.0.0.1:${customServer.port}/fast');
      final directSlowUri = Uri.parse(
        'http://127.0.0.1:${customServer.port}/direct-slow',
      );
      final vpnSlowUri = Uri.parse(
        'http://127.0.0.1:${customServer.port}/vpn-slow',
      );

      final ctx1 = SecurityContext(withTrustedRoots: false);
      final ctx2 = SecurityContext(withTrustedRoots: false);
      final ctx3 = SecurityContext(withTrustedRoots: false);
      var currentContext = ctx1;
      var onCampus = true;

      final sharedPool = SharedVpnTransportPool(owned: false);
      final stable = LocalSessionConnector();
      final clientA = vpnDio(
        connector: stable,
        detectCampusNetwork: () async => onCampus
            ? CampusNetworkState.onCampus
            : CampusNetworkState.offCampus,
        securityContextProvider: () => currentContext,
        sharedPool: sharedPool,
      );
      final clientB = vpnDio(
        connector: stable,
        detectCampusNetwork: () async => onCampus
            ? CampusNetworkState.onCampus
            : CampusNetworkState.offCampus,
        securityContextProvider: () => currentContext,
        sharedPool: sharedPool,
      );
      addTearDown(() {
        clientA.close(force: true);
        clientB.close(force: true);
        sharedPool.resetClients(force: true);
      });

      // 1) 直连通道：上下文对象切换后自动优雅轮换，旧在途请求不被强杀。
      expect((await clientA.getUri<String>(fastUri)).data, 'fast-ok');
      expect(sharedPool.directBoundContext, same(ctx1));

      final directInFlight = clientA.getUri<String>(directSlowUri);
      await directSlowEntered.future;
      currentContext = ctx2;

      expect((await clientB.getUri<String>(fastUri)).data, 'fast-ok');
      expect(sharedPool.directBoundContext, same(ctx2));
      releaseDirectSlow.complete();
      expect((await directInFlight).data, 'direct-slow-ok');

      // 2) VPN 通道：上下文对象切换后自动优雅轮换并新建隧道连接，旧在途请求不被强杀。
      onCampus = false;
      expect((await clientA.getUri<String>(fastUri)).data, 'fast-ok');
      expect(stable.connections, 1);
      expect(sharedPool.vpnBoundContext, same(ctx2));

      final vpnInFlight = clientA.getUri<String>(vpnSlowUri);
      await vpnSlowEntered.future;
      currentContext = ctx3;

      expect((await clientB.getUri<String>(fastUri)).data, 'fast-ok');
      expect(sharedPool.vpnBoundContext, same(ctx3));
      expect(stable.connections, 2);
      releaseVpnSlow.complete();
      expect((await vpnInFlight).data, 'vpn-slow-ok');
    },
  );

  test(
    'VpnAuth 在 cookieGeneration 变更替换客户端时取消旧代次 CancelToken 且不误取消新代次',
    () async {
      final firstStarted = Completer<void>();
      final releaseFirst = Completer<void>();
      addTearDown(() {
        if (!releaseFirst.isCompleted) releaseFirst.complete();
      });
      final capturedTokens = <CancelToken>[];
      final registerTokens = <CancelToken>[];

      Future<void> seedControllerCookies(PortalCookieStore store, String sid) =>
          store.openJar().saveFromResponse(Uri.parse(VpnAuth.controller), [
            Cookie('ENSSESSIONID', sid)..path = '/',
            Cookie(
              'clientInfo',
              base64Encode(
                utf8.encode(
                  jsonEncode({
                    'userId': '0123456789abcdef0123456789abcdef',
                    'username': '202512340001',
                  }),
                ),
              ),
            )..path = '/',
          ]);

      final store = PortalCookieStore(storage: _MemoryStorageForVpnTest());
      await seedControllerCookies(store, 'sid-gen0');
      final cas = CasSession(cookies: store);
      var clientIndex = 0;
      final auth = VpnAuth(
        cas: cas,
        readCredential: () async => PasskeyBundle(
          rpId: 'auth.campus.test',
          credentialId: 'synthetic-cred',
          privateKeyPkcs8Pem: 'synthetic-key',
          userId: '202512340001',
          anonbiometricsd: 'synthetic-bio',
          deviceName: 'test-device',
          createdAt: DateTime.utc(2026),
        ),
        createHttp: (jar) {
          final currentClient = clientIndex++;
          final dio = Dio()
            ..httpClientAdapter = _ScriptedAdapter((options, _) async {
              if (options.path.contains('updateUserSession')) {
                if (options.cancelToken != null) {
                  registerTokens.add(options.cancelToken!);
                }
                return ResponseBody.fromString('{"code":"200"}', 200);
              }
              if (options.cancelToken != null) {
                capturedTokens.add(options.cancelToken!);
              }
              if (currentClient == 0) {
                if (!firstStarted.isCompleted) firstStarted.complete();
                await Future.any<Object?>([
                  releaseFirst.future,
                  if (options.cancelToken != null)
                    options.cancelToken!.whenCancel.then<Object?>(
                      (error) => error,
                      onError: (_) => null,
                    ),
                ]);
                if (options.cancelToken?.isCancelled == true) {
                  throw DioException.requestCancelled(
                    requestOptions: options,
                    reason: 'cancelled',
                  );
                }
                return ResponseBody.fromString('{"code":"200","data":{}}', 200);
              }
              return ResponseBody.fromString(
                jsonEncode({
                  'code': '200',
                  'data': {
                    'token': 'fresh-vpn-token',
                    'server': 'vpn.campus.test:443',
                    'spa_status': false,
                  },
                }),
                200,
              );
            })
            ..interceptors.add(PortalCookieManager(jar));
          return PortalHttp(dio);
        },
      );

      final oldObtain = auth.obtain();
      final oldFailed = expectLater(
        oldObtain,
        throwsA(isA<PortalLoginError>()),
      );
      await firstStarted.future;

      // 账号 Cookie 代次递增（未显式调用 auth.cancel），新代次发起 obtain 触发 _client 替换。
      store.invalidateAccount();
      await seedControllerCookies(store, 'sid-gen1');

      final fresh = await auth.obtain();
      await oldFailed;

      expect(fresh.token, 'fresh-vpn-token');
      expect(capturedTokens, hasLength(2));
      expect(identical(capturedTokens[0], capturedTokens[1]), isFalse);
      expect(capturedTokens[0].isCancelled, isTrue);
      expect(capturedTokens[1].isCancelled, isFalse);

      // 新代次 register 使用新代次 token；Cookie 代次再次失效后 register 不再发送过期维护请求。
      await auth.register('10.0.0.2', 'vpn.campus.test');
      expect(registerTokens, hasLength(1));
      expect(registerTokens.single, same(capturedTokens[1]));

      store.invalidateAccount();
      await auth.register('10.0.0.3', 'vpn.campus.test');
      expect(registerTokens, hasLength(1));
    },
  );

  test('共享池下客户端 A 单次直连失败优雅摘除并切 VPN 重放，并发慢速直连客户端 B 不被强杀且旧代次不误伤新直连池', () async {
    final closed = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final unreachableDirectPort = closed.port;
    await closed.close(force: true);

    final slowArrived = Completer<void>();
    final releaseSlow = Completer<void>();
    final slowServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() async {
      if (!releaseSlow.isCompleted) releaseSlow.complete();
      await slowServer.close(force: true);
    });
    slowServer.listen((request) async {
      if (!slowArrived.isCompleted) slowArrived.complete();
      await releaseSlow.future;
      request.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({'stream': 'shared-direct-ok'}));
      await request.response.close();
    });

    var probeCalls = 0;
    final probe = CampusNetworkProbe(
      probeRequest: (_, _) async {
        probeCalls++;
        return probeCalls == 1
            ? CampusNetworkState.onCampus
            : CampusNetworkState.offCampus;
      },
    );
    addTearDown(probe.dispose);

    var vpnConnects = 0;
    final sharedPool = SharedVpnTransportPool(owned: false);
    final clientB = vpnDio(
      connector: LocalConnector(),
      campusProbe: probe,
      sharedPool: sharedPool,
    );
    final clientA = vpnDio(
      connector: _PortRedirectConnector(
        server.port,
        onConnect: () => vpnConnects++,
      ),
      campusProbe: probe,
      sharedPool: sharedPool,
    );
    addTearDown(() {
      clientA.close(force: true);
      clientB.close(force: true);
      sharedPool.resetClients(force: true);
    });

    // 客户端 B 在共享池上发起慢速直连请求并已到达服务端。
    final slowDirect = clientB.getUri<Map<String, dynamic>>(
      Uri.parse('http://127.0.0.1:${slowServer.port}/slow'),
    );
    await slowArrived.future;
    expect(sharedPool.hasDirectAdapter, isTrue);
    expect(sharedPool.directGeneration, 1);

    // 客户端 A 复用同一共享池直连失败 -> 优雅摘除旧直连池并切 VPN 重放成功。
    final recovered = await clientA.getUri<Map<String, dynamic>>(
      Uri.parse('http://127.0.0.1:$unreachableDirectPort/retry'),
    );
    expect(recovered.statusCode, 200);
    expect(probe.networkEpoch, 1);
    expect(probeCalls, 2);
    expect(vpnConnects, 1);
    expect(sharedPool.hasDirectAdapter, isFalse);

    // 客户端 B 在同一共享池上的并发慢速直连请求未被强杀，正常读完响应。
    releaseSlow.complete();
    final slowResp = await slowDirect;
    expect(slowResp.statusCode, 200);
    expect(slowResp.data!['stream'], 'shared-direct-ok');

    // 新建代次 2 直连池后，迟到或二次传入的旧代次 1 摘除请求不得误伤新直连池。
    final rebuilt = sharedPool.acquireDirectAdapter(HttpClient.new);
    expect(rebuilt.generation, 2);
    expect(sharedPool.hasDirectAdapter, isTrue);
    sharedPool.discardDirectPool(force: false, expectedGeneration: 1);
    expect(sharedPool.hasDirectAdapter, isTrue);
    sharedPool.discardDirectPool(force: false, expectedGeneration: 2);
    expect(sharedPool.hasDirectAdapter, isFalse);
  });

  test(
    '多个共享池 vpnDio 挂钩同一探针自动去重，全部 close 后探针 invalidate 仍能清理共享 _direct',
    () async {
      final probe = CampusNetworkProbe(
        probeRequest: (_, _) async => CampusNetworkState.onCampus,
      );
      addTearDown(probe.dispose);

      final sharedPool = _CountingSharedVpnTransportPool(owned: false);
      final client1 = vpnDio(
        connector: LocalConnector(),
        campusProbe: probe,
        sharedPool: sharedPool,
      );
      final client2 = vpnDio(
        connector: LocalConnector(),
        campusProbe: probe,
        sharedPool: sharedPool,
      );
      final client3 = vpnDio(
        connector: LocalConnector(),
        campusProbe: probe,
        sharedPool: sharedPool,
      );
      addTearDown(() {
        client1.close(force: true);
        client2.close(force: true);
        client3.close(force: true);
        sharedPool.resetClients(force: true);
      });

      final adapter1 = unwrapHttpDiagnostics(
        client1.httpClientAdapter,
      ) as VpnHttpClientAdapter;
      final adapter2 = unwrapHttpDiagnostics(
        client2.httpClientAdapter,
      ) as VpnHttpClientAdapter;
      final adapter3 = unwrapHttpDiagnostics(
        client3.httpClientAdapter,
      ) as VpnHttpClientAdapter;
      expect(adapter1.directPoolTarget, same(sharedPool));
      expect(adapter2.directPoolTarget, same(sharedPool));
      expect(adapter3.directPoolTarget, same(sharedPool));
      expect(sharedPool.activeHandles, 3);

      // 首次建立直连池后，probe.invalidate() 仅触发 1 次去重后的 discardDirectPool。
      await client1.getUri<Map<String, dynamic>>(url);
      expect(sharedPool.hasDirectAdapter, isTrue);
      probe.invalidate(reason: 'connectivity_changed');
      expect(sharedPool.directDiscards, 1, reason: '多客户端共享同一池时探针只保留 1 条去重挂钩');
      expect(sharedPool.hasDirectAdapter, isFalse);

      // 再次建立直连池，然后关闭全部业务客户端。
      await client2.getUri<Map<String, dynamic>>(url);
      expect(sharedPool.hasDirectAdapter, isTrue);
      client1.close(force: true);
      client2.close(force: true);
      client3.close(force: true);
      expect(sharedPool.activeHandles, 0);
      expect(sharedPool.hasDirectAdapter, isTrue);

      // 已关闭的共享句柄不得越权清空底层共享直连池。
      adapter1.discardDirectPool();
      expect(sharedPool.directDiscards, 1);
      expect(sharedPool.hasDirectAdapter, isTrue);

      // 全部 vpnDio.close() 后再触发 probe.invalidate()，仍由探针直接关闭共享池 _direct。
      probe.invalidate(reason: 'connectivity_changed');
      expect(sharedPool.directDiscards, 2);
      expect(sharedPool.hasDirectAdapter, isFalse);
    },
  );

  test('onCampus 下通过 CampusTransport.stateless 传 forceVpnKey: true 在准备与 AIA 预补链阶段均触发 ensureReady', () async {
    final proxy = ConnectProxy();
    await proxy.start();
    final native = FakeNative(proxy.server.port);
    final gateway = VpnGateway(
      native: native,
      auth: _BoundFakeAuth(),
      campusNetworkDetector: () async => CampusNetworkState.onCampus,
    );
    final target = url.replace(host: 'campus.test');
    final trust = _PreparationRecorderTrust(onPrepare: () => native.starts);
    final rawDio = vpnDio(
      connector: gateway,
      detectCampusNetwork: () async => CampusNetworkState.onCampus,
      securityContextProvider: () => trust.context,
      onBadCertificate: trust.onBadCertificate,
    );
    // 保持与 CampusTransport 默认一致的拦截器顺序：VpnPreparationInterceptor 在 AiaTrustInterceptor 之前。
    rawDio.interceptors.add(VpnPreparationInterceptor(rawDio));
    rawDio.interceptors.add(
      AiaTrustInterceptor(rawDio, trust, prepareHosts: {target.host}),
    );
    final transport = CampusTransport.stateless(dio: rawDio, trust: trust);
    addTearDown(() async {
      transport.close(force: true);
      await gateway.dispose();
      await native.controller.close();
      await proxy.close();
    });

    final response = await transport.dio.getUri<Map<String, dynamic>>(
      target,
      options: Options(extra: {forceVpnKey: true}),
    );
    expect(response.statusCode, 200);
    expect(native.starts, 1);
    expect(proxy.connects, greaterThanOrEqualTo(1));
    expect(trust.prepareHostCalls, 1);
    expect(trust.startsObservedDuringPrepareHost, [1]);
    expect(trust.probeClientsCreated, 1);

    final native2 = FakeNative(proxy.server.port);
    final gateway2 = VpnGateway(
      native: native2,
      auth: _BoundFakeAuth(),
      campusNetworkDetector: () async => CampusNetworkState.onCampus,
    );
    final adapter2 = VpnHttpClientAdapter(
      connector: gateway2,
      detectCampusNetwork: () async => CampusNetworkState.onCampus,
    );
    addTearDown(() async {
      adapter2.close(force: true);
      await gateway2.dispose();
      await native2.controller.close();
    });
    final prepClient = await adapter2.createPreparationClient(forceVpn: true);
    prepClient.close(force: true);
    expect(native2.starts, 1);
  });
  test(
    'CampusTransport 遇到非 bool 的 forceVpnKey 抛出 ArgumentError 而非 TypeError',
    () async {
      final transport = CampusTransport.stateless(
        dio: vpnDio(connector: LocalConnector()),
      );
      addTearDown(() => transport.close(force: true));

      await expectLater(
        transport.dio.getUri<dynamic>(
          url,
          options: Options(extra: {forceVpnKey: 'yes'}),
        ),
        throwsA(
          isA<DioException>().having(
            (e) => e.error,
            'error',
            isA<ArgumentError>(),
          ),
        ),
      );

      var beforeCalled = 0;
      final customDio = Dio();
      customDio.interceptors.add(
        VpnPreparationInterceptor(
          customDio,
          beforeRequest: () async => beforeCalled++,
        ),
      );
      addTearDown(() => customDio.close(force: true));
      await expectLater(
        customDio.getUri<dynamic>(
          url,
          options: Options(extra: {forceVpnKey: 1}),
        ),
        throwsA(
          isA<DioException>().having(
            (e) => e.error,
            'error',
            isA<ArgumentError>(),
          ),
        ),
      );
      expect(beforeCalled, 0);
    },
  );

  test('VPN 失败重放前切回校内时，非强制走直连不二次拉起隧道，强制仍拉起隧道', () async {
    final server1 = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var state1 = CampusNetworkState.offCampus;
    var hits1 = 0;
    server1.listen((request) async {
      hits1++;
      if (hits1 == 1) {
        state1 = CampusNetworkState.onCampus;
        (await request.response.detachSocket(writeHeaders: false)).destroy();
        return;
      }
      request.response.write('direct-replayed');
      await request.response.close();
    });
    final proxy1 = ConnectProxy();
    await proxy1.start();
    final native1 = FakeNative(proxy1.server.port);
    final gateway1 = VpnGateway(
      native: native1,
      auth: _BoundFakeAuth(),
      campusNetworkDetector: () async => state1,
    );
    final client1 = vpnDio(
      connector: gateway1,
      detectCampusNetwork: () async => state1,
    );
    addTearDown(() async {
      client1.close(force: true);
      await gateway1.dispose();
      await native1.controller.close();
      await proxy1.close();
      await server1.close(force: true);
    });

    final res1 = await client1.getUri<String>(
      Uri.parse('http://localhost:${server1.port}/ok'),
    );
    expect(res1.data, 'direct-replayed');
    expect(native1.starts, 1);
    expect(native1.stopped, [1]);
    expect(proxy1.connects, 1);

    final server2 = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var state2 = CampusNetworkState.offCampus;
    var hits2 = 0;
    server2.listen((request) async {
      hits2++;
      if (hits2 == 1) {
        state2 = CampusNetworkState.onCampus;
        (await request.response.detachSocket(writeHeaders: false)).destroy();
        return;
      }
      request.response.write('vpn-replayed');
      await request.response.close();
    });
    final proxy2 = ConnectProxy();
    await proxy2.start();
    final native2 = FakeNative(proxy2.server.port);
    final gateway2 = VpnGateway(
      native: native2,
      auth: _BoundFakeAuth(),
      campusNetworkDetector: () async => state2,
    );
    final client2 = vpnDio(
      connector: gateway2,
      detectCampusNetwork: () async => state2,
    );
    addTearDown(() async {
      client2.close(force: true);
      await gateway2.dispose();
      await native2.controller.close();
      await proxy2.close();
      await server2.close(force: true);
    });

    final res2 = await client2.getUri<String>(
      Uri.parse('http://localhost:${server2.port}/forced'),
      options: Options(extra: {forceVpnKey: true}),
    );
    expect(res2.data, 'vpn-replayed');
    expect(native2.starts, 2);
    expect(native2.stopped, [1]);
    expect(proxy2.connects, 2);
  });
  test('裸 vpnDio 短 connectTimeout 不截断慢启动 prepareSession，准备超时不触发二次重放', () async {
    final proxy = ConnectProxy();
    await proxy.start();
    final slowNative = FakeNative(proxy.server.port)
      ..startGate = Completer<void>();
    final slowGateway = VpnGateway(
      native: slowNative,
      auth: _BoundFakeAuth(),
      campusNetworkDetector: () async => CampusNetworkState.offCampus,
    );
    final slowClient = vpnDio(
      connector: slowGateway,
      options: BaseOptions(connectTimeout: const Duration(milliseconds: 50)),
      preparationTimeout: const Duration(seconds: 5),
    );
    addTearDown(() async {
      slowClient.close(force: true);
      await slowGateway.dispose();
      await slowNative.controller.close();
      await proxy.close();
    });

    unawaited(
      Future<void>.delayed(
        const Duration(milliseconds: 120),
        () => slowNative.startGate!.complete(),
      ),
    );
    final ok = await slowClient.getUri<Map<String, dynamic>>(
      url.replace(host: 'campus.test'),
    );
    expect(ok.statusCode, 200);
    expect(slowNative.starts, 1);

    final stuckNative = FakeNative(proxy.server.port)
      ..startGate = Completer<void>();
    final stuckGateway = VpnGateway(
      native: stuckNative,
      auth: _BoundFakeAuth(),
      campusNetworkDetector: () async => CampusNetworkState.offCampus,
    );
    final timeoutClient = vpnDio(
      connector: stuckGateway,
      preparationTimeout: const Duration(milliseconds: 50),
    );
    addTearDown(() async {
      if (!stuckNative.startGate!.isCompleted) {
        stuckNative.startGate!.complete();
      }
      timeoutClient.close(force: true);
      await stuckGateway.dispose();
      await stuckNative.controller.close();
    });

    await expectLater(
      timeoutClient.getUri<dynamic>(url.replace(host: 'campus.test')),
      throwsA(
        isA<DioException>()
            .having((e) => e.type, 'type', DioExceptionType.connectionTimeout)
            .having(
              (e) => e.error,
              'error',
              isA<PortalNetworkError>().having(
                (e) => e.code,
                'code',
                'request_preparation_timeout',
              ),
            )
            .having(
              (e) => e.requestOptions.extra['_vpnReplayed'],
              '_vpnReplayed',
              isNull,
            ),
      ),
    );
    expect(stuckNative.starts, 1);
  });

  test('followRedirects 第二跳前置拦截器失败时不误读第一跳残留的 VPN 选路元数据', () async {
    final redirectServer = await HttpServer.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    redirectServer.listen((request) async {
      if (request.uri.path == '/hop1') {
        request.response.statusCode = 302;
        request.response.headers.set('location', '/hop2');
        await request.response.close();
        return;
      }
      request.response.write('unexpected-hop2');
      await request.response.close();
    });
    final sharedPool = _CountingSharedVpnTransportPool(owned: false);
    var invalidations = 0;
    var hop2PrepAttempts = 0;
    final rawDio = vpnDio(
      connector: LocalConnector(),
      detectCampusNetwork: () async => CampusNetworkState.onCampus,
      onInvalidateCampusNetwork:
          ({
            String reason = 'direct_transport_failed',
            bool discardPools = false,
          }) {
            invalidations++;
          },
      sharedPool: sharedPool,
    );
    rawDio.interceptors.add(
      VpnPreparationInterceptor(
        rawDio,
        beforeRequestWithOptions: (options, forceVpn) async {
          if (options.uri.path == '/hop2') {
            hop2PrepAttempts++;
            throw const SocketException('hop2 preparation failed');
          }
        },
      ),
    );
    final transport = CampusTransport.stateless(dio: rawDio);
    addTearDown(() async {
      transport.close(force: true);
      sharedPool.resetClients(force: true);
      await redirectServer.close(force: true);
    });

    await expectLater(
      transport.get(Uri.parse('http://127.0.0.1:${redirectServer.port}/hop1')),
      throwsA(isA<PortalNetworkError>()),
    );
    expect(hop2PrepAttempts, 1);
    expect(invalidations, 0);
    expect(sharedPool.directDiscards, 0);
  });
}

class _MemoryStorageForVpnTest implements Storage {
  final values = <String, String>{};
  @override
  Future<void> init(bool persistSession, bool ignoreExpires) async {}
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async => values[key] = value;
  @override
  Future<void> delete(String key) async => values.remove(key);
  @override
  Future<void> deleteAll(List<String> keys) async {
    for (final key in keys) {
      values.remove(key);
    }
  }
}

class _PreparationRecorderTrust extends AiaTrust {
  _PreparationRecorderTrust({required this.onPrepare})
    : super(withTrustedRoots: false);
  final int Function() onPrepare;
  int prepareHostCalls = 0;
  int probeClientsCreated = 0;
  final startsObservedDuringPrepareHost = <int>[];
  @override
  Future<bool> prepareHost(
    Uri uri, {
    FutureOr<HttpClient> Function()? createProbeClient,
    FutureOr<HttpClient> Function()? createFetchClient,
  }) async {
    prepareHostCalls++;
    startsObservedDuringPrepareHost.add(onPrepare());
    if (createProbeClient != null) {
      final client = await createProbeClient();
      probeClientsCreated++;
      client.close(force: true);
    }
    return false;
  }
}

class _BoundFakeAuth extends FakeAuth {
  int boundChecks = 0;

  @override
  Future<void> ensureBound() async {
    boundChecks++;
  }
}
