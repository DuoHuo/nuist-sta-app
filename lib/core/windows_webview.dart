import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview_platform_interface/flutter_inappwebview_platform_interface.dart'
    as edge;
import 'package:flutter_inappwebview_windows/flutter_inappwebview_windows.dart'
    as win;
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import 'app_directories.dart';
import 'auth/portal_exceptions.dart';
import 'logging/app_log.dart';
import 'network/campus_web_vpn.dart';
import 'network/windows_web_proxy_relay.dart';

/// Windows WebView2 的业务无关策略配置，由各调用方显式传入。
class WindowsWebViewPolicy {
  const WindowsWebViewPolicy({
    required this.profile,
    this.allowedNavigation,
    this.allowedBridgeOrigin,
    this.disableDevToolsRuntime = false,
    this.clearCookiesOnLogout = true,
  });

  /// 默认公网网页策略：仅校验基础 http/https 安全底线，退出时清 Cookie。
  static const defaultWeb = WindowsWebViewPolicy(profile: 'web');

  /// 默认校园通道策略：走固定单端口回环中继，退出时清 Cookie。
  static const defaultCampus = WindowsWebViewPolicy(profile: 'campus');

  /// 独立用户数据目录命名空间（如 `portal`、`campus`、`web`、`pu`、`map`）。
  final String profile;

  /// 导航白名单判定；未提供时仅校验 [isSafeHttpUri]。
  final bool Function(Uri uri, Uri? initialUri)? allowedNavigation;

  /// JS 桥接回调来源判定；未提供时复用 [allowedNavigation]。
  final bool Function(Uri uri, Uri? initialUri)? allowedBridgeOrigin;

  /// 创建后是否调用 CDP `Runtime.disable` 关闭默认控制台事件订阅。
  final bool disableDevToolsRuntime;

  /// 退出或解绑统一门户清 Cookie 时是否清理该命名空间。
  final bool clearCookiesOnLogout;

  /// 通用协议底线：仅允许 http/https、非空 authority、无 userInfo。
  static bool isSafeHttpUri(Uri uri) =>
      uri.hasAuthority &&
      uri.userInfo.isEmpty &&
      (uri.scheme == 'http' || uri.scheme == 'https');

  /// 判断目标地址是否允许导航。
  bool permitsNavigation(Uri uri, Uri? initialUri) {
    if (!isSafeHttpUri(uri)) return false;
    final rule = allowedNavigation;
    return rule == null ? true : rule(uri, initialUri);
  }

  /// 判断 JS 桥接消息来源是否受信任。
  bool permitsBridge(Uri uri, Uri? initialUri) {
    if (!isSafeHttpUri(uri)) return false;
    final rule = allowedBridgeOrigin ?? allowedNavigation;
    return rule == null ? true : rule(uri, initialUri);
  }
}

/// 仅替换 Windows 的渲染实现，原页面继续决定登录、导航与诊断策略。
class WindowsWebViewPlatform extends WebViewPlatform {
  static final _log = AppLog.logger('core.windows_web');

  static bool get enabled =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  static void register() {
    if (!enabled) return;
    edge.PlatformInAppWebViewController.debugLoggingSettings.enabled = false;
    edge.PlatformWebViewEnvironment.debugLoggingSettings.enabled = false;
    WebViewPlatform.instance = WindowsWebViewPlatform();
    unawaited(_cleanupLegacyEnvironmentDirs());
  }

  /// 原子完成 [CampusWebVpn] 租约登记与 Windows WebView 策略/路由绑定。
  ///
  /// Android/iOS 上自动退化为仅登记 [CampusWebVpn] 租约，避免各页面忘记额外调
  /// `configure` 导致 Windows 静默直连。
  static CampusWebVpnLease bindCampus(
    PlatformWebViewController controller, {
    required bool useCampusVpn,
    WindowsWebViewPolicy? policy,
    void Function(PortalException error)? onLost,
    CampusWebVpn? vpn,
  }) {
    final lease = (vpn ?? CampusWebVpn.instance).register(
      useCampusVpn: useCampusVpn,
      onLost: onLost,
    );
    configure(
      controller,
      policy:
          policy ??
          (useCampusVpn
              ? WindowsWebViewPolicy.defaultCampus
              : WindowsWebViewPolicy.defaultWeb),
      lease: lease,
    );
    return lease;
  }

