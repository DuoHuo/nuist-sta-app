import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../auth/portal_exceptions.dart';
import 'shared_http_pool.dart';
import 'vpn_gateway.dart';
import 'vpn_log.dart';

export 'shared_http_pool.dart' show DirectPoolResettable;

/// 单次请求是否必须经过校园 VPN；只用于本地选路，不会发送给服务器。
const forceVpnKey = 'forceVpn';

/// 解析单次请求的强制 VPN 覆盖标记，非 bool 时抛出 [ArgumentError]。
bool resolveForceVpn(RequestOptions options, {bool fallback = false}) {
  final override = options.extra[forceVpnKey];
  if (override != null && override is! bool) {
    throw ArgumentError.value(override, forceVpnKey, '必须是 bool');
  }
  return override as bool? ?? fallback;
}

/// 清理单次请求写入 extra 的 VPN 选路与连接池元数据。
void clearVpnRequestMetadata(Map<String, dynamic> extra) {
  extra
    ..remove('vpnDio.engineId')
    ..remove('vpnDio.usedVpn')
    ..remove('vpnDio.directGeneration');
}

/// 校园网检测结果。未知时使用 VPN，不通过实际业务请求试探网络。
enum CampusNetworkState { unknown, onCampus, offCampus }

/// 可注入的校园网检测器；具体检测策略由调用方提供。
typedef CampusNetworkDetector = Future<CampusNetworkState> Function();

/// 将目标地址连接到校园隧道，返回可取消的普通 TCP 字节流。
abstract interface class VpnConnector {
  /// 域名应在隧道内解析，HTTPS 仍由调用方对原始主机进行 TLS 校验。
  Future<ConnectionTask<Socket>> connect(Uri uri);
}

/// 要求在校内直连路径也校验门户绑定状态的连接器。
abstract interface class VpnBoundConnector implements VpnConnector {
  /// 校验当前是否已绑定统一门户；未绑定时抛出 [PortalCredentialError]。
  Future<void> ensureBound();
}

/// 共享隧道的标识，用于作废仍引用旧隧道的 HTTP 连接池。
abstract interface class VpnSessionConnector implements VpnConnector {
  /// 当前已建立的隧道；尚未建立或已作废时为空。
  int? get sessionId;
}

/// 在取用已缓存的 HTTP 连接前确认隧道，包含合流等待原生恢复探测。
abstract interface class VpnPreparedConnector implements VpnSessionConnector {
  /// 原子返回本次请求锁定的会话，调用方不得再读取变化中的全局状态。
  Future<VpnSession> prepare();
}

/// 可按失败引擎精确作废并单飞恢复的共享连接器。
abstract interface class VpnRecoverableConnector
    implements VpnPreparedConnector {
  Future<void> invalidate(int engineId, {String reason = 'transport_failed'});
}

/// 本地代理返回的连接失败，保留代理状态码供传输层判定。
class VpnProxyException extends SocketException {
  VpnProxyException(this.statusCode) : super('校园 VPN 本地代理连接失败（$statusCode）');
  final int statusCode;
}

