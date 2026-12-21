import 'dart:async';

import 'package:flutter/foundation.dart';

import '../auth/portal_exceptions.dart';
import '../config/campus_config.dart';
import '../debug/debug_environment.dart';
import '../logging/app_log.dart';
import 'campus_network_probe.dart';
import 'vpn_gateway.dart';
import 'vpn_http_adapter.dart';
import 'web_proxy_bridge.dart';

export 'web_proxy_bridge.dart'
    show
        CampusWebRoute,
        CampusWebRouteBlocked,
        CampusWebRouteDirect,
        CampusWebRouteProxy;

/// 决定应用内 WebView 是否经内置校园 VPN 访问网络。
///
/// Android 的 WebView 代理对整个进程生效，同一时刻只能有一种设置，因此按「栈顶
/// 为准」：每个 WebView 页面打开时 [register]、加载前 `await` 一次
/// [CampusWebVpnLease.prepare]、销毁时 [CampusWebVpnLease.release]。栈顶页面要求
/// 走校园网络时，若探针确认位于校内网且已绑定统一门户，则清除代理走校内直连；
/// 否则 WebView 全部流量经 Rust 引擎的本机 SOCKS5 端口进入隧道。不走校园网络的
/// 页面同样必须登记，否则会沿用下层页面的代理。
///
/// 所有代理设置在单条队列中串行执行，每次执行都按当时最新的栈顶与隧道会话决定，
/// 迟到的旧设置不会覆盖新状态。隧道建立在队列之外等待，慢速重连不会拖住其他页面。
class CampusWebVpn {
  /// 可注入隧道、原生桥接与校内网络探针供测试替换。
  CampusWebVpn({
    required this._tunnel,
    this._bridge = const WebProxyBridge(),
    this._detectCampusNetwork,
    this._networkEpochChanges,
    this._ensurePortalBound,
    this._releaseTunnel,
  });

  /// 与全部校园客户端共享 [VpnGateway.instance] 和 [CampusNetworkProbe.instance] 的默认实例。
  static final instance = CampusWebVpn(
    tunnel: VpnGateway.instance,
    networkEpochChanges: CampusNetworkProbe.instance.onEpochChanged,
  );

  static final _log = AppLog.logger('core.network.web_vpn');

  final VpnSessionSource _tunnel;
  final WebProxyBridge _bridge;
  final CampusNetworkDetector? _detectCampusNetwork;
  final Stream<int>? _networkEpochChanges;
  final Future<void> Function()? _ensurePortalBound;
  final Future<void> Function({int? expectedEngineId})? _releaseTunnel;
  final _stack = <CampusWebVpnLease>[];
  StreamSubscription<VpnSessionChange>? _subscription;
  StreamSubscription<int>? _epochSubscription;
  Future<void> _queue = Future.value();
  Future<bool>? _supported;
  int? _appliedPort;
  int? _appliedEngineId;
  CampusWebRoute _appliedCampusRoute = const CampusWebRouteBlocked();
  bool _reconnecting = false;
  int? _reconnectingSeq;
  int _routeSyncSeq = 0;

  /// 最近一次就绪之后发生过的主动停止原因（断网、解绑）；隧道再次就绪或校内直连校验通过时清空。
  String? _stopReason;
  int _stopReasonVersion = 0;

  /// 当前 WebView 代理指向的本机端口；未覆盖时为 null。
  @visibleForTesting
  int? get appliedPort => _appliedPort;

  /// 当前栈顶页面是否处于校内直连放行模式。
  @visibleForTesting
  bool get usingDirect => _stack.lastOrNull?._usingDirect ?? false;

  CampusNetworkDetector? get _activeDetector =>
      _detectCampusNetwork ?? VpnGateway.campusNetworkDetector;

  /// 原生网页不会经过 Dio。调试服务接管的公告禁止绕过网络出口访问原站。
  static bool canLoad(Uri target) =>
      target.host != CampusHosts.bulletin.toLowerCase() ||
      !DebugModule.bulletin.mocked;

