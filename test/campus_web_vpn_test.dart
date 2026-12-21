import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nuist_sta_app/core/auth/portal_exceptions.dart';
import 'package:nuist_sta_app/core/network/campus_network_probe.dart';
import 'package:nuist_sta_app/core/network/campus_web_vpn.dart';
import 'package:nuist_sta_app/core/network/vpn_gateway.dart';
import 'package:nuist_sta_app/core/network/vpn_http_adapter.dart';
import 'package:nuist_sta_app/core/network/web_proxy_bridge.dart';

class _FakeTunnel implements VpnSessionSource {
  final _changes = StreamController<VpnSessionChange>.broadcast();
  VpnSession? session;
  Object? failure;
  final userInitiated = <bool>[];
  int _nextPort = 41000;

  @override
  bool foreground = true;

  @override
  VpnSession? get readySession => session;

  @override
  Stream<VpnSessionChange> get changes => _changes.stream;

  @override
  Future<VpnSession> ensureReady({bool userInitiated = true}) async {
    this.userInitiated.add(userInitiated);
    final error = failure;
    if (error != null) throw error;
    final current = session;
    if (current != null) return current;
    final created = VpnSession(
      engineId: _nextPort,
      proxyPort: _nextPort++,
      establishedAt: DateTime(2026),
      generation: _nextPort,
    );
    session = created;
    emit(VpnSessionChange.ready(created));
    return created;
  }

  void emit(VpnSessionChange change) => _changes.add(change);
}

class _FakeBridge implements WebProxyBridge {
  bool supported = true;
  final calls = <String>[];
  final campusRoutes = <String>[];
  Completer<void>? setGate;

  @override
  Future<bool> isSupported() async => supported;

  @override
  Future<void> setOverride(int port) async {
    calls.add('set:$port');
    campusRoutes.add('proxy:$port');
    await setGate?.future;
  }

  @override
  Future<void> clearOverride() async => calls.add('clear');

  @override
  Future<void> setCampusDirect() async => campusRoutes.add('direct');

  @override
  Future<void> setCampusBlocked() async => campusRoutes.add('blocked');
}

Future<void> _settle() => Future<void>.delayed(Duration.zero);

