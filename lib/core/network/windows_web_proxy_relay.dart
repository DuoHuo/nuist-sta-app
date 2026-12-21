import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import '../logging/app_log.dart';
import 'web_proxy_bridge.dart';

/// Windows WebView2 校园通道的进程级单端口回环 SOCKS5 中继。
///
/// 校园通道的 WebView2 环境固定指向 `127.0.0.1:$port`，避免每次 VPN 重连换端口或
/// 校内/校外切换时重建 `WebViewEnvironment` 造成进程泄漏、目录堆积和 Cookie 丢失。
///
/// 三态语义：
/// - [CampusWebRouteBlocked]：立即拒绝新连接并断开存量转发（fail-closed）；
/// - [CampusWebRouteProxy]：将原始 TCP 流透明转发到 Rust VPN 本机 SOCKS5 端口；
/// - [CampusWebRouteDirect]：在本机完成最小 SOCKS5 `CONNECT` 握手后直连目标主机。
class WindowsWebProxyRelay {
  WindowsWebProxyRelay();

  /// 应用进程级共享实例。
  static final instance = WindowsWebProxyRelay();

  static final _log = AppLog.logger('core.network.windows_web_relay');
  static const _handshakeTimeout = Duration(seconds: 10);

  ServerSocket? _server;
  Future<int>? _starting;
  CampusWebRoute _route = const CampusWebRouteBlocked();
  int _routeGeneration = 0;
  final _activeSockets = <Socket>{};
  bool _closed = false;

  /// 当前监听的本机回环端口；尚未启动或已关闭时为 null。
  int? get port => _server?.port;

  /// 当前生效的路由状态。
  CampusWebRoute get route => _route;

  /// 幂等启动本机回环监听并返回固定端口。
  Future<int> ensureStarted() {
    if (_closed) {
      return Future.error(StateError('WindowsWebProxyRelay 已关闭'));
    }
    final existing = _server;
    if (existing != null) return Future.value(existing.port);
    return _starting ??= _bind();
  }

  Future<int> _bind() async {
    try {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      if (_closed) {
        await server.close();
        throw StateError('WindowsWebProxyRelay 已关闭');
      }
      _server = server;
      server.listen(
        _handleClient,
        onError: (Object error, StackTrace stackTrace) {
          _log.warning(
            'relay.accept_error',
            error: error,
            stackTrace: stackTrace,
          );
        },
      );
      _log.info('relay.started', fields: {'port': server.port});
      return server.port;
    } catch (_) {
      _starting = null;
      rethrow;
    }
  }

  /// 热切换路由状态；撤销授权或切换上游端口时立即断开存量转发连接。
  void setRoute(CampusWebRoute next) {
    final prev = _route;
    if (prev == next) return;
    _route = next;
    final mustDrain =
        next is CampusWebRouteBlocked ||
        prev is CampusWebRouteProxy ||
        (prev is CampusWebRouteDirect && next is CampusWebRouteProxy);
    if (mustDrain) {
      _routeGeneration++;
      _closeActiveConnections();
    }
  }

  /// 关闭监听并断开所有活跃连接（主要用于测试清理）。
  Future<void> close() async {
    _closed = true;
    _route = const CampusWebRouteBlocked();
    _routeGeneration++;
    _closeActiveConnections();
    final server = _server;
    _server = null;
    _starting = null;
    if (server != null) {
      try {
        await server.close();
      } catch (_) {}
    }
  }

  void _track(Socket socket) {
    _activeSockets.add(socket);
  }

  void _untrack(Socket socket) {
    _activeSockets.remove(socket);
  }

  void _closeActiveConnections() {
    final snapshot = List<Socket>.of(_activeSockets);
    _activeSockets.clear();
    for (final socket in snapshot) {
      try {
        socket.destroy();
      } catch (_) {}
    }
  }

  void _handleClient(Socket client) {
    final current = _route;
    final generation = _routeGeneration;
    if (_closed || current is CampusWebRouteBlocked) {
      _safeDestroy(client);
      return;
    }
    _safeNoDelay(client);
    _track(client);
    if (current is CampusWebRouteProxy) {
      unawaited(_forwardProxy(client, current.port, generation));
    } else {
      unawaited(_forwardDirectSocks5(client, generation));
    }
  }

