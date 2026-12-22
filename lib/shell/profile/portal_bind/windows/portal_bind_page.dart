part of '../portal_bind_page.dart';

/// Windows 绑定统一门户页。
class WindowsPortalBindPage extends _PortalBindPageInput {
  const WindowsPortalBindPage({super.key});
  static final portalHost = _PortalBindPageInput.portalHost;
  static final portalUrl = _PortalBindPageInput.portalUrl;
  @override
  State<WindowsPortalBindPage> createState() =>
      _WindowsPortalBindPageViewState();
}

class _WindowsPortalBindPageViewState
    extends _PortalBindPageState<WindowsPortalBindPage> {
  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final error = _error;
    // WebView 里是门户自己的页面，不注入任何样式脚本，只适配容器层。
    return WindowsDetail.reading(
      context,
      Scaffold(
        appBar: AppBar(
          title: const Text('绑定统一门户'),
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(2),
            // 加载完成后隐藏；value 传 null 会变成无限循环的不确定进度动画。
            child: _progress < 100
                ? LinearProgressIndicator(
                    minHeight: 2,
                    value: _progress / 100,
                    color: Theme.of(context).colorScheme.primary,
                    backgroundColor: palette.rowDivider,
                  )
                : const SizedBox(height: 2),
          ),
        ),
        body: Column(
          children: [
            Material(
              color: error == null
                  ? Theme.of(context).colorScheme.primaryContainer
                  : Theme.of(context).colorScheme.errorContainer,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                child: Row(
                  children: [
                    Icon(
                      error == null ? Icons.info_outline : Icons.error_outline,
                      size: 18,
                      color: error == null
                          ? Theme.of(context).colorScheme.onPrimaryContainer
                          : Theme.of(context).colorScheme.onErrorContainer,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        error ?? _hint,
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                    if (error != null)
                      TextButton(onPressed: _retry, child: const Text('重试'))
                    else if (!_finished)
                      TextButton(
                        onPressed: _switchAccount,
                        child: const Text('换个账号'),
                      ),
                  ],
                ),
              ),
            ),
            Expanded(child: WebViewWidget(controller: _controller)),
          ],
        ),
      ),
    );
  }
}