  /// 为指定控制器显式配置 Windows 策略与可选的校园 VPN 租约。
  static void configure(
    PlatformWebViewController controller, {
    required WindowsWebViewPolicy policy,
    CampusWebVpnLease? lease,
  }) {
    if (policy.clearCookiesOnLogout) {
      _clearableProfiles.add(policy.profile);
    }
    if (controller is _Controller) {
      controller.policy = policy;
      controller.lease = lease;
    }
  }

  @override
  PlatformWebViewController createPlatformWebViewController(
    PlatformWebViewControllerCreationParams params,
  ) => _Controller(params);

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
    PlatformWebViewWidgetCreationParams params,
  ) => _View(params);

  @override
  PlatformNavigationDelegate createPlatformNavigationDelegate(
    PlatformNavigationDelegateCreationParams params,
  ) => _Delegate(params);

  @override
  PlatformWebViewCookieManager createPlatformCookieManager(
    PlatformWebViewCookieManagerCreationParams params,
  ) => _Cookies(params);
}

const _portalSyncProfiles = <String>{'portal', 'campus', 'web'};
final _clearableProfiles = <String>{'portal', 'campus', 'web', 'pu'};
final _environments = <String, Future<win.WindowsWebViewEnvironment>>{};
final _pendingCookies = <String, WebViewCookie>{};
int? _cachedGlobalClearEpoch;
Map<String, int>? _cachedProfileClearEpochs;
int _cookieClearGeneration = 0;
Future<void> _cookieOpChain = Future<void>.value();

Future<T> _serializeCookieOp<T>(Future<T> Function() action) {
  final completer = Completer<T>();
  _cookieOpChain = _cookieOpChain.then((_) async {
    try {
      completer.complete(await action());
    } catch (error, stackTrace) {
      completer.completeError(error, stackTrace);
    }
  });
  return completer.future;
}

final _legacyEnvDirPattern = RegExp(r'^.+-(?:\d+|direct)$');

Future<void> _cleanupLegacyEnvironmentDirs() async {
  try {
    final base = await _webView2RootDir();
    if (!await base.exists()) return;
    await for (final entity in base.list(followLinks: false)) {
      if (entity is! Directory) continue;
      final name = entity.path.split(Platform.pathSeparator).last;
      if (!_legacyEnvDirPattern.hasMatch(name)) continue;
      try {
        await entity.delete(recursive: true);
      } catch (_) {
        // 目录可能仍被其他实例占用，忽略待下次启动清理。
      }
    }
  } catch (_) {}
}

Future<Directory> _webView2RootDir() async {
  final dir = await AppDirectories.applicationSupport();
  return Directory('${dir.path}${Platform.pathSeparator}WebView2');
}

Future<File> _cookieEpochFile() async {
  final root = await _webView2RootDir();
  return File('${root.path}${Platform.pathSeparator}.cookie_clear_epoch.json');
}