/// 与会话级 CONNECT 代理建连；HTTPS 保留原 Socket 供 SecureSocket 升级。
Future<ConnectionTask<Socket>> connectVpnProxy(
  VpnSession session,
  Uri uri,
) async {
  final task = await Socket.startConnect(
    InternetAddress.loopbackIPv4,
    session.proxyPort,
  );
  Socket? active;
  var cancelled = false;
  final opening = () async {
    final socket = await task.socket;
    active = socket;
    if (cancelled) {
      socket.destroy();
      throw const SocketException('VPN 连接已取消');
    }
    final authority =
        '${uri.host.contains(':') ? '[${uri.host}]' : uri.host}:${uri.port}';
    // 本机回环代理不设口令，与 WebView 的 SOCKS5 入口共用同一端口。
    socket.write('CONNECT $authority HTTP/1.1\r\nHost: $authority\r\n\r\n');
    await socket.flush();
    final ready = Completer<void>();
    final bytes = <int>[];
    Uint8List remainder = Uint8List(0);
    late final StreamSubscription<Uint8List> subscription;
    subscription = socket.listen(
      (chunk) {
        bytes.addAll(chunk);
        var end = -1;
        for (var i = 0; i + 3 < bytes.length; i++) {
          if (bytes[i] == 13 &&
              bytes[i + 1] == 10 &&
              bytes[i + 2] == 13 &&
              bytes[i + 3] == 10) {
            end = i + 4;
            break;
          }
        }
        if (end < 0) {
          if (bytes.length > 16384 && !ready.isCompleted) {
            ready.completeError(const SocketException('VPN 代理响应头过长'));
          }
          return;
        }
        subscription.pause();
        final first = ascii
            .decode(bytes.sublist(0, end), allowInvalid: true)
            .split('\r\n')
            .first;
        final status = int.tryParse(first.split(' ').elementAtOrNull(1) ?? '');
        remainder = Uint8List.fromList(bytes.sublist(end));
        if (status != 200) {
          ready.completeError(VpnProxyException(status ?? 502));
        } else {
          ready.complete();
        }
      },
      onError: (Object error, StackTrace stack) {
        if (!ready.isCompleted) ready.completeError(error, stack);
      },
      onDone: () {
        if (!ready.isCompleted) {
          ready.completeError(const SocketException('VPN 代理在 CONNECT 完成前关闭连接'));
        }
      },
    );
    try {
      try {
        await ready.future.timeout(const Duration(seconds: 10));
      } on TimeoutException catch (error, stack) {
        Error.throwWithStackTrace(
          PortalNetworkError(
            '校园 VPN CONNECT 建连超时',
            code: 'vpn_proxy_connect_timeout',
            stage: 'vpn.connect',
            cause: error,
            causeStackTrace: stack,
            context: {'vpn_session_id': session.engineId, 'timeout_ms': 10000},
          ),
          stack,
        );
      }
      if (cancelled) throw const SocketException('VPN 连接已取消');
      if (uri.scheme == 'https') return socket;
      return _ConnectedProxySocket(socket, subscription, remainder);
    } catch (_) {
      socket.destroy();
      rethrow;
    }
  }();
  return ConnectionTask.fromSocket(opening, () {
    cancelled = true;
    task.cancel();
    active?.destroy();
  });
}

// HTTP 继续使用已经读取过 CONNECT 响应的订阅，保留同批返回的业务字节。
class _ConnectedProxySocket extends Stream<Uint8List> implements Socket {
  _ConnectedProxySocket(this.socket, this.subscription, Uint8List remainder) {
    stream = StreamController<Uint8List>(
      onListen: () {
        if (remainder.isNotEmpty) stream.add(remainder);
        subscription.onData(stream.add);
        subscription.onError(stream.addError);
        subscription.onDone(stream.close);
        subscription.resume();
      },
      onPause: subscription.pause,
      onResume: subscription.resume,
      onCancel: subscription.cancel,
    );
  }
  final Socket socket;
  final StreamSubscription<Uint8List> subscription;
  late final StreamController<Uint8List> stream;
  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => stream.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
  @override
  void add(List<int> data) => socket.add(data);
  @override
  Future<void> addStream(Stream<List<int>> source) => socket.addStream(source);
  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      socket.addError(error, stackTrace);
  @override
  Encoding get encoding => socket.encoding;
  @override
  set encoding(Encoding value) => socket.encoding = value;
  @override
  Future<void> flush() => socket.flush();
  @override
  Future<void> close() async {
    await socket.close();
  }

  @override
  Future get done => socket.done;
  @override
  void destroy() => socket.destroy();
  @override
  void write(Object? object) => socket.write(object);
  @override
  void writeAll(Iterable objects, [String separator = '']) =>
      socket.writeAll(objects, separator);
  @override
  void writeln([Object? object = '']) => socket.writeln(object);
  @override
  void writeCharCode(int charCode) => socket.writeCharCode(charCode);
  @override
  bool setOption(SocketOption option, bool enabled) =>
      socket.setOption(option, enabled);
  @override
  Uint8List getRawOption(RawSocketOption option) => socket.getRawOption(option);
  @override
  void setRawOption(RawSocketOption option) => socket.setRawOption(option);
  @override
  int get port => socket.port;
  @override
  int get remotePort => socket.remotePort;
  @override
  InternetAddress get address => socket.address;
  @override
  InternetAddress get remoteAddress => socket.remoteAddress;
}

/// 默认幂等重放一次，仅显式标记 `idempotent: false` 的请求不重放。
class VpnIdempotentRetryInterceptor extends Interceptor {
  VpnIdempotentRetryInterceptor(this.dio, this.adapter);
  final Dio dio;
  final VpnHttpClientAdapter adapter;
  static bool isIdempotent(RequestOptions options) =>
      options.extra['idempotent'] != false;