  /// 登记一个 WebView 页面并压入栈顶。
  ///
  /// [onLost] 在页面已就绪后隧道失效且无法自动恢复时调用，页面应显示错误页并提供重试。
  CampusWebVpnLease register({
    required bool useCampusVpn,
    void Function(PortalException error)? onLost,
  }) {
    _subscription ??= _tunnel.changes.listen(_onChange);
    _epochSubscription ??= _networkEpochChanges?.listen(_onNetworkEpochChanged);
    final lease = CampusWebVpnLease._(this, useCampusVpn, onLost);
    _stack.add(lease);
    return lease;
  }

  /// 测试结束时释放订阅。
  @visibleForTesting
  Future<void> dispose() async {
    await _subscription?.cancel();
    _subscription = null;
    await _epochSubscription?.cancel();
    _epochSubscription = null;
  }

  Future<void> _checkPortalBound() async {
    final custom = _ensurePortalBound;
    if (custom != null) {
      await custom();
      return;
    }
    if (_tunnel case final VpnBoundConnector bound) {
      await bound.ensureBound();
    }
  }

  Future<void> _releaseTunnelForDirect({int? expectedEngineId}) async {
    try {
      final custom = _releaseTunnel;
      if (custom != null) {
        await custom(expectedEngineId: expectedEngineId);
        return;
      }
      if (_tunnel case final VpnGateway gateway) {
        await gateway.stopForDirect(expectedEngineId: expectedEngineId);
      }
    } catch (error, stackTrace) {
      _log.warning(
        'tunnel.release_for_direct_failed',
        error: error,
        stackTrace: stackTrace,
        fields: {'stage': 'web_vpn.direct'},
      );
    }
  }

  Future<void> _prepare(CampusWebVpnLease lease) async {
    if (lease._released) return;
    if (!lease.useCampusVpn) {
      try {
        await _enqueue(_sync);
      } catch (error, stackTrace) {
        // 清除失败时页面仍需加载；最坏情况是继续经隧道访问，不应把页面拦在错误页。
        _log.warning(
          'override.clear_failed',
          error: error,
          stackTrace: stackTrace,
          fields: {'stage': 'web_vpn.override'},
        );
      }
      lease._prepared = true;
      return;
    }
    await _log.operation(
      'prepare',
      () async {
        ++_routeSyncSeq;
        final detector = _activeDetector;
        final state = detector == null
            ? CampusNetworkState.unknown
            : await detector();
        if (lease._released) return;
        if (state == CampusNetworkState.onCampus) {
          try {
            await _checkPortalBound();
          } catch (error, stackTrace) {
            lease._setRoute(const CampusWebRouteBlocked());
            unawaited(_enqueue(_applyCampusBlocked));
            throw _wrap(error, stackTrace, stage: 'web_vpn.prepare');
          }
          if (lease._released) return;
          if (!identical(_stack.lastOrNull, lease)) {
            throw const PortalNetworkError(
              '校园 VPN 尚未就绪，请重试',
              code: 'web_vpn_not_top',
              stage: 'web_vpn.override',
            );
          }
          // 校内直连且门户绑定校验通过，清理此前断网或解绑留下的陈旧停止原因。
          _stopReason = null;
          _stopReasonVersion++;
          lease._usingDirect = true;
          lease._directPending = false;
          try {
            await _enqueue(_sync);
          } catch (error, stackTrace) {
            _log.warning(
              'override.clear_failed',
              error: error,
              stackTrace: stackTrace,
              fields: {'stage': 'web_vpn.override'},
            );
          }
          if (lease._released) return;
          if (!identical(_stack.lastOrNull, lease)) {
            throw const PortalNetworkError(
              '校园 VPN 尚未就绪，请重试',
              code: 'web_vpn_not_top',
              stage: 'web_vpn.override',
            );
          }
          if (_stopReason != null) {
            throw _stopped(_stopReason!);
          }
          lease._prepared = true;
          _log.info('prepare.direct');
          return;
        }
        if (!await (_supported ??= _querySupport())) {
          throw const PortalNetworkError(
            '当前系统 WebView 不支持经校园 VPN 加载页面，请更新 Android System WebView 后重试',
            code: 'web_vpn_unsupported',
            stage: 'web_vpn.supported',
          );
        }
        lease._usingDirect = false;
        lease._directPending = false;
        lease._setRoute(const CampusWebRouteBlocked());
        try {
          await _enqueue(_applyCampusBlocked);
          await _tunnel.ensureReady();
          await _enqueue(_sync);
        } catch (error, stackTrace) {
          throw _wrap(error, stackTrace, stage: 'web_vpn.prepare');
        }
        if (lease._released) return;
        if (!identical(_stack.lastOrNull, lease)) {
          // 上层页面（如返回动画中尚未销毁的直连页）决定着当前代理，此时放行会让本页按直连发请求。
          throw const PortalNetworkError(
            '校园 VPN 尚未就绪，请重试',
            code: 'web_vpn_not_top',
            stage: 'web_vpn.override',
          );
        }
        if (_appliedPort == null) {
          throw const PortalNetworkError(
            '校园 VPN 已断开，请重试',
            code: 'web_vpn_session_lost',
            stage: 'web_vpn.override',
          );
        }
        lease._prepared = true;
      },
      fields: {'use_campus_vpn': true},
      failureEvent: 'prepare_failed',
    );
  }