Future<({int global, Map<String, int> profiles})>
_readCookieEpochState() async {
  if (_cachedGlobalClearEpoch != null && _cachedProfileClearEpochs != null) {
    return (
      global: _cachedGlobalClearEpoch!,
      profiles: _cachedProfileClearEpochs!,
    );
  }
  try {
    final file = await _cookieEpochFile();
    if (await file.exists()) {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map<String, Object?>) {
        final global = (decoded['global'] as num?)?.toInt() ?? 0;
        final rawProfiles = decoded['profiles'];
        final profiles = <String, int>{};
        if (rawProfiles is Map) {
          for (final entry in rawProfiles.entries) {
            final key = entry.key;
            final value = entry.value;
            if (key is String && value is num) {
              profiles[key] = value.toInt();
            }
          }
        }
        _cachedGlobalClearEpoch = global;
        _cachedProfileClearEpochs = profiles;
        return (global: global, profiles: profiles);
      }
    }
  } catch (_) {}
  _cachedGlobalClearEpoch = 0;
  _cachedProfileClearEpochs = <String, int>{};
  return (global: 0, profiles: _cachedProfileClearEpochs!);
}

Future<void> _writeCookieEpochState(
  int global,
  Map<String, int> profiles,
) async {
  _cachedGlobalClearEpoch = global;
  _cachedProfileClearEpochs = profiles;
  try {
    final file = await _cookieEpochFile();
    await file.parent.create(recursive: true);
    await file.writeAsString(
      jsonEncode({'global': global, 'profiles': profiles}),
    );
  } catch (_) {}
}

String _cookieKey(WebViewCookie cookie) =>
    '${cookie.domain.toLowerCase()}|${cookie.path}|${cookie.name}';

Future<void> _applyCookieToEnvironment(
  win.WindowsWebViewEnvironment env,
  WebViewCookie cookie,
) async {
  final rawDomain = cookie.domain.trim();
  if (rawDomain.isEmpty) return;
  final host = rawDomain.startsWith('.') ? rawDomain.substring(1) : rawDomain;
  if (host.isEmpty) return;
  final path = cookie.path.startsWith('/') ? cookie.path : '/${cookie.path}';
  final url = edge.WebUri('https://$host$path');
  final manager = win.WindowsCookieManager.instance(webViewEnvironment: env);
  if (cookie.value.isEmpty) {
    await manager.deleteCookie(
      url: url,
      name: cookie.name,
      domain: rawDomain,
      path: path,
    );
    return;
  }
  await manager.setCookie(
    url: url,
    name: cookie.name,
    value: cookie.value,
    domain: rawDomain,
    path: path,
  );
}

String _envCacheKey(String profile, {required bool useRelay}) =>
    '$profile:${useRelay ? 'relay' : 'direct'}';

Future<win.WindowsWebViewEnvironment> _environment(
  String profile, {
  required bool useRelay,
}) {
  assert(
    profile != 'campus' || useRelay,
    'campus profile 必须固定经 WindowsWebProxyRelay 启动',
  );
  final key = _envCacheKey(profile, useRelay: useRelay);
  return _environments.putIfAbsent(key, () async {
    try {
      final root = await _webView2RootDir();
      String? browserArgs;
      if (useRelay) {
        final relayPort = await WindowsWebProxyRelay.instance.ensureStarted();
        browserArgs = '--proxy-server=socks5://127.0.0.1:$relayPort';
      }
      final env = await win.WindowsWebViewEnvironment.static()
          .create(
            settings: edge.WebViewEnvironmentSettings(
              userDataFolder: '${root.path}${Platform.pathSeparator}$profile',
              additionalBrowserArguments: browserArgs,
            ),
          )
          .timeout(const Duration(seconds: 20));
      await _serializeCookieOp(() async {
        if (_clearableProfiles.contains(profile)) {
          final epochState = await _readCookieEpochState();
          final applied = epochState.profiles[profile] ?? 0;
          if (applied < epochState.global) {
            try {
              await win.WindowsCookieManager.instance(webViewEnvironment: env)
                  .deleteAllCookies();
              epochState.profiles[profile] = epochState.global;
              await _writeCookieEpochState(
                epochState.global,
                epochState.profiles,
              );
            } catch (error, stackTrace) {
              WindowsWebViewPlatform._log.warning(
                'cookies.deferred_clear_failed',
                error: error,
                stackTrace: stackTrace,
                fields: {'profile': profile},
              );
            }
          }
        }
        if (_portalSyncProfiles.contains(profile) &&
            _pendingCookies.isNotEmpty) {
          for (final cookie in List<WebViewCookie>.of(_pendingCookies.values)) {
            try {
              await _applyCookieToEnvironment(env, cookie);
            } catch (error, stackTrace) {
              WindowsWebViewPlatform._log.warning(
                'cookies.deferred_set_failed',
                error: error,
                stackTrace: stackTrace,
                fields: {'profile': profile},
              );
            }
          }
        }
      });
      return env;
    } catch (_) {
      _environments.remove(key);
      rethrow;
    }
  });
}