  static bool retryable(DioException error) =>
      error.type != DioExceptionType.cancel &&
      error.error is! HandshakeException &&
      error.error is! VpnProxyException &&
      (error.error is SocketException ||
          error.error is HttpException ||
          error.type == DioExceptionType.connectionError ||
          error.type == DioExceptionType.connectionTimeout ||
          (error.error is PortalNetworkError &&
              (error.error as PortalNetworkError).code ==
                  'vpn_proxy_connect_timeout'));
  @override
  void onError(DioException err, ErrorInterceptorHandler handler) async {
    final options = err.requestOptions;
    final usedVpn = options.extra['vpnDio.usedVpn'];
    if (usedVpn is! bool ||
        options.cancelToken?.isCancelled == true ||
        !retryable(err)) {
      handler.next(err);
      return;
    }
    if (!usedVpn) {
      // Wi-Fi 刚切移动数据时系统事件可能滞后几十毫秒：
      // 仅作废探针缓存并关闭当前适配器的旧直连连接池，不误伤同进程其他并发直连请求；
      // 幂等请求重新选路切 VPN 安全重放一次。
      adapter.invalidateCampusNetwork(
        reason: 'direct_transport_failed',
        discardPools: false,
      );
      final directGeneration = options.extra['vpnDio.directGeneration'];
      adapter._discardDirectPoolOnFailure(
        expectedGeneration: directGeneration is int ? directGeneration : null,
      );
      if (!isIdempotent(options) ||
          options.extra['_vpnReplayed'] == true ||
          options.data is Stream) {
        handler.next(err);
        return;
      }
      options.extra['_vpnReplayed'] = true;
      try {
        if (options.cancelToken?.isCancelled == true) {
          throw options.cancelToken!.cancelError!;
        }
        if (options.data is FormData) {
          options.data = (options.data as FormData).clone();
        }
        clearVpnRequestMetadata(options.extra);
        final response = await dio.fetch<dynamic>(options);
        handler.resolve(response);
        return;
      } catch (failure, stack) {
        handler.next(
          failure is DioException
              ? failure
              : DioException(
                  requestOptions: options,
                  error: failure,
                  stackTrace: stack,
                ),
        );
        return;
      }
    }
    final failedId = options.extra['vpnDio.engineId'];
    adapter.discardVpnPool(failedId is int ? failedId : null);
    try {
      if (adapter.connector case final VpnRecoverableConnector connector) {
        if (failedId is int) await connector.invalidate(failedId);
        if (isIdempotent(options) &&
            options.extra['_vpnReplayed'] != true &&
            options.data is! Stream) {
          options.extra['_vpnReplayed'] = true;
          if (options.cancelToken?.isCancelled == true) {
            throw options.cancelToken!.cancelError!;
          }
          final mustUseVpn = resolveForceVpn(
            options,
            fallback: adapter.forceVpn,
          );
          var shouldUseVpn = mustUseVpn;
          if (!mustUseVpn) {
            final routeTimeout =
                options.connectTimeout ?? const Duration(seconds: 30);
            final selecting = adapter._selectRoute();
            final cancelledRoute = options.cancelToken?.whenCancel.then<bool>(
              (error) => throw error,
            );
            shouldUseVpn =
                await (cancelledRoute == null
                        ? selecting
                        : Future.any<bool>([selecting, cancelledRoute]))
                    .timeout(
                      routeTimeout,
                      onTimeout: () => throw DioException.connectionTimeout(
                        requestOptions: options,
                        timeout: routeTimeout,
                      ),
                    );
          }
          if (shouldUseVpn) {
            final preparing = connector is VpnGateway
                ? connector.ensureReady()
                : connector.prepare();
            final cancelled = options.cancelToken?.whenCancel.then<VpnSession>(
              (error) => throw error,
            );
            await (cancelled == null
                    ? preparing
                    : Future.any<VpnSession>([preparing, cancelled]))
                .timeout(
                  adapter.preparationTimeout,
                  onTimeout: () => throw DioException.connectionTimeout(
                    requestOptions: options,
                    timeout: adapter.preparationTimeout,
                    error: PortalNetworkError(
                      '校园网络准备超时，请检查网络后重试',
                      code: 'request_preparation_timeout',
                      stage: 'request.prepare',
                      context: {
                        'timeout_ms': adapter.preparationTimeout.inMilliseconds,
                      },
                    ),
                  ),
                );
          }
          if (options.cancelToken?.isCancelled == true) {
            throw options.cancelToken!.cancelError!;
          }
          if (options.data is FormData) {
            options.data = (options.data as FormData).clone();
          }
          clearVpnRequestMetadata(options.extra);
          final response = await dio.fetch<dynamic>(options);
          handler.resolve(response);
          return;
        }
      } else {
        handler.next(err);
        return;
      }
      handler.next(
        err.copyWith(
          error: PortalNetworkError(
            '校园 VPN 连接中断，请重试',
            code: 'vpn_transport_failed',
            stage: 'vpn.transport',
            cause: err,
            causeStackTrace: err.stackTrace,
            context: {'method': options.method, 'host': options.uri.host},
          ),
        ),
      );
    } catch (failure, stack) {
      handler.next(
        failure is DioException
            ? failure
            : DioException(
                requestOptions: options,
                error: failure,
                stackTrace: stack,
              ),
      );
    }
  }
}

