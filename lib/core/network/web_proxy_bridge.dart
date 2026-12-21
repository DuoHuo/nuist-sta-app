import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../logging/app_log.dart';
import 'windows_web_proxy_relay.dart';

/// 校园 WebView 当前允许的网络路由状态。
sealed class CampusWebRoute {
  const CampusWebRoute();
}

/// 隧道未就绪、失效或待核验时的安全阻断态（fail-closed），禁止回退公网直连。
final class CampusWebRouteBlocked extends CampusWebRoute {
  const CampusWebRouteBlocked();

  @override
  bool operator ==(Object other) => other is CampusWebRouteBlocked;

  @override
  int get hashCode => 0x626c6b;
}

/// 明确允许直连（普通公网页面，或已确认校内且绑定门户的校园页面）。
final class CampusWebRouteDirect extends CampusWebRoute {
  const CampusWebRouteDirect();

  @override
  bool operator ==(Object other) => other is CampusWebRouteDirect;

  @override
  int get hashCode => 0x646972;
}

/// 经本机 SOCKS5 代理端口访问校园隧道。
final class CampusWebRouteProxy extends CampusWebRoute {
  const CampusWebRouteProxy(this.port);

  /// Rust VPN 引擎监听的本机 SOCKS5 端口。
  final int port;

  @override
  bool operator ==(Object other) =>
      other is CampusWebRouteProxy && other.port == port;

  @override
  int get hashCode => Object.hash(0x707278, port);
}

/// 系统 WebView 代理设置的平台桥接。
///
/// - Android：通过 `ProxyController`（`MethodChannel`）切换进程级 WebView 代理；
/// - Windows：驱动进程级固定端口的 [WindowsWebProxyRelay] 实现三态热切换。
///
/// 所有方法都在底层确认生效后才返回，调用方据此保证页面首个请求已走新设置。
class WebProxyBridge {
  /// 可注入通道或 Windows 中继供测试替换。
  const WebProxyBridge({MethodChannel? channel, this._windowsRelay})
    : _channel = channel ?? const MethodChannel('nuist/web_proxy');

  static final _log = AppLog.logger('core.network.web_proxy_bridge');

  final MethodChannel _channel;
  final WindowsWebProxyRelay? _windowsRelay;

  bool get _windows =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  WindowsWebProxyRelay get _relay =>
      _windowsRelay ?? WindowsWebProxyRelay.instance;

  /// 当前平台 WebView 是否支持代理覆盖；Windows 端检查本地回环中继是否可真实启动。
  Future<bool> isSupported() async {
    if (_windows) {
      try {
        await _relay.ensureStarted();
        return true;
      } catch (error, stackTrace) {
        _log.warning(
          'windows_relay.start_failed',
          error: error,
          stackTrace: stackTrace,
          fields: {'stage': 'web_vpn.supported'},
        );
        return false;
      }
    }
    try {
      return await _channel.invokeMethod<bool>('isSupported') ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  /// 让校园 WebView 经本机 SOCKS5 代理 `127.0.0.1:[port]` 访问网络。
  Future<void> setOverride(int port) async {
    if (_windows) {
      await _relay.ensureStarted();
      _relay.setRoute(CampusWebRouteProxy(port));
      return;
    }
    await _channel.invokeMethod<void>('setOverride', {'port': port});
  }

  /// 清除进程级代理覆盖（Android 恢复默认网络设置）。
  ///
  /// Windows 上普通直连页不经过校园中继，因此仅在明确确认校内直连时通过
  /// [setCampusDirect] 放行中继，否则由 [setCampusBlocked] 保持阻断。
  Future<void> clearOverride() async {
    if (_windows) return;
    await _channel.invokeMethod<void>('clearOverride');
  }

  /// 确认在校直连时放行 Windows 校园中继；Android 端无额外操作。
  Future<void> setCampusDirect() async {
    if (_windows) {
      await _relay.ensureStarted();
      _relay.setRoute(const CampusWebRouteDirect());
    }
  }

  /// 隧道未就绪、失效或非校园页在栈顶时阻断 Windows 校园中继；Android 端无额外操作。
  Future<void> setCampusBlocked() async {
    if (_windows) {
      _relay.setRoute(const CampusWebRouteBlocked());
    }
  }
}