class _Cookies extends PlatformWebViewCookieManager {
  _Cookies(super.params) : super.implementation();

  @override
  Future<void> setCookie(WebViewCookie cookie) {
    final gen = _cookieClearGeneration;
    return _serializeCookieOp(() async {
      if (gen != _cookieClearGeneration) return;
      _pendingCookies[_cookieKey(cookie)] = cookie;
      for (final profile in _portalSyncProfiles) {
        final envFuture = _environments.entries
            .where((entry) => entry.key.startsWith('$profile:'))
            .map((entry) => entry.value)
            .firstOrNull;
        if (envFuture == null) continue;
        try {
          final env = await envFuture;
          if (gen != _cookieClearGeneration) return;
          await _applyCookieToEnvironment(env, cookie);
        } catch (error, stackTrace) {
          WindowsWebViewPlatform._log.warning(
            'cookies.set_failed',
            error: error,
            stackTrace: stackTrace,
            fields: {'profile': profile},
          );
        }
      }
    });
  }

  @override
  Future<bool> clearCookies() {
    _cookieClearGeneration++;
    _pendingCookies.clear();
    return _serializeCookieOp(() async {
      final epochState = await _readCookieEpochState();
      final nextEpoch = epochState.global + 1;
      // 先推进并持久化全局世代，避免并发新建的环境读到旧世代而漏清 Cookie。
      await _writeCookieEpochState(nextEpoch, epochState.profiles);
      var allCleared = true;
      for (final profile in List<String>.of(_clearableProfiles)) {
        final envFutures = _environments.entries
            .where((entry) => entry.key.startsWith('$profile:'))
            .map((entry) => entry.value)
            .toList(growable: false);
        if (envFutures.isEmpty) continue;
        var profileCleared = true;
        for (final envFuture in envFutures) {
          try {
            final env = await envFuture;
            final ok = await win.WindowsCookieManager.instance(
              webViewEnvironment: env,
            ).deleteAllCookies();
            if (!ok) {
              profileCleared = false;
              allCleared = false;
            }
          } catch (error, stackTrace) {
            profileCleared = false;
            allCleared = false;
            WindowsWebViewPlatform._log.warning(
              'cookies.clear_failed',
              error: error,
              stackTrace: stackTrace,
              fields: {'profile': profile},
            );
          }
        }
        if (profileCleared) {
          epochState.profiles[profile] = nextEpoch;
        }
      }
      await _writeCookieEpochState(nextEpoch, epochState.profiles);
      return allCleared;
    });
  }
}

class _Delegate extends PlatformNavigationDelegate {
  _Delegate(super.params) : super.implementation();
  NavigationRequestCallback? navigate;
  PageEventCallback? started, finished;
  ProgressCallback? progress;
  UrlChangeCallback? changed;
  WebResourceErrorCallback? error;
  HttpResponseErrorCallback? http;

  @override
  Future<void> setOnNavigationRequest(NavigationRequestCallback cb) async {
    navigate = cb;
  }

  @override
  Future<void> setOnPageStarted(PageEventCallback cb) async {
    started = cb;
  }

  @override
  Future<void> setOnPageFinished(PageEventCallback cb) async {
    finished = cb;
  }

