import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../auth/aia_trust.dart';
import 'vpn_log.dart';

/// 支持在不替换 Dio 适配器实例的情况下重置底层 [HttpClient] 连接池的适配器协议。
abstract interface class ResettableHttpClientAdapter
    implements HttpClientAdapter {
  /// 重置底层连接池（例如证书补链更新 [SecurityContext] 后需要重新握手）。
  void resetClients();
}

/// 可按网络世代清理直连连接池的目标。
abstract interface class DirectPoolResettable {
  /// 立即关闭旧直连连接池，避免切网后复用失效套接字。
  void discardDirectPool();
}

/// 进程级共享底层 [IOHttpClientAdapter] 连接池。
///
/// 只共享底层 TCP/TLS 传输连接池，不共享 [Dio]、拦截器、CookieJar、超时、重定向或
/// 诊断策略；各业务通过 [acquire] 获取独立逻辑句柄，单个业务调用 `dio.close()` 只会
/// 关闭并解绑自己的句柄，绝不误杀其他共享业务的连接或正在进行的请求。
class SharedHttpClientPool {
  SharedHttpClientPool({this.createHttpClient, this.securityContextProvider});

  final HttpClient Function()? createHttpClient;

  /// 可选证书上下文提供者；返回对象切换时自动优雅重置底层连接池。
  final SecurityContext Function()? securityContextProvider;
  IOHttpClientAdapter? _adapter;
  SecurityContext? _boundContext;
  int _activeHandles = 0;
  int _resetCount = 0;

  /// 当前仍处于打开状态的业务句柄数量，仅供测试校验引用计数。
  @visibleForTesting
  int get activeHandles => _activeHandles;

  /// 池被显式重置的次数，仅供测试验证统一失效行为。
  @visibleForTesting
  int get resetCount => _resetCount;

  /// 底层是否已创建并持有活跃适配器，仅供测试观测懒创建与失效状态。
  @visibleForTesting
  bool get hasUnderlyingAdapter => _adapter != null;

  /// 当前底层适配器创建时绑定的 [SecurityContext]，仅供测试验证上下文轮换。
  @visibleForTesting
  SecurityContext? get boundContext => _boundContext;

  /// 借出一个独立的逻辑适配器句柄，供单个业务 [Dio] 实例独占其生命周期。
  SharedHttpClientAdapter acquire() {
    _activeHandles++;
    return SharedHttpClientAdapter._(this);
  }

  IOHttpClientAdapter _ensureAdapter() {
    final currentContext = securityContextProvider?.call();
    if (_adapter != null &&
        securityContextProvider != null &&
        !identical(_boundContext, currentContext)) {
      reset(force: false);
    }
    if (_adapter != null) return _adapter!;
    _boundContext = currentContext;
    final factory =
        createHttpClient ??
        (securityContextProvider != null
            ? () => HttpClient(context: securityContextProvider!())
            : null);
    return _adapter = IOHttpClientAdapter(createHttpClient: factory);
  }

  Future<ResponseBody> _fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => _ensureAdapter().fetch(options, requestStream, cancelFuture);

  void _releaseHandle() {
    if (_activeHandles > 0) _activeHandles--;
  }

  /// 统一失效并重置底层连接池；活跃句柄不受影响，下次请求自动懒重建连接池。
  void reset({bool force = false}) {
    _resetCount++;
    _adapter?.close(force: force);
    _adapter = null;
    _boundContext = null;
  }
}

/// 指向 [SharedHttpClientPool] 的逻辑适配器句柄。
///
/// 调用 [close] 仅作废本句柄并归还引用计数，不关闭共享池的底层 [HttpClient]。
class SharedHttpClientAdapter implements ResettableHttpClientAdapter {
  SharedHttpClientAdapter._(this._pool);

  final SharedHttpClientPool _pool;
  bool _closed = false;

  /// 所属共享池，仅供测试校验多个业务客户端共享同一传输池。
  @visibleForTesting
  SharedHttpClientPool get pool => _pool;