  Future<void> _forwardProxy(
    Socket client,
    int upstreamPort,
    int generation,
  ) async {
    Socket? upstream;
    try {
      upstream = await Socket.connect(
        InternetAddress.loopbackIPv4,
        upstreamPort,
        timeout: const Duration(seconds: 5),
      );
      if (_closed ||
          generation != _routeGeneration ||
          _route != CampusWebRouteProxy(upstreamPort)) {
        _safeDestroy(upstream);
        _safeDestroy(client);
        return;
      }
      _safeNoDelay(upstream);
      _track(upstream);
      await _pipePair(client, upstream, client, upstream);
    } catch (_) {
      _safeDestroy(upstream);
      _safeDestroy(client);
    } finally {
      _untrack(client);
      if (upstream != null) _untrack(upstream);
      _safeDestroy(upstream);
      _safeDestroy(client);
    }
  }

  Future<void> _forwardDirectSocks5(Socket client, int generation) async {
    final reader = _SocketReader(client);
    Socket? upstream;
    try {
      final target = await _readSocks5ConnectTarget(
        client,
        reader,
      ).timeout(_handshakeTimeout);
      if (target == null) return;

      // 建连前再次确认仍处于同一代直连授权态。
      if (_closed ||
          generation != _routeGeneration ||
          _route is! CampusWebRouteDirect) {
        await _replyAndClose(client, const [
          0x05,
          0x02,
          0x00,
          0x01,
          0,
          0,
          0,
          0,
          0,
          0,
        ]);
        return;
      }

      try {
        upstream = await Socket.connect(
          target.host,
          target.port,
          timeout: const Duration(seconds: 15),
        );
      } catch (_) {
        await _replyAndClose(client, const [
          0x05,
          0x05,
          0x00,
          0x01,
          0,
          0,
          0,
          0,
          0,
          0,
        ]);
        return;
      }

      if (_closed ||
          generation != _routeGeneration ||
          _route is! CampusWebRouteDirect) {
        _safeDestroy(upstream);
        _safeDestroy(client);
        return;
      }
      _safeNoDelay(upstream);
      _track(upstream);
      client.add(const [0x05, 0x00, 0x00, 0x01, 0, 0, 0, 0, 0, 0]);
      await _pipePair(reader.remainingStream(), upstream, client, upstream);
    } catch (_) {
      _safeDestroy(upstream);
      _safeDestroy(client);
    } finally {
      await reader.cancel();
      _untrack(client);
      if (upstream != null) _untrack(upstream);
      _safeDestroy(upstream);
      _safeDestroy(client);
    }
  }