void main() {
  late _FakeTunnel tunnel;
  late _FakeBridge bridge;
  late CampusWebVpn vpn;

  setUp(() {
    tunnel = _FakeTunnel();
    bridge = _FakeBridge();
    vpn = CampusWebVpn(tunnel: tunnel, bridge: bridge);
  });

  tearDown(() => vpn.dispose());

  test('栈顶走 VPN 时下发代理，压入直连页先清除，出栈后恢复下层设置', () async {
    final app = vpn.register(useCampusVpn: true);
    await app.prepare();
    final port = tunnel.session!.proxyPort;
    expect(vpn.appliedPort, port);

    final bind = vpn.register(useCampusVpn: false);
    await bind.prepare();
    expect(app.proxyPort.value, port, reason: '已打开的校园网页不能随上层直连页切换到公网');
    expect(bind.proxyPort.value, isNull);
    expect(vpn.appliedPort, isNull, reason: '直连页首个请求前必须清除代理');

    await bind.release();
    expect(vpn.appliedPort, port);
    await app.release();
    expect(vpn.appliedPort, isNull);
    expect(bridge.calls, ['set:$port', 'clear', 'set:$port', 'clear']);
  });

  test('迟到的下发不会覆盖随后排队的清除', () async {
    bridge.setGate = Completer<void>();
    final app = vpn.register(useCampusVpn: true);
    final preparing = app.prepare();
    await _settle();
    final link = vpn.register(useCampusVpn: false);
    final clearing = link.prepare();
    bridge.setGate!.complete();
    await expectLater(
      preparing,
      throwsA(
        isA<PortalNetworkError>().having(
          (e) => e.code,
          'code',
          'web_vpn_not_top',
        ),
      ),
      reason: '不在栈顶的 VPN 页不能按直连加载',
    );
    await clearing;
    expect(bridge.calls, ['set:${tunnel.session!.proxyPort}', 'clear']);
    expect(vpn.appliedPort, isNull);
  });

  group('直连页出栈恢复下层 VPN 页', () {
    late List<PortalException> lost;
    late CampusWebVpnLease app;
    late CampusWebVpnLease link;

    setUp(() async {
      lost = [];
      app = vpn.register(useCampusVpn: true, onLost: lost.add);
      await app.prepare();
      link = vpn.register(useCampusVpn: false);
      await link.prepare();
      // 直连页在栈顶期间隧道失效，事件被忽略。
      tunnel.session = null;
    });

    test('前台时自动重连并重新下发代理', () async {
      tunnel.emit(const VpnSessionChange.lost('exited', recoverable: true));
      await link.release();
      await _settle();
      await _settle();
      expect(tunnel.userInitiated, [true, false]);
      expect(vpn.appliedPort, tunnel.session!.proxyPort);
      expect(lost, isEmpty);
    });

    test('重连失败时通知页面', () async {
      tunnel.failure = const SocketException('合成重连失败');
      await link.release();
      await _settle();
      expect(lost.single.code, 'web_vpn_unavailable');
      expect(vpn.appliedPort, isNull);
    });

    test('处于后台时不重连并通知页面', () async {
      tunnel.foreground = false;
      await link.release();
      expect(lost.single.code, 'web_vpn_session_lost');
      expect(tunnel.userInitiated, [true]);
    });

    test('此前主动停止时不重连并通知页面', () async {
      tunnel.emit(const VpnSessionChange.lost('reset', recoverable: false));
      await _settle();
      await link.release();
      expect(lost.single.code, 'web_vpn_session_stopped');
      expect(tunnel.userInitiated, [true]);
    });
  });

  test('没有下发过代理时直连页与注销都不调用清除', () async {
    final page = vpn.register(useCampusVpn: false);
    await page.prepare();
    await page.release();
    expect(bridge.calls, isEmpty);
  });

  test('系统不支持代理时报网络错误，注销时跳过清除', () async {
    bridge.supported = false;
    final app = vpn.register(useCampusVpn: true);
    await expectLater(
      app.prepare(),
      throwsA(
        isA<PortalNetworkError>().having(
          (e) => e.code,
          'code',
          'web_vpn_unsupported',
        ),
      ),
    );
    await app.release();
    expect(bridge.calls, isEmpty);
    expect(tunnel.userInitiated, isEmpty, reason: '不支持时不必建立隧道');
  });

  test('隧道建立失败包装为可重试网络错误，凭据错误原样上抛', () async {
    tunnel.failure = const SocketException('合成网关不可达');
    final app = vpn.register(useCampusVpn: true);
    await expectLater(
      app.prepare(),
      throwsA(
        isA<PortalNetworkError>()
            .having((e) => e.code, 'code', 'web_vpn_unavailable')
            .having((e) => e.cause, 'cause', isA<SocketException>()),
      ),
    );
    tunnel.failure = const PortalCredentialError('合成凭据失效');
    await expectLater(app.prepare(), throwsA(isA<PortalCredentialError>()));
    expect(tunnel.userInitiated, [true, true]);
    expect(bridge.calls, isEmpty);
  });

  test('引擎重建换端口后重新下发代理', () async {
    final app = vpn.register(useCampusVpn: true);
    await app.prepare();
    final first = tunnel.session!.proxyPort;
    tunnel.session = null;
    tunnel.emit(const VpnSessionChange.lost('exited', recoverable: true));
    await _settle();
    await _settle();
    final second = tunnel.session!.proxyPort;
    expect(second, isNot(first));
    expect(vpn.appliedPort, second);
    expect(tunnel.userInitiated.last, isFalse, reason: '自动重连遵守网关后台退避');
  });

  test('后台期间失效不重连，回前台的通知才触发重连', () async {
    final app = vpn.register(useCampusVpn: true);
    await app.prepare();
    tunnel.session = null;
    tunnel.foreground = false;
    tunnel.emit(const VpnSessionChange.lost('exited', recoverable: true));
    await _settle();
    expect(tunnel.userInitiated, [true]);
    tunnel.foreground = true;
    tunnel.emit(const VpnSessionChange.lost('foreground', recoverable: true));
    await _settle();
    await _settle();
    expect(tunnel.userInitiated, [true, false]);
    expect(vpn.appliedPort, tunnel.session!.proxyPort);
  });

  test('主动停止不重连并通知页面显示错误页，之后的事件等待重试', () async {
    final lost = <PortalException>[];
    final app = vpn.register(useCampusVpn: true, onLost: lost.add);
    await app.prepare();
    tunnel.session = null;
    tunnel.emit(const VpnSessionChange.lost('reset', recoverable: false));
    await _settle();
    expect(lost.single.code, 'web_vpn_session_stopped');
    tunnel.emit(const VpnSessionChange.lost('foreground', recoverable: true));
    await _settle();
    expect(tunnel.userInitiated, [true], reason: '已报错的页面由用户重试');
    await app.prepare();
    expect(vpn.appliedPort, tunnel.session!.proxyPort);
  });

  test('自动重连失败通知栈顶页面', () async {
    final lost = <PortalException>[];
    final app = vpn.register(useCampusVpn: true, onLost: lost.add);
    await app.prepare();
    tunnel
      ..session = null
      ..failure = const SocketException('合成重连失败');
    tunnel.emit(const VpnSessionChange.lost('unhealthy', recoverable: true));
    await _settle();
    await _settle();
    expect(lost.single.code, 'web_vpn_unavailable');
  });

  test('事件只作用于已就绪的栈顶 VPN 页面', () async {
    final app = vpn.register(useCampusVpn: true);
    await app.prepare();
    final direct = vpn.register(useCampusVpn: false);
    await direct.prepare();
    tunnel.session = null;
    tunnel.emit(const VpnSessionChange.lost('exited', recoverable: true));
    await _settle();
    expect(tunnel.userInitiated, [true], reason: '栈顶直连页不需要隧道');
  });

  group('校内直连探针共享、未绑定拦截与双向切网', () {
    test('校内 onCampus 下未绑定统一门户仍拦截抛 PortalCredentialError，不走直连也不建隧道', () async {
      final probe = CampusNetworkProbe(
        probeRequest: (_, _) async => CampusNetworkState.onCampus,
      );
      addTearDown(probe.dispose);
      final webVpn = CampusWebVpn(
        tunnel: tunnel,
        bridge: bridge,
        detectCampusNetwork: probe.detect,
        networkEpochChanges: probe.onEpochChanged,
        ensurePortalBound: () async => throw const PortalCredentialError(
          '使用校园 VPN 前请先绑定统一门户',
          code: 'vpn_credential_missing',
          stage: 'vpn.credential',
        ),
      );
      addTearDown(webVpn.dispose);

      final app = webVpn.register(useCampusVpn: true);
      await expectLater(
        app.prepare(),
        throwsA(
          isA<PortalCredentialError>()
              .having((e) => e.code, 'code', 'vpn_credential_missing')
              .having((e) => e.stage, 'stage', 'vpn.credential'),
        ),
      );
      expect(webVpn.usingDirect, isFalse);
      expect(webVpn.appliedPort, isNull);
      expect(tunnel.userInitiated, isEmpty);
      expect(bridge.calls, isEmpty);
      await app.release();

      // 非校园页不受影响。
      final normal = webVpn.register(useCampusVpn: false);
      await normal.prepare();
      await normal.release();
    });

    test('校内直连打开 WebView 期间中途切 4G/5G，前台自动拉起 VPN 并下发代理', () async {
      final probe = CampusNetworkProbe(
        probeRequest: (_, _) async => CampusNetworkState.onCampus,
      );
      addTearDown(probe.dispose);
      probe.syncInitialConnectivity([ConnectivityResult.wifi]);
      await _settle();

      final lost = <PortalException>[];
      final webVpn = CampusWebVpn(
        tunnel: tunnel,
        bridge: bridge,
        detectCampusNetwork: probe.detect,
        networkEpochChanges: probe.onEpochChanged,
        ensurePortalBound: () async {},
      );
      addTearDown(webVpn.dispose);

      final app = webVpn.register(useCampusVpn: true, onLost: lost.add);
      await app.prepare();
      expect(webVpn.usingDirect, isTrue);
      expect(webVpn.appliedPort, isNull);
      expect(tunnel.userInitiated, isEmpty);

      // 中途切到移动数据：探针 0ms 短路 offCampus，前台自动拉起 VPN 并下发代理。
      probe.onConnectivityChanged([ConnectivityResult.mobile]);
      await _settle();
      await _settle();

      expect(webVpn.usingDirect, isFalse);
      expect(tunnel.userInitiated, [true]);
      expect(webVpn.appliedPort, tunnel.session!.proxyPort);
      expect(bridge.calls, ['set:${tunnel.session!.proxyPort}']);
      expect(lost, isEmpty);
    });

    test('校内直连中途切 4G/5G 时未绑定或建连失败均回调 onLost', () async {
      for (final failure in <Object>[
        const PortalCredentialError(
          '使用校园 VPN 前请先绑定统一门户',
          code: 'vpn_credential_missing',
          stage: 'vpn.credential',
        ),
        const SocketException('合成 VPN 建连失败'),
      ]) {
        final localTunnel = _FakeTunnel();
        final localBridge = _FakeBridge();
        final probe = CampusNetworkProbe(
          probeRequest: (_, _) async => CampusNetworkState.onCampus,
        );
        addTearDown(probe.dispose);
        probe.syncInitialConnectivity([ConnectivityResult.wifi]);
        await _settle();

        final lost = <PortalException>[];
        final webVpn = CampusWebVpn(
          tunnel: localTunnel,
          bridge: localBridge,
          detectCampusNetwork: probe.detect,
          networkEpochChanges: probe.onEpochChanged,
          ensurePortalBound: () async {},
        );
        addTearDown(webVpn.dispose);

        final app = webVpn.register(useCampusVpn: true, onLost: lost.add);
        await app.prepare();
        expect(webVpn.usingDirect, isTrue);

        localTunnel.failure = failure;
        probe.onConnectivityChanged([ConnectivityResult.mobile]);
        await _settle();
        await _settle();

        expect(lost, hasLength(1));
        if (failure is PortalCredentialError) {
          expect(lost.single, isA<PortalCredentialError>());
          expect(lost.single.code, 'vpn_credential_missing');
        } else {
          expect(lost.single, isA<PortalNetworkError>());
          expect(lost.single.code, 'web_vpn_unavailable');
        }
        expect(webVpn.appliedPort, isNull);
      }
    });

    test('4G/5G VPN 打开 WebView 期间中途切回校内 Wi-Fi，自动清除代理切回直连并释放 VPN 隧道', () async {
      final probe = CampusNetworkProbe(
        probeRequest: (_, _) async => CampusNetworkState.onCampus,
      );
      addTearDown(probe.dispose);
      probe.syncInitialConnectivity([ConnectivityResult.mobile]);

      final releasedEngineIds = <int?>[];
      final lost = <PortalException>[];
      final webVpn = CampusWebVpn(
        tunnel: tunnel,
        bridge: bridge,
        detectCampusNetwork: probe.detect,
        networkEpochChanges: probe.onEpochChanged,
        ensurePortalBound: () async {},
        releaseTunnel: ({int? expectedEngineId}) async {
          releasedEngineIds.add(expectedEngineId);
          tunnel.session = null;
          tunnel.emit(
            const VpnSessionChange.lost('direct_network', recoverable: true),
          );
        },
      );
      addTearDown(webVpn.dispose);

      final app = webVpn.register(useCampusVpn: true, onLost: lost.add);
      await app.prepare();
      final engineId = tunnel.session!.engineId;
      final port = tunnel.session!.proxyPort;
      expect(webVpn.usingDirect, isFalse);
      expect(webVpn.appliedPort, port);

      // 中途切回校内 Wi-Fi：清除代理 -> 切换直连 -> 释放空闲 VPN 隧道。
      probe.onConnectivityChanged([ConnectivityResult.wifi]);
      await _settle();
      await _settle();

      expect(webVpn.usingDirect, isTrue);
      expect(webVpn.appliedPort, isNull);
      expect(releasedEngineIds, [engineId]);
      expect(bridge.calls, ['set:$port', 'clear']);
      expect(tunnel.userInitiated, [
        true,
      ], reason: '释放隧道的 direct_network 事件不得触发重连');
      expect(lost, isEmpty);

      // 再次切回 4G：能无缝重新拉起 VPN 并下发新端口代理。
      probe.onConnectivityChanged([ConnectivityResult.mobile]);
      await _settle();
      await _settle();

      expect(webVpn.usingDirect, isFalse);
      expect(tunnel.userInitiated, [true, true]);
      expect(webVpn.appliedPort, tunnel.session!.proxyPort);
      expect(lost, isEmpty);
    });

    test('后台切 4G 不拉起 VPN，回前台 invalidate 后自动拉起并下发代理', () async {
      final probe = CampusNetworkProbe(
        probeRequest: (_, _) async => CampusNetworkState.onCampus,
      );
      addTearDown(probe.dispose);
      probe.syncInitialConnectivity([ConnectivityResult.wifi]);
      await _settle();

      final webVpn = CampusWebVpn(
        tunnel: tunnel,
        bridge: bridge,
        detectCampusNetwork: probe.detect,
        networkEpochChanges: probe.onEpochChanged,
        ensurePortalBound: () async {},
      );
      addTearDown(webVpn.dispose);

      final app = webVpn.register(useCampusVpn: true);
      await app.prepare();
      expect(webVpn.usingDirect, isTrue);

      tunnel.foreground = false;
      probe.onConnectivityChanged([ConnectivityResult.mobile]);
      await _settle();
      expect(tunnel.userInitiated, isEmpty, reason: '后台期间不自动拉起 VPN');
      expect(webVpn.usingDirect, isTrue);

      tunnel.foreground = true;
      probe.invalidate(reason: 'foreground');
      await _settle();
      await _settle();
      expect(tunnel.userInitiated, [true]);
      expect(webVpn.usingDirect, isFalse);
      expect(webVpn.appliedPort, tunnel.session!.proxyPort);
    });

    test('快速切网震荡时重连纳入 _routeSyncSeq 且切直连传入旧 engineId，不误停新拉起的 4G 隧道', () async {
      final epochController = StreamController<int>.broadcast();
      addTearDown(epochController.close);
      final gates = <Completer<CampusNetworkState>>[];
      final releasedEngineIds = <int?>[];

      final webVpn = CampusWebVpn(
        tunnel: tunnel,
        bridge: bridge,
        detectCampusNetwork: () {
          final gate = Completer<CampusNetworkState>();
          gates.add(gate);
          return gate.future;
        },
        networkEpochChanges: epochController.stream,
        ensurePortalBound: () async {},
        releaseTunnel: ({int? expectedEngineId}) async {
          releasedEngineIds.add(expectedEngineId);
        },
      );
      addTearDown(webVpn.dispose);

      final app = webVpn.register(useCampusVpn: true);
      final preparing = app.prepare();
      await _settle();
      gates.removeAt(0).complete(CampusNetworkState.offCampus);
      await preparing;
      final firstEngine = tunnel.session!.engineId;
      expect(webVpn.appliedPort, tunnel.session!.proxyPort);

      // 隧道断开触发重连（统一走 _reevaluateRoute），其探测先挂起在 staleGate。
      tunnel.session = null;
      tunnel.emit(const VpnSessionChange.lost('exited', recoverable: true));
      await _settle();
      expect(gates, hasLength(1));
      final staleGate = gates.removeAt(0);

      // 期间网络快速变化触发新世代，新路由探测判定 offCampus 并拉起新 4G 隧道。
      epochController.add(1);
      await _settle();
      expect(gates, hasLength(1));
      gates.removeAt(0).complete(CampusNetworkState.offCampus);
      await _settle();
      await _settle();
      final secondSession = tunnel.session!;
      expect(secondSession.engineId, isNot(firstEngine));
      expect(webVpn.appliedPort, secondSession.proxyPort);

      // 迟到的旧重连探测返回 onCampus：必须被 _routeSyncSeq 丢弃，不得切直连或误停新 4G 隧道。
      staleGate.complete(CampusNetworkState.onCampus);
      await _settle();
      await _settle();
      expect(webVpn.usingDirect, isFalse);
      expect(webVpn.appliedPort, secondSession.proxyPort);
      expect(releasedEngineIds, isEmpty);

      // 真正稳定切回校内 Wi-Fi 时，释放隧道必须携带切直连前占用的旧 engineId。
      epochController.add(2);
      await _settle();
      gates.removeAt(0).complete(CampusNetworkState.onCampus);
      await _settle();
      await _settle();
      expect(webVpn.usingDirect, isTrue);
      expect(webVpn.appliedPort, isNull);
      expect(releasedEngineIds, [secondSession.engineId]);
    });

    test('断网后校内直连重试恢复再压栈出栈不误报 onLost，解绑 reset 不因切网被清除', () async {
      final probe = CampusNetworkProbe(
        probeRequest: (_, _) async => CampusNetworkState.onCampus,
      );
      addTearDown(probe.dispose);
      probe.syncInitialConnectivity([ConnectivityResult.wifi]);
      await _settle();

      final lost = <PortalException>[];
      final webVpn = CampusWebVpn(
        tunnel: tunnel,
        bridge: bridge,
        detectCampusNetwork: probe.detect,
        networkEpochChanges: probe.onEpochChanged,
        ensurePortalBound: () async {},
      );
      addTearDown(webVpn.dispose);

      final app = webVpn.register(useCampusVpn: true, onLost: lost.add);
      await app.prepare();
      expect(webVpn.usingDirect, isTrue);

      // 断网通知页面报错并记录 _stopReason = 'disconnected'。
      probe.onConnectivityChanged([ConnectivityResult.none]);
      tunnel.emit(
        const VpnSessionChange.lost('disconnected', recoverable: false),
      );
      await _settle();
      expect(lost, hasLength(1));
      expect(lost.single.code, 'web_vpn_session_stopped');

      // 网络恢复校内 Wi-Fi，用户重试校内直连 prepare() 成功并清空陈旧 _stopReason。
      probe.onConnectivityChanged([ConnectivityResult.wifi]);
      await _settle();
      await app.prepare();
      expect(webVpn.usingDirect, isTrue);

      // 压入非校园页再出栈恢复下层校园页：不得因陈旧 disconnected 误报 onLost。
      final link = webVpn.register(useCampusVpn: false);
      await link.prepare();
      await link.release();
      await _settle();
      expect(lost, hasLength(1));
      expect(webVpn.usingDirect, isTrue);

      // 上层非校园页在栈顶期间短暂断网又恢复校内 Wi-Fi：出栈恢复时清除 disconnected，不误报。
      final link2 = webVpn.register(useCampusVpn: false);
      await link2.prepare();
      probe.onConnectivityChanged([ConnectivityResult.none]);
      tunnel.emit(
        const VpnSessionChange.lost('disconnected', recoverable: false),
      );
      await _settle();
      probe.onConnectivityChanged([ConnectivityResult.wifi]);
      await _settle();
      await link2.release();
      await _settle();
      expect(lost, hasLength(1));
      expect(webVpn.usingDirect, isTrue);

      // 但若期间发生解绑（reset），切网不得清除 reset，出栈恢复仍须报错拦截。
      final link3 = webVpn.register(useCampusVpn: false);
      await link3.prepare();
      tunnel.emit(const VpnSessionChange.lost('reset', recoverable: false));
      await _settle();
      probe.onConnectivityChanged([ConnectivityResult.wifi]);
      tunnel.emit(
        const VpnSessionChange.lost('network_changed', recoverable: true),
      );
      await _settle();
      await link3.release();
      await _settle();
      expect(lost, hasLength(2));
      expect(lost.last.code, 'web_vpn_session_stopped');
      expect(lost.last.context['reason'], 'reset');
    });

    test('校内打开 A 后切 4G 打开 B，关闭 B 恢复 A 时不先 clearOverride 泄露直连（含后台保护）', () async {
      final probe = CampusNetworkProbe(
        probeRequest: (_, _) async => CampusNetworkState.onCampus,
      );
      addTearDown(probe.dispose);
      probe.syncInitialConnectivity([ConnectivityResult.wifi]);
      await _settle();

      final lost = <PortalException>[];
      final webVpn = CampusWebVpn(
        tunnel: tunnel,
        bridge: bridge,
        detectCampusNetwork: probe.detect,
        networkEpochChanges: probe.onEpochChanged,
        ensurePortalBound: () async {},
      );
      addTearDown(webVpn.dispose);

      // 校内 Wi-Fi 打开校园页 A（直连）。
      final pageA = webVpn.register(useCampusVpn: true, onLost: lost.add);
      await pageA.prepare();
      expect(webVpn.usingDirect, isTrue);
      expect(webVpn.appliedPort, isNull);

      // 压入校园页 B 后切到 4G，B 经 VPN 下发代理，而下层 A 仍保留陈旧的 _usingDirect == true。
      final pageB = webVpn.register(useCampusVpn: true);
      probe.onConnectivityChanged([ConnectivityResult.mobile]);
      await pageB.prepare();
      final portB = tunnel.session!.proxyPort;
      expect(webVpn.appliedPort, portB);
      expect(bridge.calls, ['set:$portB']);

      // 前台关闭 B 恢复 A：先按当前 4G 网络重评估再同步，绝不先 clearOverride 泄露直连。
      await pageB.release();
      await _settle();
      expect(bridge.calls, isNot(contains('clear')));
      expect(bridge.calls.last, 'set:$portB');
      expect(pageA.route.value, CampusWebRouteProxy(portB));
      expect(webVpn.appliedPort, portB);
      expect(webVpn.usingDirect, isFalse);
      expect(lost, isEmpty);

      // 后台场景：再构造下层陈旧直连页 + 上层 4G VPN 页，后台关闭上层页也不得错清 4G 代理。
      final bgTunnel = _FakeTunnel();
      final bgBridge = _FakeBridge();
      final bgReleased = <int?>[];
      final bgProbe = CampusNetworkProbe(
        probeRequest: (_, _) async => CampusNetworkState.onCampus,
      );
      addTearDown(bgProbe.dispose);
      bgProbe.syncInitialConnectivity([ConnectivityResult.wifi]);
      await _settle();

      final bgWebVpn = CampusWebVpn(
        tunnel: bgTunnel,
        bridge: bgBridge,
        detectCampusNetwork: bgProbe.detect,
        networkEpochChanges: bgProbe.onEpochChanged,
        ensurePortalBound: () async {},
        releaseTunnel: ({int? expectedEngineId}) async {
          bgReleased.add(expectedEngineId);
        },
      );
      addTearDown(bgWebVpn.dispose);

      final bgA = bgWebVpn.register(useCampusVpn: true);
      await bgA.prepare();
      final bgB = bgWebVpn.register(useCampusVpn: true);
      bgProbe.onConnectivityChanged([ConnectivityResult.mobile]);
      await bgB.prepare();
      final bgEngineB = bgTunnel.session!.engineId;
      final bgPortB = bgTunnel.session!.proxyPort;
      expect(bgBridge.calls, ['set:$bgPortB']);

      bgTunnel.foreground = false;
      await bgB.release();
      await _settle();
      expect(bgBridge.calls, [
        'set:$bgPortB',
      ], reason: '后台未确认校内网前不得因下层陈旧直连状态错清当前 4G 代理');
      expect(bgWebVpn.appliedPort, bgPortB);

      // 回到前台且切回校内 Wi-Fi，确认 onCampus 后才安全清除代理并释放旧隧道。
      bgTunnel.foreground = true;
      bgProbe.onConnectivityChanged([ConnectivityResult.wifi]);
      await _settle();
      await _settle();
      expect(bgBridge.calls, ['set:$bgPortB', 'clear']);
      expect(bgWebVpn.appliedPort, isNull);
      expect(bgWebVpn.usingDirect, isTrue);
      expect(bgA.route.value, const CampusWebRouteDirect());
      expect(bgReleased, [bgEngineB]);
    });

    test('三态路由：校园页未就绪与失联时保持 Blocked，校内确认后切 Direct，校外走 Proxy', () async {
      final probe = CampusNetworkProbe(
        probeRequest: (_, _) async => CampusNetworkState.onCampus,
      );
      addTearDown(probe.dispose);
      probe.syncInitialConnectivity([ConnectivityResult.wifi]);
      await _settle();

      final webVpn = CampusWebVpn(
        tunnel: tunnel,
        bridge: bridge,
        detectCampusNetwork: probe.detect,
        networkEpochChanges: probe.onEpochChanged,
        ensurePortalBound: () async {},
      );
      addTearDown(webVpn.dispose);

      final app = webVpn.register(useCampusVpn: true);
      expect(
        app.route.value,
        const CampusWebRouteBlocked(),
        reason: '准备完成前必须默认阻断（fail-closed）',
      );
      await app.prepare();
      expect(app.route.value, const CampusWebRouteDirect());
      expect(bridge.campusRoutes.last, 'direct');

      probe.onConnectivityChanged([ConnectivityResult.mobile]);
      await _settle();
      await _settle();
      final port = tunnel.session!.proxyPort;
      expect(app.route.value, CampusWebRouteProxy(port));
      expect(bridge.campusRoutes.last, 'proxy:$port');

      tunnel.session = null;
      tunnel.emit(const VpnSessionChange.lost('reset', recoverable: false));
      await _settle();
      expect(app.route.value, const CampusWebRouteBlocked());
      expect(bridge.campusRoutes.last, 'blocked');
    });

    test('回归：校内直连页之上打开再关闭非校园页，中继恢复为 Direct 不卡死在 Blocked', () async {
      final probe = CampusNetworkProbe(
        probeRequest: (_, _) async => CampusNetworkState.onCampus,
      );
      addTearDown(probe.dispose);
      probe.syncInitialConnectivity([ConnectivityResult.wifi]);
      await _settle();

      final webVpn = CampusWebVpn(
        tunnel: tunnel,
        bridge: bridge,
        detectCampusNetwork: probe.detect,
        networkEpochChanges: probe.onEpochChanged,
        ensurePortalBound: () async {},
      );
      addTearDown(webVpn.dispose);

      final campusPage = webVpn.register(useCampusVpn: true);
      await campusPage.prepare();
      expect(bridge.campusRoutes.last, 'direct');

      final externalPage = webVpn.register(useCampusVpn: false);
      await externalPage.prepare();
      expect(bridge.campusRoutes.last, 'blocked');

      await externalPage.release();
      await _settle();
      expect(campusPage.route.value, const CampusWebRouteDirect());
      expect(bridge.campusRoutes.last, 'direct');
    });

    test('回归：校外 VPN 页之上压入新校园页失败退出，恢复下层页面时中继重新切回 Proxy', () async {
      final probe = CampusNetworkProbe(
        probeRequest: (_, _) async => CampusNetworkState.offCampus,
      );
      addTearDown(probe.dispose);
      probe.syncInitialConnectivity([ConnectivityResult.mobile]);
      await _settle();

      final webVpn = CampusWebVpn(
        tunnel: tunnel,
        bridge: bridge,
        detectCampusNetwork: probe.detect,
        networkEpochChanges: probe.onEpochChanged,
        ensurePortalBound: () async {},
      );
      addTearDown(webVpn.dispose);

      final pageA = webVpn.register(useCampusVpn: true);
      await pageA.prepare();
      final port = tunnel.session!.proxyPort;
      expect(bridge.campusRoutes.last, 'proxy:$port');

      // 上层校园页 B 在 ensureReady 阶段失败并释放，曾调用 setCampusBlocked。
      tunnel.failure = const PortalNetworkError('transient');
      final pageB = webVpn.register(useCampusVpn: true);
      await expectLater(pageB.prepare(), throwsA(isA<PortalNetworkError>()));
      tunnel.failure = null;
      expect(bridge.campusRoutes.last, 'blocked');

      await pageB.release();
      await _settle();
      expect(pageA.route.value, CampusWebRouteProxy(port));
      expect(bridge.campusRoutes.last, 'proxy:$port');
    });

    test('回归：后台切网瞬间撤回校内直连并阻断中继，回前台后再重评估恢复', () async {
      var probeResult = CampusNetworkState.onCampus;
      final probe = CampusNetworkProbe(
        probeRequest: (_, _) async => probeResult,
      );
      addTearDown(probe.dispose);
      probe.syncInitialConnectivity([ConnectivityResult.wifi]);
      await _settle();

      final webVpn = CampusWebVpn(
        tunnel: tunnel,
        bridge: bridge,
        detectCampusNetwork: probe.detect,
        networkEpochChanges: probe.onEpochChanged,
        ensurePortalBound: () async {},
      );
      addTearDown(webVpn.dispose);

      final page = webVpn.register(useCampusVpn: true);
      await page.prepare();
      expect(bridge.campusRoutes.last, 'direct');

      // 切到后台后网络变化：必须立即阻断中继，防止回前台前直连泄露。
      tunnel.foreground = false;
      probeResult = CampusNetworkState.offCampus;
      probe.onConnectivityChanged([ConnectivityResult.mobile]);
      await _settle();
      expect(page.route.value, const CampusWebRouteBlocked());
      expect(bridge.campusRoutes.last, 'blocked');

      // 回到前台触发恢复重评估，自动切到 VPN 代理。
      tunnel.foreground = true;
      tunnel.emit(const VpnSessionChange.lost('foreground', recoverable: true));
      await _settle();
      await _settle();
      final port = tunnel.session!.proxyPort;
      expect(page.route.value, CampusWebRouteProxy(port));
      expect(bridge.campusRoutes.last, 'proxy:$port');
    });
  });
}