  Future<bool> _querySupport() async {
    try {
      final supported = await _bridge.isSupported();
      _log.info('support.checked', fields: {'supported': supported});
      return supported;
    } catch (error, stackTrace) {
      _log.warning(
        'support.check_failed',
        error: error,
        stackTrace: stackTrace,
        fields: {'stage': 'web_vpn.supported'},
      );
      return false;
    }
  }

  Future<void> _release(CampusWebVpnLease lease) async {
    if (lease._released) return;
    lease._released = true;
    final wasTop = identical(_stack.lastOrNull, lease);
    _stack.remove(lease);
    if (!wasTop) return;
    ++_routeSyncSeq;
    final top = _stack.lastOrNull;
    if (top != null &&
        top.useCampusVpn &&
        top._prepared &&
        _activeDetector != null) {
      if (_stopReason != null && _stopReason != 'disconnected') {
        _lost(top, _stopped(_stopReason!));
        return;
      }
      if (top._usingDirect &&
          (_appliedPort != null ||
              _appliedCampusRoute != const CampusWebRouteDirect())) {
        // 下层校园页记录的是陈旧直连状态，或 Windows 中继曾被上层页面阻断，
        // 未确认仍在校内前绝不清除代理或提前放行直连。
        top._directPending = true;
        top._setRoute(const CampusWebRouteBlocked());
        unawaited(_enqueue(_applyCampusBlocked));
      }
      if (_tunnel.foreground) {
        await _reevaluateRoute(top, reason: 'restored');
        return;
      }
      // 后台期间不主动拉起 VPN，也不因下层陈旧直连状态错清当前 4G 代理。
      if (!top._usingDirect) {
        try {
          await _enqueue(_sync);
        } catch (error, stackTrace) {
          _log.warning(
            'override.restore_failed',
            error: error,
            stackTrace: stackTrace,
            fields: {'stage': 'web_vpn.override'},
          );
          _lost(top, _wrap(error, stackTrace, stage: 'web_vpn.override'));
          return;
        }
        if (_tunnel.readySession == null) {
          _resume(top);
        }
      }
      return;
    }
    try {
      await _enqueue(_sync);
    } catch (error, stackTrace) {
      _log.warning(
        'override.restore_failed',
        error: error,
        stackTrace: stackTrace,
        fields: {'stage': 'web_vpn.override'},
      );
      final currentTop = _stack.lastOrNull;
      if (currentTop != null &&
          currentTop.useCampusVpn &&
          !currentTop._usingDirect) {
        _lost(currentTop, _wrap(error, stackTrace, stage: 'web_vpn.override'));
      }
      return;
    }
    // 上层直连页在栈顶期间的网络与隧道事件被忽略，恢复下层已就绪的校园页时需按当前状态恢复。
    final currentTop = _stack.lastOrNull;
    if (currentTop != null &&
        currentTop.useCampusVpn &&
        currentTop._prepared &&
        _tunnel.readySession == null) {
      _resume(currentTop);
    }
  }