  Future<({Object host, int port})?> _readSocks5ConnectTarget(
    Socket client,
    _SocketReader reader,
  ) async {
    // 1. SOCKS5 握手：VER(1) + NMETHODS(1) + METHODS(NMETHODS)
    final head = await reader.readExact(2);
    if (head == null || head[0] != 0x05) {
      _safeDestroy(client);
      return null;
    }
    final nMethods = head[1];
    final methods = await reader.readExact(nMethods);
    if (methods == null || !methods.contains(0x00)) {
      await _replyAndClose(client, const [0x05, 0xFF]);
      return null;
    }
    client.add(const [0x05, 0x00]);

    // 2. SOCKS5 请求：VER(1) + CMD(1) + RSV(1) + ATYP(1)
    final req = await reader.readExact(4);
    if (req == null || req[0] != 0x05) {
      _safeDestroy(client);
      return null;
    }
    if (req[1] != 0x01) {
      // 仅支持 CONNECT。
      await _replyAndClose(client, const [
        0x05,
        0x07,
        0x00,
        0x01,
        0,
        0,
        0,
        0,
        0,
        0,
      ]);
      return null;
    }
    final atyp = req[3];
    final Object targetHost;
    switch (atyp) {
      case 0x01:
        final addr = await reader.readExact(4);
        if (addr == null) {
          _safeDestroy(client);
          return null;
        }
        targetHost = InternetAddress.fromRawAddress(addr);
      case 0x03:
        final lenBytes = await reader.readExact(1);
        if (lenBytes == null) {
          _safeDestroy(client);
          return null;
        }
        if (lenBytes[0] == 0) {
          await _replyAndClose(client, const [
            0x05,
            0x01,
            0x00,
            0x01,
            0,
            0,
            0,
            0,
            0,
            0,
          ]);
          return null;
        }
        final domainBytes = await reader.readExact(lenBytes[0]);
        if (domainBytes == null) {
          _safeDestroy(client);
          return null;
        }
        targetHost = utf8.decode(domainBytes);
      case 0x04:
        final addr = await reader.readExact(16);
        if (addr == null) {
          _safeDestroy(client);
          return null;
        }
        targetHost = InternetAddress.fromRawAddress(addr);
      default:
        await _replyAndClose(client, const [
          0x05,
          0x08,
          0x00,
          0x01,
          0,
          0,
          0,
          0,
          0,
          0,
        ]);
        return null;
    }
    final portBytes = await reader.readExact(2);
    if (portBytes == null) {
      _safeDestroy(client);
      return null;
    }
    final dstPort = (portBytes[0] << 8) | portBytes[1];
    if (dstPort == 0) {
      await _replyAndClose(client, const [
        0x05,
        0x01,
        0x00,
        0x01,
        0,
        0,
        0,
        0,
        0,
        0,
      ]);
      return null;
    }
    return (host: targetHost, port: dstPort);
  }

  /// 双向转发：通过 `Socket.addStream` 提供原生背压，正常 EOF 半关闭，异常时双向销毁防悬挂。
  Future<void> _pipePair(
    Stream<Uint8List> clientSource,
    Stream<Uint8List> upstreamSource,
    Socket client,
    Socket upstream,
  ) async {
    Future<void> pipeOneWay(
      Stream<Uint8List> source,
      Socket sink,
      Socket peer,
    ) async {
      try {
        await sink.addStream(source);
        await sink.close().catchError((Object _) {});
      } catch (_) {
        _safeDestroy(sink);
        _safeDestroy(peer);
      }
    }

    await Future.wait([
      pipeOneWay(clientSource, upstream, client),
      pipeOneWay(upstreamSource, client, upstream),
    ]);
  }

  static Future<void> _replyAndClose(Socket client, List<int> reply) async {
    try {
      client.add(reply);
      await client.flush().timeout(const Duration(milliseconds: 200));
    } catch (_) {}
    _safeDestroy(client);
  }

  static void _safeNoDelay(Socket socket) {
    try {
      socket.setOption(SocketOption.tcpNoDelay, true);
    } catch (_) {}
  }

  static void _safeDestroy(Socket? socket) {
    if (socket == null) return;
    try {
      socket.destroy();
    } catch (_) {}
  }
}

class _SocketReader {
  _SocketReader(Socket socket) : _iterator = StreamIterator<Uint8List>(socket);

  final StreamIterator<Uint8List> _iterator;
  Uint8List _head = Uint8List(0);
  int _offset = 0;

  Future<Uint8List?> readExact(int count) async {
    final out = Uint8List(count);
    var filled = 0;
    while (filled < count) {
      if (_offset < _head.length) {
        final take = math.min(count - filled, _head.length - _offset);
        out.setRange(filled, filled + take, _head, _offset);
        _offset += take;
        filled += take;
        continue;
      }
      if (!await _iterator.moveNext()) return null;
      _head = _iterator.current;
      _offset = 0;
    }
    return out;
  }

  Stream<Uint8List> remainingStream() async* {
    if (_offset < _head.length) {
      final tail = Uint8List.sublistView(_head, _offset);
      _offset = _head.length;
      yield tail;
    }
    while (await _iterator.moveNext()) {
      yield _iterator.current;
    }
  }

  Future<void> cancel() async {
    try {
      await _iterator.cancel();
    } catch (_) {}
  }
}
