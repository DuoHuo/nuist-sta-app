part of '../pu_login_page.dart';

/// Windows 用户在 PU 官方网页完成验证后，自动返回当前账号。
class WindowsPuLoginPage extends _PuLoginPageInput {
  const WindowsPuLoginPage({super.key});

  @override
  State<WindowsPuLoginPage> createState() => _WindowsPuLoginPageViewState();
}

class _WindowsPuLoginPageViewState
    extends _PuLoginPageState<WindowsPuLoginPage> {
  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final accent = puAccent(palette);
    return WindowsDetail.reading(
      context,
      Scaffold(
        backgroundColor: palette.pageBg,
        appBar: AppBar(title: const Text('PU 官方登录')),
        body: Stack(
          children: [
            Column(
              children: [
                if (checking)
                  LinearProgressIndicator(
                    minHeight: 2,
                    color: accent,
                    backgroundColor: palette.divider.withValues(alpha: 0.4),
                  ),
                if (message.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                    child: AppNoticeBanner(
                      icon: isError
                          ? Icons.error_outline_rounded
                          : Icons.info_outline_rounded,
                      iconColor: isError ? palette.danger : accent,
                      text: message,
                      elevation: 0,
                      borderColor: palette.divider,
                      onTap: () async => _handleUrl(await web.currentUrl()),
                      onClose: () => setState(() {
                        message = '';
                        isError = false;
                      }),
                    ),
                  ),
                Expanded(child: WebViewWidget(controller: web)),
              ],
            ),
            if (_loadFailed)
              Positioned.fill(
                child: ColoredBox(
                  color: palette.pageBg,
                  child: Center(
                    child: TextButton(
                      onPressed: _open,
                      child: const Text('PU 登录页未能正常显示，点击重新加载'),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