  @override
  Future<void> setOnProgress(ProgressCallback cb) async {
    progress = cb;
  }

  @override
  Future<void> setOnUrlChange(UrlChangeCallback cb) async {
    changed = cb;
  }

  @override
  Future<void> setOnWebResourceError(WebResourceErrorCallback cb) async {
    error = cb;
  }

  @override
  Future<void> setOnHttpError(HttpResponseErrorCallback cb) async {
    http = cb;
  }
}

class _Controller extends PlatformWebViewController {
  _Controller(super.params) : super.implementation();
  final request = ValueNotifier<Uri?>(null);
  final channels = <String, JavaScriptChannelParams>{};
  _Delegate? delegate;
  edge.PlatformInAppWebViewController? browser;
  WindowsWebViewPolicy policy = WindowsWebViewPolicy.defaultWeb;
  CampusWebVpnLease? lease;
  bool scripts = false;
  String? agent;

  bool get usesCampusRelay => lease?.useCampusVpn == true;

  String get effectiveProfile => usesCampusRelay ? 'campus' : policy.profile;

  bool permitsNavigation(Uri uri) =>
      policy.permitsNavigation(uri, request.value);

  bool permitsBridge(Uri uri) => policy.permitsBridge(uri, request.value);

  @override
  Future<void> setJavaScriptMode(JavaScriptMode mode) async {
    scripts = mode == JavaScriptMode.unrestricted;
  }

  @override
  Future<void> setUserAgent(String? userAgent) async {
    agent = userAgent;
  }

  @override
  Future<void> addJavaScriptChannel(JavaScriptChannelParams params) async {
    channels[params.name] = params;
  }

  @override
  Future<void> setPlatformNavigationDelegate(
    PlatformNavigationDelegate handler,
  ) async {
    delegate = handler as _Delegate;
  }

  @override
  Future<void> loadRequest(LoadRequestParams params) async {
    if (params.method != LoadRequestMethod.get ||
        params.headers.isNotEmpty ||
        params.body != null) {
      throw UnsupportedError('仅支持普通网页导航');
    }
    if (request.value == null) {
      request.value = params.uri;
      return;
    }
    if (!permitsNavigation(params.uri)) return;
    final current = browser;
    if (current == null) {
      request.value = params.uri;
      return;
    }
    await current.loadUrl(
      urlRequest: edge.URLRequest(url: edge.WebUri(params.uri.toString())),
    );
  }

  @override
  Future<String?> currentUrl() async => (await browser?.getUrl())?.toString();

  @override
  Future<String?> getTitle() async => browser?.getTitle();

  @override
  Future<bool> canGoBack() async => await browser?.canGoBack() ?? false;

  @override
  Future<bool> canGoForward() async => await browser?.canGoForward() ?? false;

  @override
  Future<void> goBack() async {
    await browser?.goBack();
  }

  @override
  Future<void> goForward() async {
    await browser?.goForward();
  }

  @override
  Future<void> reload() async {
    await browser?.reload();
  }

  @override
  Future<void> runJavaScript(String javaScript) async {
    await browser?.evaluateJavascript(source: javaScript);
  }

  @override
  Future<Object> runJavaScriptReturningResult(String javaScript) async =>
      await browser?.evaluateJavascript(source: javaScript) ?? 'null';
}

class _View extends PlatformWebViewWidget {
  _View(super.params) : super.implementation();

  @override
  Widget build(BuildContext context) {
    final c = params.controller as _Controller;
    return ValueListenableBuilder(
      valueListenable: c.request,
      builder: (context, uri, _) {
        if (uri == null) {
          return const Center(child: CircularProgressIndicator());
        }
        if (!c.permitsNavigation(uri)) {
          return const Center(child: Text('此页面地址不可用'));
        }
        if (!c.usesCampusRelay) {
          return _Browser(c, useRelay: false, key: ObjectKey(c));
        }
        return _CampusBrowserGate(controller: c, key: ObjectKey(c));
      },
    );
  }
}