/// Dio 的校园网络适配器，分别持有直连与 VPN 的 HTTP 连接池。
///
/// 传入共享 [sharedPool] 时，仅共享底层直连与 VPN 传输连接池，保留各业务独立的
/// [Dio]、拦截器、CookieJar 与关闭生命周期；关闭单个适配器不会误杀其他共享业务。
class VpnHttpClientAdapter
    implements ResettableHttpClientAdapter, DirectPoolResettable {
  VpnHttpClientAdapter({
    required this.connector,
    this.detectCampusNetwork,
    this.forceVpn = false,
    this.preparationTimeout = const Duration(seconds: 70),
    this.securityContext,
    this.securityContextProvider,
    this.onBadCertificate,
    this._onInvalidateCampusNetwork,
    HttpClient Function()? createHttpClient,
    SharedVpnTransportPool? sharedPool,
  }) : _createHttpClient = createHttpClient ?? HttpClient.new,
       _pool = sharedPool ?? SharedVpnTransportPool(owned: true) {
    _pool.acquire();
  }

  final VpnConnector connector;
  final CampusNetworkDetector? detectCampusNetwork;
  final bool forceVpn;

  /// VPN 隧道冷启动/恢复准备的独立超时，避免被短 connectTimeout 提前截断。
  final Duration preparationTimeout;
  final SecurityContext? securityContext;

  /// 证书缓存到期重建时取得最新上下文，不捕获过期对象。
  final SecurityContext Function()? securityContextProvider;
  final bool Function(X509Certificate, String, int)? onBadCertificate;
  final void Function({String reason, bool discardPools})?
  _onInvalidateCampusNetwork;
  final HttpClient Function() _createHttpClient;
  final SharedVpnTransportPool _pool;
  bool _closed = false;

  /// 供网络探针挂载的底层直连连接池目标。
  ///
  /// 共享池场景下返回底层常驻池，避免短生命周期业务适配器关闭并被回收后脱离探针管辖；
  /// 私有池场景下随当前适配器独占释放。
  DirectPoolResettable get directPoolTarget => _pool;

  /// 底层直连/VPN 传输池，仅供测试校验共享关系与关闭语义。
  @visibleForTesting
  SharedVpnTransportPool get pool => _pool;

  /// 仅关闭仍引用失败引擎的连接池，迟到请求不得关闭新池。
  void discardVpnPool(int? engineId) => _pool.discardVpnPool(engineId);

  /// 关闭旧直连连接池，保留适配器与 VPN 池。
  ///
  /// 真实切网或私有池调用默认 `force: true` 立即中断半开连接；
  /// 单请求直连失败时对共享池传 `force: false` 优雅摘除，避免误杀并发直连请求。
  @override
  void discardDirectPool({bool force = true}) {
    if (_closed && !_pool.owned) return;
    _pool.discardDirectPool(force: force);
  }

  /// 单次直连传输失败时按请求所属直连代次摘除旧直连连接池。
  ///
  /// 共享池采用优雅关闭（`force: false`）并校验 [expectedGeneration]，既不强杀并发直连请求，
  /// 也不误伤并发重建的新直连池，且使 `_fetch` 与重试拦截器的二次调用自然幂等。
  void _discardDirectPoolOnFailure({required int? expectedGeneration}) {
    if (expectedGeneration == null) return;
    if (_closed && !_pool.owned) return;
    _pool.discardDirectPool(
      force: _pool.owned,
      expectedGeneration: expectedGeneration,
    );
  }

  /// 直连传输失败时通知探针立即作废当前世代缓存；默认仅由当前适配器清理自身直连池。
  void invalidateCampusNetwork({
    String reason = 'direct_transport_failed',
    bool discardPools = false,
  }) {
    _onInvalidateCampusNetwork?.call(
      reason: reason,
      discardPools: discardPools,
    );
  }

  /// 证书上下文更新后关闭旧连接池，保留适配器和选路配置。
  ///
  /// 共享池采用优雅关闭（`force: false`），避免强杀同池其他并发业务的在途请求；
  /// 私有池仍立即强制关闭（`force: true`）。
  @override
  void resetClients() => _pool.resetClients(force: _pool.owned);

  /// 创建使用指定出口的短期客户端，供证书补链等附属请求使用。
  HttpClient createRoutedClient({required bool useVpn, VpnSession? session}) {
    final client = _createHttpClient();
    if (useVpn) {
      client.findProxy = (_) => 'DIRECT';
      client.connectionFactory = (uri, proxyHost, proxyPort) =>
          _connect(uri, session: session);
    }
    return client;
  }

  /// TLS 预补链沿用与普通请求相同的选路策略，不试探业务接口。
  Future<HttpClient> createPreparationClient({bool? forceVpn}) async {
    final mustUseVpn = forceVpn ?? this.forceVpn;
    final useVpn = mustUseVpn || await _selectRoute();
    if (!useVpn && connector is VpnBoundConnector) {
      await (connector as VpnBoundConnector).ensureBound();
    }
    VpnSession? session;
    if (useVpn && connector is VpnPreparedConnector) {
      final prepared = connector as VpnPreparedConnector;
      if (mustUseVpn && prepared is VpnGateway) {
        session = await prepared.ensureReady();
      } else {
        final locked = await prepared.prepare();
        session = locked.engineId <= 0 && prepared is VpnGateway
            ? await prepared.ensureReady()
            : locked;
      }
    }
    return createRoutedClient(
      useVpn: useVpn,
      session: connector is VpnGateway ? session : null,
    );
  }

  IOHttpClientAdapter _vpnAdapter({VpnSession? session}) {
    final currentContext = securityContextProvider?.call() ?? securityContext;
    final engineId =
        session?.engineId ??
        (connector is VpnPreparedConnector
            ? null
            : connector is VpnSessionConnector
            ? (connector as VpnSessionConnector).sessionId
            : null);
    final boundSession = connector is VpnGateway ? session : null;
    return _pool.vpnAdapter(
      createVpnClient: () =>
          createRoutedClient(useVpn: true, session: boundSession),
      engineId: engineId,
      generation: session?.generation,
      securityContext: currentContext,
    );
  }

  Future<ConnectionTask<Socket>> _connect(
    Uri uri, {
    VpnSession? session,
  }) async {
    final log = VpnConnectionLog(uri);
    final task = await log.run(
      () => session == null
          ? connector.connect(uri)
          : connectVpnProxy(session, uri),
    );
    var cancelled = false;
    Socket? active;
    final socket = task.socket.then<Socket>((raw) async {
      active = raw;
      if (cancelled) {
        raw.destroy();
        throw const SocketException('VPN 连接已取消');
      }
      if (uri.scheme != 'https') return raw;
      try {
        // 自定义 connectionFactory 时 HttpClient 不会自动执行 TLS 握手。
        final secure = await SecureSocket.secure(
          raw,
          host: uri.host,
          context: securityContextProvider?.call() ?? securityContext,
          onBadCertificate: (certificate) =>
              onBadCertificate?.call(certificate, uri.host, uri.port) ?? false,
        );
        active = secure;
        log.write('tls.ready');
        if (cancelled) {
          secure.destroy();
          throw const SocketException('VPN 连接已取消');
        }
        return secure;
      } catch (error) {
        log.write('tls.failed', error: error);
        raw.destroy();
        rethrow;
      }
    });
    return ConnectionTask.fromSocket(socket, () {
      cancelled = true;
      task.cancel();
      active?.destroy();
    });
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final log = VpnRequestLog.start(options)!;
    return log.run(() => _fetch(options, requestStream, cancelFuture, log));
  }

  Future<ResponseBody> _fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
    VpnRequestLog? log,
  ) async {
    var useVpn = false;
    var cancelled = false;
    int? directGeneration;
    VpnSession? session;
    VpnGateway? trackedGateway;
    var streamOwnsTracking = false;
    void releaseVpnRequest() {
      final gateway = trackedGateway;
      if (gateway == null) return;
      trackedGateway = null;
      gateway.endVpnRequest();
    }

    try {
      clearVpnRequestMetadata(options.extra);
      log?.route = '选路中';
      if (_closed) throw StateError('VPN 客户端已关闭');
      if (!['http', 'https'].contains(options.uri.scheme)) {
        throw ArgumentError('vpnDio 仅支持 HTTP 和 HTTPS');
      }
      final mustUseVpn = resolveForceVpn(options, fallback: forceVpn);
      final aborted = Completer<bool>();
      if (cancelFuture != null) {
        unawaited(
          cancelFuture
              .whenComplete(() {
                cancelled = true;
                if (!aborted.isCompleted) aborted.complete(true);
              })
              .then<void>((_) {}, onError: (Object _, StackTrace _) {}),
        );
      }
      final selection = mustUseVpn ? Future.value(true) : _selectRoute();
      useVpn = await Future.any([selection, aborted.future]).timeout(
        options.connectTimeout ?? const Duration(seconds: 30),
        onTimeout: () => throw DioException.connectionTimeout(
          requestOptions: options,
          timeout: options.connectTimeout ?? const Duration(seconds: 30),
        ),
      );
      if (cancelled) {
        throw DioException.requestCancelled(
          requestOptions: options,
          reason: '请求已取消',
        );
      }
      if (_closed) throw StateError('VPN 客户端已关闭');
      log?.route = useVpn ? (mustUseVpn ? 'VPN（强制）' : 'VPN') : '直连';
      if (!useVpn && connector is VpnBoundConnector) {
        final bound = (connector as VpnBoundConnector).ensureBound();
        await Future.any<void>([
          bound,
          aborted.future.then<void>(
            (_) => throw DioException.requestCancelled(
              requestOptions: options,
              reason: '请求已取消',
            ),
          ),
        ]).timeout(
          options.connectTimeout ?? const Duration(seconds: 10),
          onTimeout: () => throw DioException.connectionTimeout(
            requestOptions: options,
            timeout: options.connectTimeout ?? const Duration(seconds: 10),
          ),
        );
        if (cancelled) {
          throw DioException.requestCancelled(
            requestOptions: options,
            reason: '请求已取消',
          );
        }
        if (_closed) throw StateError('VPN 客户端已关闭');
      }
      if (useVpn && connector is VpnGateway) {
        final gateway = connector as VpnGateway;
        gateway.beginVpnRequest();
        trackedGateway = gateway;
      }
      if (useVpn && connector is VpnPreparedConnector) {
        final prepared = connector as VpnPreparedConnector;
        Future<VpnSession> prepareSession() async {
          if (mustUseVpn && prepared is VpnGateway) {
            return prepared.ensureReady();
          }
          final locked = await prepared.prepare();
          if (locked.engineId <= 0 && prepared is VpnGateway) {
            return prepared.ensureReady();
          }
          return locked;
        }

        session =
            await Future.any<VpnSession>([
              prepareSession(),
              aborted.future.then<VpnSession>(
                (_) => throw DioException.requestCancelled(
                  requestOptions: options,
                  reason: '请求已取消',
                ),
              ),
            ]).timeout(
              preparationTimeout,
              onTimeout: () => throw DioException.connectionTimeout(
                requestOptions: options,
                timeout: preparationTimeout,
                error: PortalNetworkError(
                  '校园网络准备超时，请检查网络后重试',
                  code: 'request_preparation_timeout',
                  stage: 'request.prepare',
                  context: {'timeout_ms': preparationTimeout.inMilliseconds},
                ),
              ),
            );
        if (cancelled) {
          throw DioException.requestCancelled(
            requestOptions: options,
            reason: '请求已取消',
          );
        }
        if (_closed) throw StateError('VPN 客户端已关闭');
      }
      // 准备阶段完成后再标记实际出口，避免准备超时/失败误触发传输断连重放。
      options.extra['vpnDio.usedVpn'] = useVpn;
      if (useVpn && session != null) {
        options.extra['vpnDio.engineId'] = session.engineId;
      } else if (useVpn &&
          connector is VpnSessionConnector &&
          connector is! VpnPreparedConnector) {
        options.extra['vpnDio.engineId'] =
            (connector as VpnSessionConnector).sessionId;
      } else {
        options.extra.remove('vpnDio.engineId');
      }
      final IOHttpClientAdapter targetAdapter;
      if (!useVpn) {
        final currentContext =
            securityContextProvider?.call() ?? securityContext;
        final direct = _pool.acquireDirectAdapter(
          _createHttpClient,
          securityContext: currentContext,
        );
        directGeneration = direct.generation;
        options.extra['vpnDio.directGeneration'] = directGeneration;
        targetAdapter = direct.adapter;
      } else {
        targetAdapter = _vpnAdapter(session: session);
      }
      final response = await targetAdapter.fetch(
        options,
        requestStream,
        cancelFuture,
      );
      if (cancelled) {
        _discardResponseStream(response.stream);
        throw DioException.requestCancelled(
          requestOptions: options,
          reason: '请求已取消',
        );
      }
      if (log?.managedByInterceptor == false) {
        log?.complete(
          response.statusCode,
          options.uri,
          response.headers[HttpHeaders.locationHeader]?.firstOrNull,
        );
      }
      if (trackedGateway != null) {
        final sourceStream = response.stream;
        var streamListened = false;
        var sourceDiscarded = false;
        void discardUnlistenedSource() {
          if (streamListened || sourceDiscarded) return;
          sourceDiscarded = true;
          _discardResponseStream(sourceStream);
        }

        final wrapped = ResponseBody(
          _trackResponseStream(
            sourceStream,
            onListened: () => streamListened = true,
            onComplete: releaseVpnRequest,
          ),
          response.statusCode,
          statusMessage: response.statusMessage,
          isRedirect: response.isRedirect,
          redirects: response.redirects,
          headers: response.headers,
          onClose: () {
            releaseVpnRequest();
            discardUnlistenedSource();
          },
        )..extra = response.extra;
        streamOwnsTracking = true;
        if (cancelFuture != null) {
          unawaited(
            cancelFuture
                .whenComplete(() {
                  if (!streamListened) {
                    releaseVpnRequest();
                    discardUnlistenedSource();
                  }
                })
                .then<void>((_) {}, onError: (Object _, StackTrace _) {}),
          );
        }
        return wrapped;
      }
      return response;
    } catch (error) {
      if (log?.managedByInterceptor == false) {
        log?.fail(
          error,
          status: error is DioException ? error.response?.statusCode : null,
        );
      }
      final failure = error is DioException
          ? error
          : DioException(requestOptions: options, error: error);
      if (!cancelled && VpnIdempotentRetryInterceptor.retryable(failure)) {
        if (useVpn) {
          final id = options.extra['vpnDio.engineId'];
          discardVpnPool(id is int ? id : null);
        } else if (options.extra['vpnDio.usedVpn'] == false) {
          _discardDirectPoolOnFailure(expectedGeneration: directGeneration);
        }
      }
      rethrow;
    } finally {
      if (!streamOwnsTracking) {
        releaseVpnRequest();
      }
    }
  }

  static void _discardResponseStream(Stream<Uint8List> source) {
    try {
      unawaited(
        source
            .listen((_) {}, onError: (Object _, StackTrace _) {})
            .cancel()
            .then<void>((_) {}, onError: (Object _, StackTrace _) {}),
      );
    } catch (_) {}
  }

  static Stream<Uint8List> _trackResponseStream(
    Stream<Uint8List> source, {
    required void Function() onListened,
    required void Function() onComplete,
  }) {
    late StreamController<Uint8List> controller;
    StreamSubscription<Uint8List>? subscription;
    controller = StreamController<Uint8List>(
      onListen: () {
        onListened();
        try {
          subscription = source.listen(
            controller.add,
            onError: controller.addError,
            onDone: () {
              onComplete();
              unawaited(controller.close());
            },
            cancelOnError: false,
          );
        } catch (_) {
          onComplete();
          rethrow;
        }
      },
      onPause: () => subscription?.pause(),
      onResume: () => subscription?.resume(),
      onCancel: () {
        onComplete();
        return subscription?.cancel();
      },
    );
    return controller.stream;
  }

  Future<bool> _selectRoute() async {
    final detector = detectCampusNetwork;
    if (detector == null) return true;
    return await detector() != CampusNetworkState.onCampus;
  }

  @override
  void close({bool force = false}) {
    if (_closed) return;
    _closed = true;
    _pool.release(force: force);
  }
}
