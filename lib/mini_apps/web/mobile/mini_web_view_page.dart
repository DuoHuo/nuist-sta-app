part of '../mini_web_view_page.dart';

/// H5 小程序的通用承载页：顶栏显示小程序名，正文按原样加载对应入口地址。
///
/// [AppManifest.showAppBar] 为 false 时不显示顶栏，只保留顶部加载进度条。
///
/// 壳不感知具体网页；H5 小程序只需在注册表登记一条带 url 的
/// [AppManifest]，点击宫格即进入本页。声明了
/// [AppManifest.requiresPortal] 的小程序，会在加载前先把门户会话准备好；
/// 声明了 [AppManifest.useCampusVpn] 的小程序，会先让 WebView 经校园 VPN 出网。
class MiniWebViewPage extends _MiniWebViewPageInput {
  const MiniWebViewPage({super.key, required super.manifest});

  @override
  State<MiniWebViewPage> createState() => _MiniWebViewPageViewState();
}

class _MiniWebViewPageViewState extends _MiniWebViewPageState<MiniWebViewPage> {
  @override
  String get _webUrl => widget.manifest.url!;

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
      child: widget.manifest.showAppBar
          ? Scaffold(
              appBar: AppBar(
                title: Text(widget.manifest.label),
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
}
