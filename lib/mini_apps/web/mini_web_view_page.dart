import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/navigation/app_navigation.dart';
import '../../core/app_manifest.dart';
import '../../core/auth/portal_exceptions.dart';
import '../../core/auth/portal_session.dart';
import '../../core/colors.dart';
import '../../core/logging/app_log.dart';
import '../../core/network/campus_web_vpn.dart';
import '../../core/windows_webview.dart';
import '../../core/network/web_diagnostics.dart';
import '../../core/ui/system_bars.dart';

/// H5 小程序的通用承载页：顶栏显示小程序名，正文加载 [manifest.url]。
///
/// [AppManifest.showAppBar] 为 false 时不显示顶栏，只保留顶部加载进度条。
///
/// 壳不感知具体网页；H5 小程序只需在注册表登记一条带 url 的
/// [AppManifest]，点击宫格即进入本页。声明了
/// [AppManifest.requiresPortal] 的小程序，会在加载前先把门户会话准备好；
/// 声明了 [AppManifest.useCampusVpn] 的小程序，会先让 WebView 经校园 VPN 出网。
class MiniWebViewPage extends StatefulWidget {
  const MiniWebViewPage({super.key, required this.manifest});

  final AppManifest manifest;

  @override
  State<MiniWebViewPage> createState() => _MiniWebViewPageState();
}

class _MiniWebViewPageState extends State<MiniWebViewPage> {
  static final _log = AppLog.logger('web_mini_app.page');

  late final WebViewController _controller;
  late final WebDiagnostics _diagnostics;
  late final CampusWebVpnLease _vpn;

  // 页面加载进度，>0 且 <1 时在顶栏下方显示细进度条。
  int _progress = 0;

