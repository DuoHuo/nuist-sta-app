part of '../announcement_web_page.dart';

/// Windows 公告外链页。
class WindowsAnnouncementWebPage extends _AnnouncementWebPageInput {
  const WindowsAnnouncementWebPage({super.key, required super.link});

  @override
  State<WindowsAnnouncementWebPage> createState() =>
      _WindowsAnnouncementWebPageViewState();
}

class _WindowsAnnouncementWebPageViewState
    extends _AnnouncementWebPageState<WindowsAnnouncementWebPage> {
  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final loading = _progress > 0 && _progress < 100;
    return WindowsDetail.reading(
      context,
      PopScope(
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
      ),
    );
  }
}
