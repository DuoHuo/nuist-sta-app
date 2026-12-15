import 'dart:async';

import 'package:flutter/foundation.dart';

import '../auth/portal_exceptions.dart';
import '../config/campus_config.dart';
import '../debug/debug_environment.dart';
import '../logging/app_log.dart';
import 'vpn_gateway.dart';
import 'web_proxy_bridge.dart';

/// 决定应用内 WebView 是否经内置校园 VPN 访问网络。
///
/// Android 的 WebView 代理对整个进程生效，同一时刻只能有一种设置，因此按「栈顶
/// 为准」：每个 WebView 页面打开时 [register]、加载前 `await` 一次
/// [CampusWebVpnLease.prepare]、销毁时 [CampusWebVpnLease.release]。栈顶页面要求
/// 走 VPN 时，WebView 全部流量经 Rust 引擎的本机 SOCKS5 端口进入隧道；否则清除
/// 代理恢复直连。不走 VPN 的页面同样必须登记，否则会沿用下层页面的代理。
///
/// 所有代理设置在单条队列中串行执行，每次执行都按当时最新的栈顶与隧道会话决定，
/// 迟到的旧设置不会覆盖新状态。隧道建立在队列之外等待，慢速重连不会拖住其他页面。
class CampusWebVpn {
  /// 可注入隧道与原生桥接供测试替换。
  CampusWebVpn({required this._tunnel, this._bridge = const WebProxyBridge()});

  /// 与全部校园客户端共享 [VpnGateway.instance] 的默认实例。
  static final instance = CampusWebVpn(tunnel: VpnGateway.instance);

  static final _log = AppLog.logger('core.network.web_vpn');

  final VpnSessionSource _tunnel;
  final WebProxyBridge _bridge;
  final _stack = <CampusWebVpnLease>[];
  StreamSubscription<VpnSessionChange>? _subscription;
  Future<void> _queue = Future.value();
  Future<bool>? _supported;
  int? _appliedPort;
  bool _reconnecting = false;

  /// 最近一次就绪之后发生过的主动停止原因（断网、解绑）；隧道再次就绪时清空。
  String? _stopReason;

  /// 当前 WebView 代理指向的本机端口；未覆盖时为 null。
  @visibleForTesting
  int? get appliedPort => _appliedPort;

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
    final lease = CampusWebVpnLease._(this, useCampusVpn, onLost);
    _stack.add(lease);
    return lease;
  }

  /// 测试结束时释放订阅。
  @visibleForTesting
  Future<void> dispose() async {
    await _subscription?.cancel();
    _subscription = null;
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
        if (!await (_supported ??= _querySupport())) {
          throw const PortalNetworkError(
            '当前系统 WebView 不支持经校园 VPN 加载页面，请更新 Android System WebView 后重试',
            code: 'web_vpn_unsupported',
            stage: 'web_vpn.supported',
          );
        }
        try {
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
    try {
      await _enqueue(_sync);
    } catch (error, stackTrace) {
      _log.warning(
        'override.restore_failed',
        error: error,
        stackTrace: stackTrace,
        fields: {'stage': 'web_vpn.override'},
      );
      final top = _stack.lastOrNull;
      if (top != null && top.useCampusVpn) {
        _lost(top, _wrap(error, stackTrace, stage: 'web_vpn.override'));
      }
      return;
    }
    // 上层直连页在栈顶期间的隧道事件被忽略，恢复下层已就绪的 VPN 页时隧道可能已失效；
    // 此时 _sync 无端口可下发，必须重连或报错，不能让页面停留在直连状态。
    final top = _stack.lastOrNull;
    if (top != null &&
        top.useCampusVpn &&
        top._prepared &&
        _tunnel.readySession == null) {
      _resume(top);
    }
  }

  /// 恢复栈顶 VPN 页时隧道不可用：主动停止过或在后台时报错，否则按可恢复失效重连。
  void _resume(CampusWebVpnLease top) {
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
    _reconnect('restored');
  }

  /// 按当前栈顶与隧道会话下发或清除代理；只在队列中调用。
  Future<void> _sync() async {
    final top = _stack.lastOrNull;
    if (top != null && top.useCampusVpn) {
      // 隧道失效期间保留旧端口：请求直接失败，不能悄悄改走直连。
      final session = _tunnel.readySession;
      if (session == null || _appliedPort == session.proxyPort) return;
      await _bridge.setOverride(session.proxyPort);
      _appliedPort = session.proxyPort;
      _log.info(
        'override.applied',
        fields: {
          'proxy_port': session.proxyPort,
          'vpn_session_id': session.engineId,
        },
      );
    } else if (_appliedPort != null) {
      // 从未下发过（含系统不支持）时不调用清除，避免注销阶段再抛不支持异常。
      await _bridge.clearOverride();
      _appliedPort = null;
      _log.info('override.cleared');
    }
  }

  void _onChange(VpnSessionChange change) {
    // 无论栈顶是谁都要记录主动停止，直连页出栈恢复下层 VPN 页时据此决定是否重连。
    if (change.session != null) {
      _stopReason = null;
    } else if (!change.recoverable) {
      _stopReason = change.reason;
    }
    final top = _stack.lastOrNull;
    // 尚未就绪的页面由自己的 prepare 处理，已报错的页面等待用户重试。
    if (top == null || !top.useCampusVpn || !top._prepared) return;
    if (change.session != null) {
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
    // 后台期间不重连，回前台时网关会再次通知；后台退避由网关自己判定。
    if (!_tunnel.foreground) return;
    _reconnect(change.reason);
  }

  /// 单飞重连；成功后由网关的就绪事件重新下发代理，失败时通知当时的栈顶 VPN 页。
  void _reconnect(String reason) {
    if (_reconnecting) return;
    _reconnecting = true;
    _log.info('session.reconnect', fields: {'reason': reason});
    unawaited(
      _tunnel
          .ensureReady(userInitiated: false)
          .then<void>(
            (_) {},
            onError: (Object error, StackTrace stackTrace) {
              // 重连期间栈顶可能已换成另一个 VPN 页，失败要通知当前栈顶而非发起者。
              final top = _stack.lastOrNull;
              if (top != null && top.useCampusVpn) {
                _lost(
                  top,
                  _wrap(error, stackTrace, stage: 'web_vpn.reconnect'),
                );
              }
            },
          )
          .whenComplete(() => _reconnecting = false),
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
  CampusWebVpnLease._(this._owner, this.useCampusVpn, this._onLost);

  final CampusWebVpn _owner;

  /// 本页面是否要求经校园 VPN 访问网络。
  final bool useCampusVpn;
  final void Function(PortalException error)? _onLost;
  bool _prepared = false;
  bool _released = false;

  /// 加载页面前调用：本页在栈顶时，等代理设置生效（走 VPN 时还要等隧道就绪）后返回。
  ///
  /// 走 VPN 失败或本页不在栈顶时抛出 [PortalException]；不走 VPN 的页面不会因清除失败而报错。
  Future<void> prepare() => _owner._prepare(this);

  /// 页面销毁时调用：出栈并按新的栈顶恢复代理设置，可重复调用。
  Future<void> release() => _owner._release(this);
}