  /// 恢复栈顶 VPN 页时隧道不可用：主动停止过或在后台时报错，否则按可恢复失效重连。
  void _resume(CampusWebVpnLease top, {int? expectedSeq}) {
    final stopReason = _stopReason;
    if (stopReason != null) {
      _lost(top, _stopped(stopReason));
      return;
    }
    if (!_tunnel.foreground) {
      _lost(
        top,
        const PortalNetworkError(
          '校园 VPN 已断开，请重试',
          code: 'web_vpn_session_lost',
          stage: 'web_vpn.restore',
        ),
      );
      return;
    }
    _reconnect('restored', expectedSeq: expectedSeq);
  }

  Future<void> _applyCampusBlocked() async {
    if (_appliedCampusRoute == const CampusWebRouteBlocked()) return;
    await _bridge.setCampusBlocked();
    _appliedCampusRoute = const CampusWebRouteBlocked();
  }

  Future<void> _applyCampusDirect() async {
    if (_appliedCampusRoute == const CampusWebRouteDirect()) return;
    await _bridge.setCampusDirect();
    _appliedCampusRoute = const CampusWebRouteDirect();
  }

  Future<void> _applyProxy(int port) async {
    await _bridge.setOverride(port);
    _appliedPort = port;
    _appliedCampusRoute = CampusWebRouteProxy(port);
  }

  /// 按当前栈顶与隧道会话下发或清除代理；只在队列中调用。
  Future<void> _sync() async {
    final top = _stack.lastOrNull;
    if (top != null &&
        top.useCampusVpn &&
        (!top._usingDirect || top._directPending)) {
      if (top._directPending) {
        await _applyCampusBlocked();
        top._setRoute(const CampusWebRouteBlocked());
        return;
      }
      // 隧道失效期间保留旧端口：请求直接失败，不能悄悄改走直连。
      final session = _tunnel.readySession;
      if (session == null) {
        await _applyCampusBlocked();
        top._setRoute(const CampusWebRouteBlocked());
        return;
      }
      final targetRoute = CampusWebRouteProxy(session.proxyPort);
      if (_appliedPort == session.proxyPort &&
          _appliedCampusRoute == targetRoute) {
        top._setRoute(targetRoute);
        return;
      }
      await _applyProxy(session.proxyPort);
      top._setRoute(targetRoute);
      _appliedEngineId = session.engineId;
      _log.info(
        'override.applied',
        fields: {
          'proxy_port': session.proxyPort,
          'vpn_session_id': session.engineId,
        },
      );
    } else {
      if (_appliedPort != null) {
        // 从未下发过（含系统不支持）时不调用清除，避免注销阶段再抛不支持异常。
        await _bridge.clearOverride();
        _appliedPort = null;
        _appliedEngineId = null;
        _log.info('override.cleared');
      }
      if (top != null &&
          top.useCampusVpn &&
          top._usingDirect &&
          !top._directPending) {
        await _applyCampusDirect();
        top._setRoute(const CampusWebRouteDirect());
      } else {
        // 非校园页在栈顶或栈为空时，Windows 校园中继保持阻断，防止下层校园页静默直连。
        await _applyCampusBlocked();
        if (top != null && !top.useCampusVpn) {
          top._setRoute(const CampusWebRouteDirect());
        }
      }
    }
  }

  void _onNetworkEpochChanged(int _) {
    final detector = _activeDetector;
    if (detector == null) return;
    final top = _stack.lastOrNull;
    if (top != null && top.useCampusVpn && top._prepared) {
      if (top._usingDirect) {
        // 网络切换瞬间先撤回直连授权并断开存量直连 socket（含后台切网与探测窗口），
        // 确认仍在校内后再放行，严格 fail-closed。
        top._directPending = true;
        top._setRoute(const CampusWebRouteBlocked());
        unawaited(_enqueue(_applyCampusBlocked));
      }
      if (_tunnel.foreground) {
        unawaited(_reevaluateRoute(top, reason: 'network_epoch'));
        return;
      }
    }
    if (_stopReason == 'disconnected') {
      final version = _stopReasonVersion;
      unawaited(
        detector().then<void>((state) {
          if (version == _stopReasonVersion &&
              state != CampusNetworkState.unknown &&
              _stopReason == 'disconnected') {
            _stopReason = null;
            _stopReasonVersion++;
          }
        }, onError: (Object _, StackTrace _) {}),
      );
    }
  }

