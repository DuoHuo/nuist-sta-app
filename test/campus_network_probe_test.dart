import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nuist_sta_app/app.dart';
import 'package:nuist_sta_app/core/config/campus_config.dart';
import 'package:nuist_sta_app/core/network/campus_network_probe.dart';
import 'package:nuist_sta_app/core/network/vpn_gateway.dart';
import 'package:nuist_sta_app/core/network/vpn_http_adapter.dart';

class _FakeDirectPool implements DirectPoolResettable {
  int discards = 0;

  @override
  void discardDirectPool() {
    discards++;
  }
}

/// 透传真实 [HttpClient]，绕过 TestWidgetsFlutterBinding 注入的全局 400 拦截器。
class _PassthroughHttpOverrides extends HttpOverrides {}

void main() {
  test('默认超时为 150ms 且配置中的探针主机为合法 IP', () {
    expect(kCampusProbeTimeout, const Duration(milliseconds: 150));
    final parsed = InternetAddress.tryParse(CampusHosts.campusProbe);
    expect(parsed, isNotNull);
    expect(parsed!.type, InternetAddressType.IPv4);
  });

  group('defaultProbeRequest HTTP 直连校验', () {
    late HttpServer server;
    late Future<void> Function(HttpRequest request) handler;

    setUp(() async {
      handler = (request) async {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
      };
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) => handler(request));
    });

    tearDown(() => server.close(force: true));

    Uri probeUri([String path = '/api/v1/ip']) =>
        Uri.http('127.0.0.1:${server.port}', path);

    Future<CampusNetworkState> runProbe(Uri uri) =>
        HttpOverrides.runWithHttpOverrides(
          () =>
              CampusNetworkProbe.defaultProbeRequest(uri, kCampusProbeTimeout),
          _PassthroughHttpOverrides(),
        );

    test(
      'HTTP 200 且 code==200 且 data 为任意合法 IPv4/IPv6 时判定校内，不带 Cookie',
      () async {
        String? cookieHeader;
        String? cacheControl;
        var payload = jsonEncode({'code': 200, 'data': ' 198.51.100.42 \n'});
        handler = (request) async {
          cookieHeader = request.headers.value(HttpHeaders.cookieHeader);
          cacheControl = request.headers.value(HttpHeaders.cacheControlHeader);
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.contentType = ContentType.json
            ..write(payload);
          await request.response.close();
        };

        expect(await runProbe(probeUri()), CampusNetworkState.onCampus);
        expect(cookieHeader, isNull);
        expect(cacheControl, 'no-cache');

        payload = jsonEncode({'code': 200, 'data': '2001:db8::1'});
        expect(await runProbe(probeUri()), CampusNetworkState.onCampus);
      },
    );

    test('超过 150ms 无响应立即超时判定 offCampus', () async {
      final release = Completer<void>();
      handler = (request) async {
        await release.future;
        try {
          request.response
            ..statusCode = HttpStatus.ok
            ..write(jsonEncode({'code': 200, 'data': '198.51.100.1'}));
          await request.response.close();
        } catch (_) {}
      };

      final watch = Stopwatch()..start();
      final result = await runProbe(probeUri());
      watch.stop();
      release.complete();

      expect(result, CampusNetworkState.offCampus);
      expect(
        watch.elapsedMilliseconds,
        lessThan(1000),
        reason: '超时应由 150ms 截断而非长期挂起',
      );
    });

    test('Captive Portal HTML 200 页面拦截判定 offCampus', () async {
      handler = (request) async {
        request.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.html
          ..write('<html><body>Please login to Wi-Fi portal</body></html>');
        await request.response.close();
      };

      expect(await runProbe(probeUri()), CampusNetworkState.offCampus);
    });

    test('Captive Portal 302 重定向不跟随且判定 offCampus', () async {
      var followed = false;
      handler = (request) async {
        if (request.uri.path == '/redirected') {
          followed = true;
          request.response
            ..statusCode = HttpStatus.ok
            ..write(jsonEncode({'code': 200, 'data': '198.51.100.1'}));
          await request.response.close();
          return;
        }
        request.response
          ..statusCode = HttpStatus.found
          ..headers.set(HttpHeaders.locationHeader, '/redirected');
        await request.response.close();
      };

      expect(await runProbe(probeUri()), CampusNetworkState.offCampus);
      expect(followed, isFalse);
    });

    test('非 200 业务码、非法 IP 字符串与超大正文均判定 offCampus', () async {
      final oversized = '{"code":200,"data":"${'a' * 5000}"}';
      for (final body in [
        jsonEncode({'code': 500, 'data': '198.51.100.1'}),
        jsonEncode({'code': '200', 'data': '198.51.100.1'}),
        jsonEncode({'code': 200, 'data': 'not-an-ip'}),
        jsonEncode({'code': 200, 'data': '   '}),
        jsonEncode({'code': 200, 'data': 12345}),
        oversized,
      ]) {
        handler = (request) async {
          request.response
            ..statusCode = HttpStatus.ok
            ..write(body);
          await request.response.close();
        };
        expect(
          await runProbe(probeUri()),
          CampusNetworkState.offCampus,
          reason: 'body length=${body.length}',
        );
      }
    });

    test('连接拒绝时判定 offCampus', () async {
      final closed = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final unusedPort = closed.port;
      await closed.close(force: true);

      expect(
        await runProbe(Uri.http('127.0.0.1:$unusedPort', '/api/v1/ip')),
        CampusNetworkState.offCampus,
      );
    });
  });

  group('CampusNetworkProbe 短路、缓存、单飞与世代失效', () {
    test('mobile 0ms 短路 offCampus，none 返回 unknown，均不发底层探针', () async {
      var calls = 0;
      final probe = CampusNetworkProbe(
        probeRequest: (_, _) async {
          calls++;
          return CampusNetworkState.onCampus;
        },
      );
      addTearDown(probe.dispose);

      probe.syncInitialConnectivity([ConnectivityResult.mobile]);
      expect(await probe.detect(), CampusNetworkState.offCampus);
      expect(calls, 0);

      probe.onConnectivityChanged([ConnectivityResult.none]);
      expect(await probe.detect(), CampusNetworkState.unknown);
      expect(calls, 0);
    });

    test('wifi/ethernet 世代缓存与 TTL 过期重探，并发请求单飞合流', () async {
      var now = DateTime(2026, 1, 1, 12, 0, 0);
      var calls = 0;
      var gate = Completer<CampusNetworkState>();
      final probe = CampusNetworkProbe(
        cacheTtl: const Duration(seconds: 60),
        now: () => now,
        probeRequest: (_, _) {
          calls++;
          return gate.future;
        },
      );
      addTearDown(probe.dispose);

      probe.onConnectivityChanged([ConnectivityResult.wifi]);
      final concurrent = Future.wait([
        probe.detect(),
        probe.detect(),
        probe.detect(),
      ]);
      await Future<void>.delayed(Duration.zero);
      expect(calls, 1, reason: '同世代并发探测必须单飞合流');
      gate.complete(CampusNetworkState.onCampus);
      expect(await concurrent, [
        CampusNetworkState.onCampus,
        CampusNetworkState.onCampus,
        CampusNetworkState.onCampus,
      ]);

      // TTL 内命中缓存不再发请求。
      now = now.add(const Duration(seconds: 30));
      expect(await probe.detect(), CampusNetworkState.onCampus);
      expect(calls, 1);

      // TTL 过期后重新发探针。
      now = now.add(const Duration(seconds: 31));
      gate = Completer<CampusNetworkState>()
        ..complete(CampusNetworkState.offCampus);
      expect(await probe.detect(), CampusNetworkState.offCampus);
      expect(calls, 2);
    });

    test('切网与主动失效递增世代、清空直连连接池、广播事件并重探在途请求', () async {
      var calls = 0;
      final firstGate = Completer<CampusNetworkState>();
      final probe = CampusNetworkProbe(
        probeRequest: (_, _) {
          calls++;
          if (calls == 1) return firstGate.future;
          return Future.value(CampusNetworkState.offCampus);
        },
      );
      addTearDown(probe.dispose);

      final pool = _FakeDirectPool();
      probe.attachDirectPool(pool);
      final epochs = <int>[];
      final sub = probe.onEpochChanged.listen(epochs.add);
      addTearDown(sub.cancel);

      probe.syncInitialConnectivity([ConnectivityResult.ethernet]);
      // syncInitialConnectivity 已启动后台预热（calls == 1）。
      await Future<void>.delayed(Duration.zero);
      expect(calls, 1);

      final pending = probe.detect();
      // 在途期间切到移动数据：立即递增世代、丢弃直连池。
      probe.onConnectivityChanged([ConnectivityResult.mobile]);
      await Future<void>.delayed(Duration.zero);
      expect(pool.discards, 1);
      expect(epochs, [1]);

      // 旧世代迟到返回 onCampus 不得污染新世代；等待者按新世代重判为 offCampus。
      firstGate.complete(CampusNetworkState.onCampus);
      expect(await pending, CampusNetworkState.offCampus);
      expect(calls, 1, reason: '切到 mobile 后重判 0ms 短路，不再发第二次探针');

      // 再切回 Wi-Fi 后重新发探针并再次清理直连池。
      probe.onConnectivityChanged([ConnectivityResult.wifi]);
      await Future<void>.delayed(Duration.zero);
      expect(pool.discards, 2);
      expect(epochs, [1, 2]);
      expect(await probe.detect(), CampusNetworkState.offCampus);
      expect(calls, 2);
    });

    test('回前台 invalidate 后 warmup 后台预热缓存', () async {
      var calls = 0;
      final probe = CampusNetworkProbe(
        probeRequest: (_, _) async {
          calls++;
          return CampusNetworkState.onCampus;
        },
      );
      addTearDown(probe.dispose);

      probe.syncInitialConnectivity([ConnectivityResult.wifi]);
      await Future<void>.delayed(Duration.zero);
      expect(calls, 1);
      expect(await probe.detect(), CampusNetworkState.onCampus);
      expect(calls, 1);

      probe.invalidate(reason: 'foreground');
      probe.warmup();
      await Future<void>.delayed(Duration.zero);
      expect(calls, 2);
      expect(await probe.detect(), CampusNetworkState.onCampus);
      expect(calls, 2);
    });

    test('invalidate(discardPools: false) 仅作废缓存不清空其他并发直连连接池', () async {
      var calls = 0;
      final probe = CampusNetworkProbe(
        probeRequest: (_, _) async {
          calls++;
          return CampusNetworkState.onCampus;
        },
      );
      addTearDown(probe.dispose);

      final poolA = _FakeDirectPool();
      final poolB = _FakeDirectPool();
      probe
        ..attachDirectPool(poolA)
        ..attachDirectPool(poolB);

      final epochs = <int>[];
      final sub = probe.onEpochChanged.listen(epochs.add);
      addTearDown(sub.cancel);

      probe.syncInitialConnectivity([ConnectivityResult.wifi]);
      await Future<void>.delayed(Duration.zero);
      expect(calls, 1);

      probe.invalidate(reason: 'direct_transport_failed', discardPools: false);
      await Future<void>.delayed(Duration.zero);
      expect(probe.networkEpoch, 1);
      expect(epochs, [1]);
      expect(poolA.discards, 0);
      expect(poolB.discards, 0);
      expect(await probe.detect(), CampusNetworkState.onCampus);
      expect(calls, 2, reason: '缓存已作废，应重新发探针');

      // 切网或回前台默认 discardPools: true，必须清空全进程失效直连池。
      probe.invalidate(reason: 'foreground');
      await Future<void>.delayed(Duration.zero);
      expect(poolA.discards, 1);
      expect(poolB.discards, 1);
    });
  });

  group('NuistApp 校园网检测器注册与注销', () {
    testWidgets('挂载时注册检测器，销毁时按保存引用精确注销且不误清外部覆盖', (tester) async {
      final previous = VpnGateway.campusNetworkDetector;
      VpnGateway.campusNetworkDetector = null;
      addTearDown(() => VpnGateway.campusNetworkDetector = previous);

      final probe = CampusNetworkProbe(
        probeRequest: (_, _) async => CampusNetworkState.onCampus,
      );
      addTearDown(probe.dispose);
      probe.syncInitialConnectivity([ConnectivityResult.mobile]);

      await tester.pumpWidget(NuistApp(campusNetworkProbe: probe));
      await tester.pumpAndSettle();
      final registered = VpnGateway.campusNetworkDetector;
      expect(registered, isNotNull);
      expect(await registered!(), CampusNetworkState.offCampus);

      // 实例方法 tear-off 每次求值身份不同，dispose 仍应通过保存的引用精确注销。
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(VpnGateway.campusNetworkDetector, isNull);

      // 若期间外部覆盖了检测器，dispose 不得误清外部检测器。
      await tester.pumpWidget(NuistApp(campusNetworkProbe: probe));
      await tester.pumpAndSettle();
      expect(VpnGateway.campusNetworkDetector, isNotNull);
      Future<CampusNetworkState> customDetector() async =>
          CampusNetworkState.onCampus;
      VpnGateway.campusNetworkDetector = customDetector;

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      expect(
        identical(VpnGateway.campusNetworkDetector, customDetector),
        isTrue,
      );
    });
  });
}
