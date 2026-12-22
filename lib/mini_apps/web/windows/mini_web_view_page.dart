part of '../mini_web_view_page.dart';

/// Windows H5 小程序的通用承载页：顶栏显示小程序名，正文按原样加载对应入口地址。
class WindowsMiniWebViewPage extends _MiniWebViewPageInput {
  const WindowsMiniWebViewPage({super.key, required super.manifest});

  @override
  State<WindowsMiniWebViewPage> createState() =>
      _WindowsMiniWebViewPageViewState();
}

class _WindowsMiniWebViewPageViewState
    extends _MiniWebViewPageState<WindowsMiniWebViewPage> {
  @override
  String get _webUrl => widget.manifest.resolveUrl(desktop: true)!;

  @override
  Widget build(BuildContext context) {
    // 只管容器层（顶栏、进度条、错误页）；所有网页按原样呈现，不注入样式或反色。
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
                actions: [
                  if (!_preparing && _error == null) ...[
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
}