  Future<void> _reevaluateRoute(
    CampusWebVpnLease lease, {
    required String reason,
  }) async {
    final detector = _activeDetector;
    if (detector == null) return;
    final seq = ++_routeSyncSeq;
    final state = await detector();
    if (seq != _routeSyncSeq ||
        lease._released ||
        !lease._prepared ||
        !identical(_stack.lastOrNull, lease) ||
        !_tunnel.foreground) {
      return;
    }
    if (state == CampusNetworkState.unknown) {
      // 明确断网由网关 disconnected(recoverable: false) 通知页面，此处不尝试拉起 VPN；
      // 若上层出栈恢复时仍处于断网，则直接通知错误页且绝不清代理泄露直连。
      if (reason == 'restored' && _stopReason != null) {
        _lost(lease, _stopped(_stopReason!));
      }
      return;
    }
    if (_stopReason == 'disconnected') {
      _stopReason = null;
      _stopReasonVersion++;
    }
    if (state == CampusNetworkState.onCampus) {
      if (!lease._usingDirect || lease._directPending) {
        // 4G/校外 VPN → 切回校内 Wi-Fi：先记录旧引擎、清除 WebView 代理，再按旧引擎释放空闲隧道。
        final previousEngineId =
            _appliedEngineId ?? _tunnel.readySession?.engineId;
        final switchedFromVpn = !lease._usingDirect;
        lease._usingDirect = true;
        lease._directPending = false;
        if (switchedFromVpn) {
          _log.info('route.switched_direct', fields: {'reason': reason});
        }
        try {
          await _enqueue(_sync);
        } catch (error, stackTrace) {
          _log.warning(
            'override.clear_failed',
            error: error,
            stackTrace: stackTrace,
            fields: {'stage': 'web_vpn.override'},
          );
        }
        if (seq != _routeSyncSeq ||
            lease._released ||
            !identical(_stack.lastOrNull, lease) ||
            !lease._usingDirect) {
          return;
        }
        if (previousEngineId != null) {
          await _releaseTunnelForDirect(expectedEngineId: previousEngineId);
        }
      } else if (_appliedPort != null ||
          _appliedCampusRoute != const CampusWebRouteDirect()) {
        final previousEngineId =
            _appliedEngineId ?? _tunnel.readySession?.engineId;
        try {
          await _enqueue(_sync);
        } catch (error, stackTrace) {
          _log.warning(
            'override.clear_failed',
            error: error,
            stackTrace: stackTrace,
            fields: {'stage': 'web_vpn.override'},
          );
        }
        if (seq == _routeSyncSeq &&
            !lease._released &&
            identical(_stack.lastOrNull, lease) &&
            lease._usingDirect &&
            previousEngineId != null) {
          await _releaseTunnelForDirect(expectedEngineId: previousEngineId);
        }
      }
      return;
    }
    // state == CampusNetworkState.offCampus：需要经 VPN 访问。
    if (lease._usingDirect) {
      if (!await (_supported ??= _querySupport())) {
        if (seq == _routeSyncSeq && identical(_stack.lastOrNull, lease)) {
          _lost(
            lease,
            const PortalNetworkError(
              '当前系统 WebView 不支持经校园 VPN 加载页面，请更新 Android System WebView 后重试',
              code: 'web_vpn_unsupported',
              stage: 'web_vpn.supported',
            ),
          );
        }
        return;
      }
      if (seq != _routeSyncSeq ||
          lease._released ||
          !lease._prepared ||
          !identical(_stack.lastOrNull, lease) ||
          !_tunnel.foreground) {
        return;
      }
      lease._usingDirect = false;
      lease._directPending = false;
      lease._setRoute(const CampusWebRouteBlocked());
      _log.info('route.switched_vpn', fields: {'reason': reason});
      try {
        await _enqueue(_applyCampusBlocked);
        await _tunnel.ensureReady(userInitiated: true);
        if (seq != _routeSyncSeq ||
            lease._released ||
            !lease._prepared ||
            !identical(_stack.lastOrNull, lease) ||
            lease._usingDirect) {
          return;
        }
        await _enqueue(_sync);
        if (seq != _routeSyncSeq ||
            lease._released ||
            !lease._prepared ||
            !identical(_stack.lastOrNull, lease) ||
            lease._usingDirect) {
          return;
        }
        if (_appliedPort == null) {
          _lost(
            lease,
            const PortalNetworkError(
              '校园 VPN 已断开，请重试',
              code: 'web_vpn_session_lost',
              stage: 'web_vpn.override',
            ),
          );
        }
      } catch (error, stackTrace) {
        if (seq == _routeSyncSeq && identical(_stack.lastOrNull, lease)) {
          _lost(lease, _wrap(error, stackTrace, stage: 'web_vpn.reconnect'));
        }
      }
    } else if (_tunnel.readySession != null) {
      lease._directPending = false;
      try {
        await _enqueue(_sync);
      } catch (error, stackTrace) {
        if (seq == _routeSyncSeq && identical(_stack.lastOrNull, lease)) {
          _lost(lease, _wrap(error, stackTrace, stage: 'web_vpn.override'));
        }
      }
    } else {
      lease._directPending = false;
      _resume(lease, expectedSeq: seq);
    }
  }