/// 校园通道首帧就绪门禁：在路由脱离 [CampusWebRouteBlocked] 前绝不启动 WebView2。
///
/// 就绪后固定挂载在单端口回环中继环境上，后续重连或校内/校外切换仅热切换中继路由，
/// 不销毁重建 WebView2 实例，也不丢失 Cookie 与页面状态。
class _CampusBrowserGate extends StatefulWidget {
  const _CampusBrowserGate({required this.controller, super.key});

  final _Controller controller;

  @override
  State<_CampusBrowserGate> createState() => _CampusBrowserGateState();
}

class _CampusBrowserGateState extends State<_CampusBrowserGate> {
  bool _readyOnce = false;

  @override
  void initState() {
    super.initState();
    final route = widget.controller.lease?.route;
    if (route != null && route.value is! CampusWebRouteBlocked) {
      _readyOnce = true;
    }
    route?.addListener(_onRouteChanged);
  }

  @override
  void didUpdateWidget(_CampusBrowserGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller.lease != widget.controller.lease) {
      oldWidget.controller.lease?.route.removeListener(_onRouteChanged);
      final route = widget.controller.lease?.route;
      if (route != null && route.value is! CampusWebRouteBlocked) {
        _readyOnce = true;
      }
      route?.addListener(_onRouteChanged);
    }
  }

  @override
  void dispose() {
    widget.controller.lease?.route.removeListener(_onRouteChanged);
    super.dispose();
  }

  void _onRouteChanged() {
    if (_readyOnce) return;
    final current = widget.controller.lease?.route.value;
    if (current != null && current is! CampusWebRouteBlocked) {
      setState(() => _readyOnce = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_readyOnce) {
      return const Center(child: CircularProgressIndicator());
    }
    return _Browser(
      widget.controller,
      useRelay: true,
      key: ObjectKey(widget.controller),
    );
  }
}

class _Browser extends StatefulWidget {
  const _Browser(this.controller, {required this.useRelay, required super.key});

  final _Controller controller;
  final bool useRelay;

  @override
  State<_Browser> createState() => _BrowserState();
}

class _BrowserState extends State<_Browser> {
  _Controller get c => widget.controller;
  late Future<win.WindowsWebViewEnvironment> environment = _environment(
    c.effectiveProfile,
    useRelay: widget.useRelay,
  );
  edge.PlatformInAppWebViewController? current;
  win.WindowsInAppWebViewWidget? _view;