  /// 准备校园 VPN 或门户会话时的失败；非 null 时用错误页顶替 WebView。
  PortalException? _error;
  bool _preparing = false;
  bool _canGoBack = false;
  int _historyRevision = 0;
  String? _desktopCss;
  bool _loaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final style = widget.manifest.desktopListCss;
    if (style == null) return;
    final css = AppNavigationScope.desktopOf(context)
        ? style(AppPalette.of(context))
        : null;
    if (css == _desktopCss) return;
    _desktopCss = css;
    if (_loaded) unawaited(_applyDesktopStyle());
  }

  Future<void> _applyDesktopStyle() async {
    final entry = Uri.parse(widget.manifest.url!);
    // 在实际执行时复核页面，避免快速跳转后把列表样式应用到登录或详情。
    try {
      await _controller.runJavaScript('''
        (() => {
          if (location.origin !== ${jsonEncode(entry.origin)} ||
              location.pathname !== ${jsonEncode(entry.path)}) return;
          const css = ${jsonEncode(_desktopCss)};
          const id = 'nuist-desktop-list';
          const previous = document.getElementById(id);
          if (!css) { previous?.remove(); return; }
          const style = previous || document.createElement('style');
          style.id = id;
          style.textContent = css;
          if (!previous) document.head.appendChild(style);
        })()
      ''');
    } catch (error, stack) {
      _log.warning('desktop_style.failed', error: error, stackTrace: stack);
    }
  }

  @override
  void initState() {
    super.initState();
    // 不走 VPN 的页面也要登记：WebView 代理对整个进程生效，以栈顶页面为准。
    _vpn = CampusWebVpn.instance.register(
      useCampusVpn: widget.manifest.useCampusVpn,
      onLost: (error) {
        if (mounted) setState(() => _error = error);
      },
    );
    _controller = WebViewController();
    _diagnostics = WebDiagnostics(_controller, scope: 'web_mini_app.page');
    _controller
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (p) {
            if (mounted) setState(() => _progress = p);
          },
          onPageStarted: (url) {
            _loaded = false;
            _diagnostics.pageStarted(url);
            _syncBackHistory();
          },
          onUrlChange: (_) => _syncBackHistory(),
          onPageFinished: (url) async {
            if (mounted && widget.manifest.desktopListCss != null) {
              _loaded = true;
              if (_desktopCss != null) unawaited(_applyDesktopStyle());
            }
            await _diagnostics.pageFinished(url);
            await _syncBackHistory();
          },
          onWebResourceError: (error) {
            _diagnostics.resourceError(error);
            _syncBackHistory();
          },
          onHttpError: _diagnostics.httpError,
        ),
      );
    _start();
  }

  // 系统在手势开始前就需要知道能否退出，不能等返回回调里再异步查询。
  Future<void> _syncBackHistory() async {
    final revision = ++_historyRevision;
    final canGoBack = await _controller.canGoBack();
    if (!mounted || revision != _historyRevision || canGoBack == _canGoBack) {
      return;
    }
    setState(() => _canGoBack = canGoBack);
  }

  Future<void> _onBack() async {
    final canGoBack = await _controller.canGoBack();
    if (!mounted) return;
    if (canGoBack) {
      await _controller.goBack();
      await _syncBackHistory();
    } else {
      Navigator.of(context).pop();
    }
  }

  Future<void> _start() async {
    try {
      await _diagnostics.attach();
    } catch (error, stackTrace) {
      _log.warning(
        'capture.attach_failed',
        error: error,
        stackTrace: stackTrace,
      );
    }
    if (!mounted) return;
    final url = widget.manifest.url!;
    final manifest = widget.manifest;
    final showPreparing = manifest.requiresPortal || manifest.useCampusVpn;
    if (showPreparing) {
      setState(() {
        _preparing = true;
        _error = null;
      });
    }
    try {
      // 先让代理设置生效再发首个请求；不走 VPN 时等待清除下层页面留下的代理。
      await _vpn.prepare();
      if (manifest.requiresPortal) {
        await _log.operation(
          'portal_session.prepare',
          () async {
            // 先确保有会话，再灌进 WebView —— 顺序反了就只会同步到一份空 Cookie。
            // WebView 里没法探测过期再重试，所以磁盘恢复的缓存不采信，让它走一次
            // SSO 快路径确认。
            await PortalSession.instance.ensureLoggedIn(
              url,
              trustRestored: false,
            );
            await PortalSession.instance.syncToWebView([url]);
          },
          fields: {'app_id': manifest.id},
          failureEvent: 'portal_session.prepare_failed',
        );
      }
    } on PortalException catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _preparing = false;
        });
      }
      return;
    }
    if (!mounted) return;
    if (showPreparing) setState(() => _preparing = false);
    try {
      WindowsWebViewPlatform.configure(
        _controller.platform,
        proxy: manifest.useCampusVpn ? _vpn.proxyPort : null,
      );
      await _controller.loadRequest(Uri.parse(url));
    } catch (error, stackTrace) {
      _log.warning(
        'page.load_failed',
        fields: {'app_id': widget.manifest.id},
        error: error,
        stackTrace: stackTrace,
      );
      rethrow;
    }
  }

  @override
  void dispose() {
    unawaited(_vpn.release());
    _diagnostics.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 只管容器层（顶栏、进度条、错误页）；网页内容是学校自己的页面，不做反色。
    final body = switch ((_error, _preparing)) {
      (final PortalException error, _) => _PortalErrorView(
        error: error,
        onRetry: _start,
      ),
      (_, true) => const Center(child: CircularProgressIndicator()),
      _ => WebViewWidget(controller: _controller),
    };
    return PopScope(
      // 关闭网页历史回退时不拦截返回，直接退出小程序。
      canPop:
          !widget.manifest.backNavigatesWebHistory ||
          _error != null ||
          _preparing ||
          !_canGoBack,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onBack();
      },
      child: widget.manifest.showAppBar || WindowsWebViewPlatform.enabled
          ? Scaffold(
              appBar: AppBar(
                title: Text(widget.manifest.label),
                actions: [
                  if (WindowsWebViewPlatform.enabled &&
                      !_preparing &&
                      _error == null) ...[
                    IconButton(
                      tooltip: '后退',
                      onPressed: _canGoBack ? _controller.goBack : null,
                      icon: const Icon(Icons.arrow_back),
                    ),
                    IconButton(
                      tooltip: '前进',
                      onPressed: () async {
                        if (await _controller.canGoForward()) {
                          await _controller.goForward();
                        }
                      },
                      icon: const Icon(Icons.arrow_forward),
                    ),
                    IconButton(
                      tooltip: '刷新',
                      onPressed: _controller.reload,
                      icon: const Icon(Icons.refresh),
                    ),
                  ],
                ],
                bottom: PreferredSize(
                  preferredSize: const Size.fromHeight(2),
                  child: _progressBar(context),
                ),
              ),
              body: body,
            )
          // 没有 AppBar 代管系统栏，自己按主题设置状态栏图标明暗。
          : AnnotatedRegion<SystemUiOverlayStyle>(
              value: AppSystemBars.of(context),
              child: Scaffold(
                body: SafeArea(
                  bottom: false,
                  // 进度条叠在网页上方，加载结束时不会让网页跳动。
                  child: Stack(
                    children: [
                      Positioned.fill(child: body),
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        child: _progressBar(context),
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }

  /// 加载完成后隐藏；value 传 null 会变成无限循环的不确定进度动画。
  Widget _progressBar(BuildContext context) => _progress < 100
      ? LinearProgressIndicator(
          minHeight: 2,
          value: _progress / 100,
          color: Theme.of(context).colorScheme.primary,
          backgroundColor: AppPalette.of(context).rowDivider,
        )
      : const SizedBox(height: 2);
}

/// 门户会话准备失败时的占位页：网络问题给「重试」，凭据问题引到绑定页。
class _PortalErrorView extends StatelessWidget {
  const _PortalErrorView({required this.error, required this.onRetry});

  final PortalException error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final needsBinding = error is PortalCredentialError;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              needsBinding ? Icons.gpp_maybe_outlined : Icons.wifi_off,
              size: 40,
              color: palette.hint,
            ),
            const SizedBox(height: 12),
            Text(
              needsBinding ? '需要统一门户身份' : '网络不可用',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: palette.titleText,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              error.message,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: palette.hint, height: 1.5),
            ),
            const SizedBox(height: 20),
            if (needsBinding)
              FilledButton(
                onPressed: () => AppNavigation.push(context, '/portal-bind'),
                child: const Text('去绑定'),
              )
            else
              OutlinedButton(onPressed: onRetry, child: const Text('重试')),
          ],
        ),
      ),
    );
  }
}