  void _onChange(VpnSessionChange change) {
    // 无论栈顶是谁都要记录主动停止，直连页出栈恢复下层 VPN 页时据此决定是否重连。
    if (change.session != null) {
      _stopReason = null;
      _stopReasonVersion++;
    } else if (!change.recoverable) {
      _stopReason = change.reason;
      _stopReasonVersion++;
      // 断网、解绑等不可恢复停止到达时，即使栈顶页面尚未 prepared，也必须立即阻断校园中继。
      final activeTop = _stack.lastOrNull;
      if (activeTop != null && activeTop.useCampusVpn) {
        activeTop._setRoute(const CampusWebRouteBlocked());
      }
      unawaited(_enqueue(_applyCampusBlocked));
    } else if (change.reason == 'network_changed' &&
        _stopReason == 'disconnected') {
      // 网络恢复到非离线状态后清除旧断网停止原因；解绑原因仍保留至再次校验绑定通过。
      _stopReason = null;
      _stopReasonVersion++;
    }
    final top = _stack.lastOrNull;
    // 尚未就绪的页面由自己的 prepare 处理，已报错的页面等待用户重试。
    if (top == null || !top.useCampusVpn || !top._prepared) return;
    if (change.session != null) {
      if (top._usingDirect || top._directPending) return;
      unawaited(
        _enqueue(_sync).catchError((Object error, StackTrace stackTrace) {
          _lost(top, _wrap(error, stackTrace, stage: 'web_vpn.override'));
        }),
      );
      return;
    }
    if (!change.recoverable) {
      // 断网、解绑等主动停止不重连，交给用户在错误页重试。
      _lost(top, _stopped(change.reason));
      return;
    }
    if (top._usingDirect) {
      // 校内直连模式下不因隧道事件盲目重连；若未接入 epoch 流或处于待核验保护态，
      // 则在回前台/切网时重评估。
      if (_tunnel.foreground &&
          _activeDetector != null &&
          (_networkEpochChanges == null || top._directPending) &&
          (change.reason == 'foreground' ||
              change.reason == 'network_changed')) {
        unawaited(_reevaluateRoute(top, reason: change.reason));
      }
      return;
    }
    top._setRoute(const CampusWebRouteBlocked());
    unawaited(_enqueue(_bridge.setCampusBlocked));
    // 后台期间不重连，回前台时网关会再次通知；后台退避由网关自己判定。
    if (!_tunnel.foreground) return;
    if (_activeDetector != null) {
      // 启用探针时统一走串行路由重评估，纳入 _routeSyncSeq 校验，避免并发误停新隧道。
      unawaited(_reevaluateRoute(top, reason: change.reason));
      return;
    }
    _reconnect(change.reason);
  }

