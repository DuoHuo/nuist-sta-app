import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nuist_sta_app/core/auth/portal_exceptions.dart';
import 'package:nuist_sta_app/core/network/campus_web_vpn.dart';
import 'package:nuist_sta_app/core/network/vpn_gateway.dart';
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
  Completer<void>? setGate;

  @override
  Future<bool> isSupported() async => supported;

  @override
  Future<void> setOverride(int port) async {
    calls.add('set:$port');
    await setGate?.future;
  }

  @override
  Future<void> clearOverride() async => calls.add('clear');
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
}