  /// 本句柄是否已关闭。
  bool get isClosed => _closed;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    if (_closed) {
      return Future<ResponseBody>.error(StateError('HTTP 客户端已关闭'));
    }
    return _pool._fetch(options, requestStream, cancelFuture);
  }

  /// 优雅关闭共享池空闲连接并清空引用，避免强杀同池并发业务的在途请求。
  @override
  void resetClients() => _pool.reset(force: false);

  @override
  void close({bool force = false}) {
    if (_closed) return;
    _closed = true;
    _pool._releaseHandle();
  }
}

/// 校园网络直连与 VPN 双通道底层连接池。
///
/// 当 [owned] 为 false（共享池）时，单个 `VpnHttpClientAdapter.close()` 仅减少引用计数，
/// 不误杀其他共享同套证书信任与隧道连接器的业务客户端；当 [owned] 为 true（私有池，
/// 例如注入自定义 `connector` 或自定义 TLS 参数的场景）时，随适配器关闭一并释放底层连接。
class SharedVpnTransportPool implements DirectPoolResettable {
  SharedVpnTransportPool({required this.owned});

  /// 是否由单个适配器独占所有权；共享池为 false。
  final bool owned;

  IOHttpClientAdapter? _direct;
  IOHttpClientAdapter? _vpn;
  SecurityContext? _directContext;
  SecurityContext? _vpnContext;
  int _directGeneration = 0;
  int? _vpnSessionId;
  int? _vpnGeneration;
  bool _sessionKnown = false;
  int _activeHandles = 0;
  int _resetCount = 0;

  @visibleForTesting
  int get activeHandles => _activeHandles;

  @visibleForTesting
  int get resetCount => _resetCount;

  @visibleForTesting
  bool get hasDirectAdapter => _direct != null;

  /// 直连通道当前底层适配器的递增代次号，仅供测试验证按代次摘除守卫。
  @visibleForTesting
  int get directGeneration => _directGeneration;

  @visibleForTesting
  bool get hasVpnAdapter => _vpn != null;

  /// 直连通道当前底层适配器绑定的 [SecurityContext]，仅供测试验证上下文轮换。
  @visibleForTesting
  SecurityContext? get directBoundContext => _directContext;

  /// VPN 通道当前底层适配器绑定的 [SecurityContext]，仅供测试验证上下文轮换。
  @visibleForTesting
  SecurityContext? get vpnBoundContext => _vpnContext;

  void acquire() {
    _activeHandles++;
  }

  void release({bool force = false}) {
    if (_activeHandles > 0) _activeHandles--;
    if (owned && _activeHandles == 0) {
      _direct?.close(force: force);
      _vpn?.close(force: force);
      _direct = null;
      _vpn = null;
      _directContext = null;
      _vpnContext = null;
    }
  }

  /// 获取或懒创建直连通道底层适配器及其代次号；[securityContext] 切换时自动优雅重建。
  ({IOHttpClientAdapter adapter, int generation}) acquireDirectAdapter(
    HttpClient Function() createHttpClient, {
    SecurityContext? securityContext,
  }) {
    if (_direct != null && !identical(_directContext, securityContext)) {
      _direct?.close(force: false);
      _direct = null;
      _directContext = null;
    }
    if (_direct != null) {
      return (adapter: _direct!, generation: _directGeneration);
    }
    _directGeneration++;
    _directContext = securityContext;
    final created = IOHttpClientAdapter(createHttpClient: createHttpClient);
    _direct = created;
    return (adapter: created, generation: _directGeneration);
  }

  /// 获取或懒创建直连通道底层适配器；[securityContext] 切换时自动优雅重建。
  IOHttpClientAdapter directAdapter(
    HttpClient Function() createHttpClient, {
    SecurityContext? securityContext,
  }) => acquireDirectAdapter(
    createHttpClient,
    securityContext: securityContext,
  ).adapter;

