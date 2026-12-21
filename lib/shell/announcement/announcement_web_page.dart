import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/app_snack_bar.dart';
import '../../core/colors.dart';
import '../../core/logging/app_log.dart';
import '../../core/network/campus_web_vpn.dart';
import '../../core/network/web_diagnostics.dart';
import '../../core/windows_webview.dart';
import 'announcement_models.dart';

/// 构造公告外链页面的工厂；测试环境没有 WebView 平台实现，可替换为伪页面。
typedef AnnouncementWebPageBuilder = Widget Function(AnnouncementLink link);

/// 公告「查看详情」使用的页面工厂，默认为 [AnnouncementWebPage]。
///
/// 仅测试应覆盖此值，用完需恢复。
AnnouncementWebPageBuilder announcementWebPageBuilder = (link) =>
    AnnouncementWebPage(link: link);

/// 公告外链的应用内浏览器：只允许 https 导航，不注入门户会话，不经校园 VPN。
class AnnouncementWebPage extends StatefulWidget {
  const AnnouncementWebPage({super.key, required this.link});

  /// 要打开的链接，由 [AnnouncementLink.tryParse] 保证为 https。
  final AnnouncementLink link;

  @override
  State<AnnouncementWebPage> createState() => _AnnouncementWebPageState();
}

class _AnnouncementWebPageState extends State<AnnouncementWebPage> {
  late final WebViewController _controller;
  late final WebDiagnostics _diagnostics;
  // 外链可能从走 VPN 的小程序上方打开（更新日志链接），必须登记以清除下层代理。
  late final CampusWebVpnLease _vpn;
  int _progress = 0;
  String? _error;
  String? _pageTitle;
  bool _canGoBack = false;
  int _historyRevision = 0;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController();
    _vpn = WindowsWebViewPlatform.bindCampus(
      _controller.platform,
      useCampusVpn: false,
      policy: WindowsWebViewPolicy(
        profile: 'web',
        allowedNavigation: (uri, _) => uri.scheme == 'https',
      ),
    );
    _diagnostics = WebDiagnostics(_controller, scope: 'shell.announcement.web');
    _controller
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (req) {
            final uri = Uri.tryParse(req.url);
            return uri != null && uri.scheme == 'https'
                ? NavigationDecision.navigate
                : NavigationDecision.prevent;
          },
          onProgress: (p) {
            if (mounted) setState(() => _progress = p);
          },
          onPageStarted: (url) {
            _diagnostics.pageStarted(url);
            if (mounted) setState(() => _error = null);
            _syncBackHistory();
          },
          onUrlChange: (_) => _syncBackHistory(),
          onPageFinished: (url) async {
            await _diagnostics.pageFinished(url);
            await _syncBackHistory();
            if (!mounted) return;
            final title = await _controller.getTitle();
            if (mounted && title != null && title.isNotEmpty) {
              setState(() => _pageTitle = title);
            }
          },
          onWebResourceError: (e) {
            _diagnostics.resourceError(e);
            // 只处理主框架错误，子资源失败不影响页面展示。
            if (e.isForMainFrame == false) return;
            if (mounted) setState(() => _error = '页面加载失败');
            _syncBackHistory();
          },
          onHttpError: _diagnostics.httpError,
        ),
      );
    _load();
  }

  Future<void> _load() async {
    try {
      await _diagnostics.attach();
    } catch (error, stackTrace) {
      AppLog.logger(
        'shell.announcement.web',
      ).warning('capture.attach_failed', error: error, stackTrace: stackTrace);
    }
    await _vpn.prepare();
    if (mounted) await _controller.loadRequest(Uri.parse(widget.link.url));
  }

  @override
  void dispose() {
    unawaited(_vpn.release());
    _diagnostics.dispose();
    super.dispose();
  }

  void _copyLink() {
    Clipboard.setData(ClipboardData(text: widget.link.url)).catchError((_) {});
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      AppSnackBar(tone: AppSnackBarTone.success, content: Text('链接已复制')),
    );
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

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final loading = _progress > 0 && _progress < 100;
    return PopScope(
      canPop: !_canGoBack,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onBack();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: '关闭',
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.of(context).pop(),
          ),
          title: Text(
            _pageTitle ?? widget.link.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          actions: [
            IconButton(
              tooltip: '复制链接',
              icon: const Icon(Icons.copy),
              onPressed: _copyLink,
            ),
          ],
          bottom: loading
              ? PreferredSize(
                  preferredSize: const Size.fromHeight(2),
                  child: LinearProgressIndicator(
                    value: _progress / 100,
                    minHeight: 2,
                    color: palette.accent,
                  ),
                )
              : null,
        ),
        // 网页内容是学校自己的页面，不做任何注入或反色，只适配容器层。
        body: _error != null
            ? Center(
                child: Text(_error!, style: TextStyle(color: palette.hint)),
              )
            : WebViewWidget(controller: _controller),
      ),
    );
  }
}
