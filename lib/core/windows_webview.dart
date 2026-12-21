import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview_platform_interface/flutter_inappwebview_platform_interface.dart'
    as edge;
import 'package:flutter_inappwebview_windows/flutter_inappwebview_windows.dart'
    as win;
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import 'app_directories.dart';
import 'config/campus_config.dart';
import 'logging/app_log.dart';

/// 仅替换 Windows 的渲染实现，原页面继续决定登录、导航与诊断策略。
class WindowsWebViewPlatform extends WebViewPlatform {
  static bool get enabled =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
  static void register() {
    if (!enabled) return;
    edge.PlatformInAppWebViewController.debugLoggingSettings.enabled = false;
    edge.PlatformWebViewEnvironment.debugLoggingSettings.enabled = false;
    WebViewPlatform.instance = WindowsWebViewPlatform();
  }

  static void configure(
    PlatformWebViewController controller, {
    required ValueListenable<int?>? proxy,
  }) {
    if (controller is _Controller) controller.proxy = proxy;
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

final _environments = <String, Future<win.WindowsWebViewEnvironment>>{};
Future<win.WindowsWebViewEnvironment> _environment(String profile, int? port) {
  final name = '$profile-${port ?? 'direct'}';
  return _environments.putIfAbsent(name, () async {
    try {
      final dir = await AppDirectories.applicationSupport();
      return await win.WindowsWebViewEnvironment.static()
          .create(
            settings: edge.WebViewEnvironmentSettings(
              userDataFolder: '${dir.path}\\WebView2\\$name',
              additionalBrowserArguments: port == null
                  ? null
                  : '--proxy-server=socks5://127.0.0.1:$port',
            ),
          )
          .timeout(const Duration(seconds: 20));
    } catch (_) {
      _environments.remove(name);
      rethrow;
    }
  });
}

class _Cookies extends PlatformWebViewCookieManager {
  _Cookies(super.params) : super.implementation();
  @override
  Future<bool> clearCookies() async {
    final env = await _environment('portal', null);
    return win.WindowsCookieManager.instance(webViewEnvironment: env)
        .deleteAllCookies();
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
  ValueListenable<int?>? proxy;
  bool get campus => proxy != null;
  bool scripts = false;
  String? agent;
  String get profile {
    if (channels.containsKey('NuistPasskey')) return 'portal';
    if (channels.containsKey('CampusMap') ||
        channels.containsKey('CampusModelViewer')) {
      return 'map';
    }
    if (request.value?.host == 'class.pocketuni.net') return 'pu';
    return campus ? 'campus' : 'web';
  }

  bool permits(Uri uri) {
    if (!uri.hasAuthority ||
        uri.userInfo.isNotEmpty ||
        !{'http', 'https'}.contains(uri.scheme)) {
      return false;
    }
    if (profile == 'portal') {
      return uri.origin == 'https://${CampusHosts.authserver}';
    }
    if (profile == 'map') {
      return uri.host == '127.0.0.1' &&
          uri.scheme == 'http' &&
          uri.origin == request.value?.origin &&
          uri.path == request.value?.path;
    }
    if (profile == 'pu') return uri.origin == 'https://class.pocketuni.net';
    return campus || uri.scheme == 'https';
  }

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
    if (!permits(params.uri)) return;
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
        if (!c.permits(uri)) return const Center(child: Text('此页面地址不可用'));
        if (!c.campus) return _Browser(c, null, key: ObjectKey(c));
        return ValueListenableBuilder(
          valueListenable: c.proxy!,
          builder: (context, port, _) =>
              _Browser(c, port, key: ValueKey((c, port))),
        );
      },
    );
  }
}

class _Browser extends StatefulWidget {
  const _Browser(this.controller, this.port, {required super.key});
  final _Controller controller;
  final int? port;
  @override
  State<_Browser> createState() => _BrowserState();
}

class _BrowserState extends State<_Browser> {
  _Controller get c => widget.controller;
  late Future<win.WindowsWebViewEnvironment> environment = _environment(
    c.profile,
    widget.port,
  );
  edge.PlatformInAppWebViewController? current;
  win.WindowsInAppWebViewWidget? _view;
  bool _puPageLoaded = false;

  // WebView2 的初始空文档是正常的。只有已打开 PU 后回到空文档才报告失败。
  void _checkPuDocument(Uri? url) {
    if (c.profile != 'pu' || url == null) return;
    if (c.permits(url)) {
      _puPageLoaded = true;
    } else if (_puPageLoaded && url.toString() == 'about:blank') {
      _puPageLoaded = false;
      c.delegate?.error?.call(
        WebResourceError(
          errorCode: -1,
          description: 'PU 登录页跳转到了空白文档',
          url: url.toString(),
          isForMainFrame: true,
        ),
      );
    }
  }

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
              environment = _environment(c.profile, widget.port);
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

  win.WindowsInAppWebViewWidgetCreationParams _viewParams(
    win.WindowsWebViewEnvironment env,
  ) {
    final d = c.delegate;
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
        // PU 登录不需要收集网页控制台消息。Windows 插件默认订阅了
        // Runtime 事件，即使没有注册 onConsoleMessage 也会接收消息。
        if (c.profile == 'pu') {
          try {
            await web.callDevToolsProtocolMethod(
              methodName: 'Runtime.disable',
              parameters: const {},
            );
          } catch (error, stack) {
            AppLog.logger('core.windows_web').warning(
              'pu.console.disable_failed',
              error: error,
              stackTrace: stack,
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
              if (mounted && uri != null && c.permits(uri)) {
                channel.onMessageReceived(
                  JavaScriptMessage(message: args.first as String),
                );
              }
            },
          );
        }
        await web.loadUrl(
          urlRequest: edge.URLRequest(
            url: edge.WebUri(c.request.value.toString()),
          ),
        );
      },
      shouldOverrideUrlLoading: (web, action) async {
        final uri = action.request.url;
        if (!mounted || uri == null) {
          return edge.NavigationActionPolicy.CANCEL;
        }
        final decision = await d?.navigate?.call(
          NavigationRequest(
            url: uri.toString(),
            isMainFrame: action.isForMainFrame,
          ),
        );
        return mounted &&
                decision != NavigationDecision.prevent &&
                c.permits(uri)
            ? edge.NavigationActionPolicy.ALLOW
            : edge.NavigationActionPolicy.CANCEL;
      },
      onPermissionRequest: (_, _) async =>
          edge.PermissionResponse(action: edge.PermissionResponseAction.DENY),
      onLoadStart: (_, url) {
        if (mounted && url != null && c.permits(url)) {
          d?.started?.call(url.toString());
        }
      },
      onLoadStop: (_, url) {
        if (mounted) _checkPuDocument(url);
        if (mounted && url != null && c.permits(url)) {
          d?.finished?.call(url.toString());
        }
      },
      onUpdateVisitedHistory: (_, url, _) {
        if (mounted) _checkPuDocument(url);
        if (mounted && url != null && c.permits(url)) {
          d?.changed?.call(UrlChange(url: url.toString()));
        }
      },
      onProgressChanged: (_, progress) {
        if (mounted) d?.progress?.call(progress);
      },
      onReceivedError: (_, req, err) {
        if (!mounted) return;
        AppLog.logger('core.windows_web').warning(
          'load.failed',
          fields: {'reason_code': err.type.toString(), 'stage': 'webview.load'},
        );
        d?.error?.call(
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
          d?.http?.call(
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