  @override
  void dispose() {
    _view?.dispose();
    if (identical(c.browser, current)) c.browser = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: environment,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return Center(
          child: TextButton(
            onPressed: () => setState(() {
              environment = _environment(
                c.effectiveProfile,
                useRelay: widget.useRelay,
              );
            }),
            child: const Text('无法启动网页，请检查 Microsoft Edge WebView2 运行时后点击重试'),
          ),
        );
      }
      if (!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      final view = _view ??= win.WindowsInAppWebViewWidget(
        _viewParams(snapshot.requireData),
      );
      return view.build(context);
    },
  );

  bool _shouldDeliverDocumentEvent(Uri url) =>
      url.toString() == 'about:blank' || c.permitsNavigation(url);

  win.WindowsInAppWebViewWidgetCreationParams _viewParams(
    win.WindowsWebViewEnvironment env,
  ) {
    return win.WindowsInAppWebViewWidgetCreationParams(
      webViewEnvironment: env,
      initialSettings: edge.InAppWebViewSettings(
        javaScriptEnabled: c.scripts,
        userAgent: c.agent,
        isInspectable: false,
        javaScriptCanOpenWindowsAutomatically: false,
      ),
      initialUserScripts: UnmodifiableListView([
        for (final name in c.channels.keys)
          edge.UserScript(
            source:
                '''if(window===window.top){window[${jsonEncode(name)}]={postMessage:function(value){window.flutter_inappwebview.callHandler(${jsonEncode(name)},String(value));}};}''',
            injectionTime: edge.UserScriptInjectionTime.AT_DOCUMENT_START,
          ),
      ]),
      onWebViewCreated: (web) async {
        if (!mounted) return;
        current = c.browser = web;
        if (c.policy.disableDevToolsRuntime) {
          try {
            await web.callDevToolsProtocolMethod(
              methodName: 'Runtime.disable',
              parameters: const {},
            );
          } catch (error, stack) {
            WindowsWebViewPlatform._log.warning(
              'devtools.runtime_disable_failed',
              error: error,
              stackTrace: stack,
              fields: {'profile': c.effectiveProfile},
            );
          }
          if (!mounted) return;
        }
        for (final channel in c.channels.values) {
          web.addJavaScriptHandler(
            handlerName: channel.name,
            callback: (args) async {
              if (!mounted || args.length != 1 || args.first is! String) {
                return;
              }
              final uri = await web.getUrl();
              if (mounted && uri != null && c.permitsBridge(uri)) {
                channel.onMessageReceived(
                  JavaScriptMessage(message: args.first as String),
                );
              }
            },
          );
        }
        try {
          await web.loadUrl(
            urlRequest: edge.URLRequest(
              url: edge.WebUri(c.request.value.toString()),
            ),
          );
        } catch (error, stack) {
          WindowsWebViewPlatform._log.warning(
            'load.initial_failed',
            error: error,
            stackTrace: stack,
            fields: {'profile': c.effectiveProfile, 'stage': 'webview.init'},
          );
        }
      },
      shouldOverrideUrlLoading: (web, action) async {
        final uri = action.request.url;
        if (!mounted || uri == null) {
          return edge.NavigationActionPolicy.CANCEL;
        }
        final decision = await c.delegate?.navigate?.call(
          NavigationRequest(
            url: uri.toString(),
            isMainFrame: action.isForMainFrame,
          ),
        );
        return mounted &&
                decision != NavigationDecision.prevent &&
                c.permitsNavigation(uri)
            ? edge.NavigationActionPolicy.ALLOW
            : edge.NavigationActionPolicy.CANCEL;
      },
      onPermissionRequest: (_, _) async =>
          edge.PermissionResponse(action: edge.PermissionResponseAction.DENY),
      onLoadStart: (_, url) {
        if (mounted && url != null && c.permitsNavigation(url)) {
          c.delegate?.started?.call(url.toString());
        }
      },
      onLoadStop: (_, url) {
        if (mounted && url != null && _shouldDeliverDocumentEvent(url)) {
          c.delegate?.finished?.call(url.toString());
        }
      },
      onUpdateVisitedHistory: (_, url, _) {
        if (mounted && url != null && _shouldDeliverDocumentEvent(url)) {
          c.delegate?.changed?.call(UrlChange(url: url.toString()));
        }
      },
      onProgressChanged: (_, progress) {
        if (mounted) c.delegate?.progress?.call(progress);
      },
      onReceivedError: (_, req, err) {
        if (!mounted) return;
        WindowsWebViewPlatform._log.warning(
          'load.failed',
          fields: {'reason_code': err.type.toString(), 'stage': 'webview.load'},
        );
        c.delegate?.error?.call(
          WebResourceError(
            errorCode: err.type.toNativeValue() ?? -1,
            description: err.description,
            url: req.url.toString(),
            isForMainFrame: req.isForMainFrame,
          ),
        );
      },
      onReceivedHttpError: (_, req, res) {
        if (mounted && res.statusCode != null) {
          c.delegate?.http?.call(
            HttpResponseError(
              request: WebResourceRequest(uri: req.url),
              response: WebResourceResponse(
                uri: req.url,
                statusCode: res.statusCode!,
              ),
            ),
          );
        }
      },
    );
  }
}
