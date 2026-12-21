import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nuist_sta_app/core/network/web_proxy_bridge.dart';
import 'package:nuist_sta_app/core/network/windows_web_proxy_relay.dart';

Future<Uint8List> _readBytes(
  StreamIterator<Uint8List> it,
  int count, {
  Duration timeout = const Duration(seconds: 3),
}) async {
  final buffer = BytesBuilder(copy: false);
  while (buffer.length < count) {
    final hasNext = await it.moveNext().timeout(timeout);
    if (!hasNext) break;
    buffer.add(it.current);
  }
  return buffer.takeBytes();
}

void main() {
  test('默认 Blocked 态立即断开新连接（fail-closed），不转发任何流量', () async {
    final relay = WindowsWebProxyRelay();
    addTearDown(relay.close);
    final port = await relay.ensureStarted();
    expect(relay.route, const CampusWebRouteBlocked());

    final client = await Socket.connect(InternetAddress.loopbackIPv4, port);
    addTearDown(client.destroy);
    client.add(const [0x05, 0x01, 0x00]);
    final chunks = await client.toList().timeout(const Duration(seconds: 3));
    expect(chunks.expand((c) => c), isEmpty);
  });

  test('Direct 态完成本机 SOCKS5 CONNECT 并双向转发数据，切回 Blocked 立即断开存量连接', () async {
    final echoServer = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(echoServer.close);
    final serverSockets = <Socket>[];
    echoServer.listen((socket) {
      serverSockets.add(socket);
      socket.listen(socket.add, onError: (_) {});
    });
    addTearDown(() {
      for (final s in serverSockets) {
        s.destroy();
      }
    });

    final relay = WindowsWebProxyRelay();
    addTearDown(relay.close);
    final relayPort = await relay.ensureStarted();
    relay.setRoute(const CampusWebRouteDirect());

    final client = await Socket.connect(
      InternetAddress.loopbackIPv4,
      relayPort,
    );
    addTearDown(client.destroy);
    final it = StreamIterator<Uint8List>(client);
    addTearDown(it.cancel);

    // SOCKS5 握手（无认证）
    client.add(const [0x05, 0x01, 0x00]);
    final greeting = await _readBytes(it, 2);
    expect(greeting, [0x05, 0x00]);

    // SOCKS5 CONNECT 127.0.0.1:<echoServer.port>
    final targetPort = echoServer.port;
    client.add([
      0x05,
      0x01,
      0x00,
      0x01,
      127,
      0,
      0,
      1,
      (targetPort >> 8) & 0xFF,
      targetPort & 0xFF,
    ]);
    final reply = await _readBytes(it, 10);
    expect(reply.sublist(0, 2), [0x05, 0x00]);

    // 双向收发数据
    client.add(utf8.encode('hello-direct'));
    final echoed = await _readBytes(it, 'hello-direct'.length);
    expect(utf8.decode(echoed), 'hello-direct');

    // 撤销直连授权切回 Blocked：存量连接必须被立即断开。
    relay.setRoute(const CampusWebRouteBlocked());
    final closed = await it.moveNext().timeout(const Duration(seconds: 3));
    expect(closed, isFalse);
  });

  test('Proxy 态透明转发字节流至上游本机 SOCKS5 端口，并随端口切换热更新', () async {
    final upstreamSockets = <Socket>[];
    addTearDown(() {
      for (final s in upstreamSockets) {
        s.destroy();
      }
    });
    Future<ServerSocket> startTaggedUpstream(String tag) async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((socket) {
        upstreamSockets.add(socket);
        socket.listen((data) {
          socket.add(utf8.encode('$tag:${utf8.decode(data)}'));
        }, onError: (_) {});
      });
      return server;
    }

    final upstream1 = await startTaggedUpstream('p1');
    final upstream2 = await startTaggedUpstream('p2');
    addTearDown(upstream1.close);
    addTearDown(upstream2.close);

    final relay = WindowsWebProxyRelay();
    addTearDown(relay.close);
    final relayPort = await relay.ensureStarted();

    relay.setRoute(CampusWebRouteProxy(upstream1.port));
    final c1 = await Socket.connect(InternetAddress.loopbackIPv4, relayPort);
    addTearDown(c1.destroy);
    final it1 = StreamIterator<Uint8List>(c1);
    addTearDown(it1.cancel);
    c1.add(utf8.encode('ping'));
    expect(utf8.decode(await _readBytes(it1, 7)), 'p1:ping');

    // 隧道重建换端口后，旧连接断开，新连接直接路由到新上游端口，且中继端口保持不变。
    relay.setRoute(CampusWebRouteProxy(upstream2.port));
    expect(await it1.moveNext().timeout(const Duration(seconds: 3)), isFalse);
    expect(await relay.ensureStarted(), relayPort);

    final c2 = await Socket.connect(InternetAddress.loopbackIPv4, relayPort);
    addTearDown(c2.destroy);
    final it2 = StreamIterator<Uint8List>(c2);
    addTearDown(it2.cancel);
    c2.add(utf8.encode('pong'));
    expect(utf8.decode(await _readBytes(it2, 7)), 'p2:pong');
  });

  test('Direct 态拒绝空域名与 0 端口并及时返回 SOCKS5 失败码', () async {
    final relay = WindowsWebProxyRelay();
    addTearDown(relay.close);
    final relayPort = await relay.ensureStarted();
    relay.setRoute(const CampusWebRouteDirect());

    // 空域名（ATYP=0x03, len=0）
    final c1 = await Socket.connect(InternetAddress.loopbackIPv4, relayPort);
    addTearDown(c1.destroy);
    final it1 = StreamIterator<Uint8List>(c1);
    addTearDown(it1.cancel);
    c1.add(const [0x05, 0x01, 0x00]);
    expect(await _readBytes(it1, 2), [0x05, 0x00]);
    c1.add(const [0x05, 0x01, 0x00, 0x03, 0x00, 0x00, 0x50]);
    final r1 = await _readBytes(it1, 10);
    expect(r1.sublist(0, 2), [0x05, 0x01]);

    // 端口为 0
    final c2 = await Socket.connect(InternetAddress.loopbackIPv4, relayPort);
    addTearDown(c2.destroy);
    final it2 = StreamIterator<Uint8List>(c2);
    addTearDown(it2.cancel);
    c2.add(const [0x05, 0x01, 0x00]);
    expect(await _readBytes(it2, 2), [0x05, 0x00]);
    c2.add(const [0x05, 0x01, 0x00, 0x01, 127, 0, 0, 1, 0x00, 0x00]);
    final r2 = await _readBytes(it2, 10);
    expect(r2.sublist(0, 2), [0x05, 0x01]);
  });
}
