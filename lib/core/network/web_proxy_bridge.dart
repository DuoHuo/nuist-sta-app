import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';

/// 系统 WebView 进程级代理设置的原生桥接（Android `ProxyController`）。
///
/// 所有方法都在原生确认生效后才返回，调用方据此保证页面首个请求已走新设置。
class WebProxyBridge {
  /// 可注入通道供测试替换。
  const WebProxyBridge({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('nuist/web_proxy');

  final MethodChannel _channel;

  // WebView2 使用独立环境，不修改系统代理。重连时重建对应页面。
  bool get _desktop =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  /// 系统 WebView 是否支持覆盖代理；没有原生实现的平台视为不支持。
  Future<bool> isSupported() async {
    if (_desktop) return true;
    try {
      return await _channel.invokeMethod<bool>('isSupported') ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  /// 让全部 WebView 经本机 SOCKS5 代理 `127.0.0.1:[port]` 访问网络。
  Future<void> setOverride(int port) async {
    if (_desktop) return;
    await _channel.invokeMethod<void>('setOverride', {'port': port});
  }

  /// 恢复默认网络设置。
  Future<void> clearOverride() async {
    if (_desktop) return;
    await _channel.invokeMethod<void>('clearOverride');
  }
}