  /// 获取或按引擎代次切换 VPN 通道底层适配器；迟到的旧代次请求使用一次性隔离适配器。
  ///
  /// [securityContext] 切换时自动优雅关闭旧适配器并重建。
  IOHttpClientAdapter vpnAdapter({
    required HttpClient Function() createVpnClient,
    int? engineId,
    int? generation,
    SecurityContext? securityContext,
  }) {
    if (generation != null &&
        _vpnGeneration != null &&
        generation < _vpnGeneration!) {
      return IOHttpClientAdapter(createHttpClient: createVpnClient);
    }
    if (_vpn != null && !identical(_vpnContext, securityContext)) {
      _vpn?.close(force: false);
      _vpn = null;
      _vpnContext = null;
    }
    if (engineId != null) {
      if (_sessionKnown && _vpnSessionId != engineId) {
        vpnLog('clients.session_changed');
        _vpn?.close();
        _vpn = null;
        _vpnContext = null;
      }
      _sessionKnown = true;
      _vpnSessionId = engineId;
      if (generation != null) _vpnGeneration = generation;
    }
    if (_vpn != null) return _vpn!;
    _vpnContext = securityContext;
    return _vpn = IOHttpClientAdapter(createHttpClient: createVpnClient);
  }

  /// 仅关闭仍引用失败引擎的连接池，迟到请求不得关闭新引擎的活跃池。
  void discardVpnPool(int? engineId) {
    if (engineId == null || _vpnSessionId != engineId) return;
    _vpn?.close(force: true);
    _vpn = null;
    _vpnContext = null;
  }

  /// 仅关闭旧直连连接池并保留 VPN 连接池，避免切网或直连失败后复用失效套接字。
  ///
  /// 真实切网或私有池可传 `force: true` 立即中断半开连接；共享池在单请求失败时
  /// 传 `force: false` 优雅摘除旧池，避免强杀同池其他并发业务的健康直连请求。
  /// 传入 [expectedGeneration] 时仅在当前直连代次匹配时摘除，防止迟到或二次调用误伤新建直连池。
  @override
  void discardDirectPool({bool force = true, int? expectedGeneration}) {
    if (expectedGeneration != null && expectedGeneration != _directGeneration) {
      return;
    }
    final direct = _direct;
    if (direct == null) return;
    _direct = null;
    _directContext = null;
    direct.close(force: force);
  }

  /// 证书上下文更新或网络切换后重置底层连接池，保留池对象供共享者懒重建。
  ///
  /// 默认走优雅关闭（`force: false`），让同池并发在途请求自然完成；私有池可传 `force: true`。
  void resetClients({bool force = false}) {
    _resetCount++;
    vpnLog('clients.reset');
    _direct?.close(force: force);
    _vpn?.close(force: force);
    _direct = null;
    _vpn = null;
    _directContext = null;
    _vpnContext = null;
  }
}

/// 进程级受管 HTTP 传输层连接池注册中心。
///
/// 按安全与信任边界隔离连接池，不合并业务 [Dio] 实例：
/// - [ownedApi]：社团自有服务（天气/公告/更新/贡献者/头像/课表分享），系统根证书，无门户 Cookie；
/// - [directPublic]：直连公网外部出口（PU/小公交），系统根证书，与自有服务隔离；
/// - [campusBootstrap]：CAS 与 VPN 控制器直连引导出口，共用 [AiaTrust.shared] 证书信任上下文；
/// - [campusVpnDefault]：默认 `vpnDio()` 校园通道（系统默认根证书）；
/// - [campusVpnTrusted]：`CampusTransport` 校园通道（共用 [AiaTrust.shared] 证书信任上下文）。
abstract final class CoreHttpPools {
  static final ownedApi = SharedHttpClientPool();

  static final directPublic = SharedHttpClientPool();

  static final campusBootstrap = SharedHttpClientPool(
    createHttpClient: AiaTrust.shared.createHttpClient,
    securityContextProvider: () => AiaTrust.shared.context,
  );

  static final campusVpnDefault = SharedVpnTransportPool(owned: false);

  static final campusVpnTrusted = SharedVpnTransportPool(owned: false);

  /// 统一重置所有校园相关的传输连接池（如网络切换或证书上下文刷新）。
  static void resetCampus({bool force = false}) {
    campusBootstrap.reset(force: force);
    campusVpnDefault.resetClients(force: force);
    campusVpnTrusted.resetClients(force: force);
  }

  /// 统一重置所有受管传输连接池（如全局网络切换或测试 teardown）。
  static void resetAll({bool force = false}) {
    ownedApi.reset(force: force);
    directPublic.reset(force: force);
    resetCampus(force: force);
  }
}