  /// 单飞重连；成功后由网关的就绪事件重新下发代理，失败时通知当时的栈顶 VPN 页。
  void _reconnect(String reason, {int? expectedSeq}) {
    final runSeq = expectedSeq ?? _routeSyncSeq;
    if (_reconnecting && _reconnectingSeq == runSeq) return;
    _reconnecting = true;
    _reconnectingSeq = runSeq;
    _log.info('session.reconnect', fields: {'reason': reason});
    unawaited(
      _tunnel
          .ensureReady(userInitiated: false)
          .then<void>(
            (_) {},
            onError: (Object error, StackTrace stackTrace) {
              if (runSeq != _routeSyncSeq) return;
              // 重连期间栈顶可能已换成另一个 VPN 页，失败要通知当前栈顶而非发起者。
              final top = _stack.lastOrNull;
              if (top != null && top.useCampusVpn && !top._usingDirect) {
                _lost(
                  top,
                  _wrap(error, stackTrace, stage: 'web_vpn.reconnect'),
                );
              }
            },
          )
          .whenComplete(() {
            if (_reconnectingSeq == runSeq) {
              _reconnecting = false;
              _reconnectingSeq = null;
            }
          }),
    );
  }

  static PortalException _stopped(String reason) => PortalNetworkError(
    '校园 VPN 已断开，请重试',
    code: 'web_vpn_session_stopped',
    stage: 'web_vpn.session',
    context: {'reason': reason},
  );

  void _lost(CampusWebVpnLease lease, PortalException error) {
    if (lease._released || !lease._prepared) return;
    lease._prepared = false;
    if (lease.useCampusVpn) {
      lease._setRoute(const CampusWebRouteBlocked());
      unawaited(_enqueue(_applyCampusBlocked));
    }
    _log.warning(
      'session.lost',
      error: error,
      fields: {'stage': error.stage, 'reason_code': error.code},
    );
    lease._onLost?.call(error);
  }

  static PortalException _wrap(
    Object error,
    StackTrace stackTrace, {
    required String stage,
  }) {
    if (error is PortalException) return error;
    return PortalNetworkError(
      '校园 VPN 连接失败，请检查网络后重试',
      code: 'web_vpn_unavailable',
      stage: stage,
      cause: error,
      causeStackTrace: stackTrace,
    );
  }

  Future<T> _enqueue<T>(Future<T> Function() operation) {
    final result = _queue.then((_) => operation());
    _queue = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }
}

/// 一个 WebView 页面在 [CampusWebVpn] 栈中的登记。
class CampusWebVpnLease {
  CampusWebVpnLease._(this._owner, this.useCampusVpn, this._onLost)
    : _route = ValueNotifier<CampusWebRoute>(
        useCampusVpn
            ? const CampusWebRouteBlocked()
            : const CampusWebRouteDirect(),
      );

  final CampusWebVpn _owner;

  /// 本页面是否要求经校园 VPN 访问网络。
  final bool useCampusVpn;
  final void Function(PortalException error)? _onLost;
  // 仅更新栈顶页；被覆盖的校园页不能因打开直连页面而切换到公网。
  final ValueNotifier<CampusWebRoute> _route;
  final _port = ValueNotifier<int?>(null);

  /// 明确区分「阻断 / 确认直连 / 经代理端口」三态路由。
  ValueListenable<CampusWebRoute> get route => _route;

  /// 当前代理端口（兼容读取，需严格区分阻断与直连时请使用 [route]）。
  ValueListenable<int?> get proxyPort => _port;

  bool _prepared = false;
  bool _released = false;
  bool _usingDirect = false;
  bool _directPending = false;

  void _setRoute(CampusWebRoute next) {
    _route.value = next;
    _port.value = switch (next) {
      CampusWebRouteProxy(:final port) => port,
      CampusWebRouteDirect() || CampusWebRouteBlocked() => null,
    };
  }

  /// 加载页面前调用：本页在栈顶时，等代理设置生效（走 VPN 时还要等隧道就绪）后返回。
  ///
  /// 走 VPN 失败或本页不在栈顶时抛出 [PortalException]；不走 VPN 的页面不会因清除失败而报错。
  Future<void> prepare() => _owner._prepare(this);

  /// 页面销毁时调用：出栈并按新的栈顶恢复代理设置，可重复调用。
  Future<void> release() => _owner._release(this);
}
