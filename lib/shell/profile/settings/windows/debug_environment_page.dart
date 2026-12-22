part of '../debug_environment_page.dart';

/// Windows 调试环境页。
class WindowsDebugEnvironmentPage extends _DebugEnvironmentPageInput {
  const WindowsDebugEnvironmentPage({super.key});

  @override
  State<WindowsDebugEnvironmentPage> createState() =>
      _WindowsDebugEnvironmentPageViewState();
}

class _WindowsDebugEnvironmentPageViewState
    extends _DebugEnvironmentPageState<WindowsDebugEnvironmentPage> {
  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return WindowsDetail.reading(
      context,
      Scaffold(
        backgroundColor: palette.pageBg,
        appBar: AppBar(title: const Text('调试环境')),
        body: AbsorbPointer(
          absorbing: _busy,
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            children: [
              _note(
                '当前环境 · ${DebugEnvironment.mixed
                    ? '混合环境'
                    : DebugEnvironment.enabled
                    ? '调试服务器'
                    : '真实环境'}',
              ),
              if (DebugEnvironment.startupError case final message?)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(message, style: TextStyle(color: palette.danger)),
                ),
              _environment(),
              if (_remote && _connected) ...[
                _account(),
                if (_admin) _simulation(),
              ],
            ],
          ),
        ),
        bottomNavigationBar: Material(
          color: palette.surface,
          child: SafeArea(
            top: false,
            minimum: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: FilledButton(
              onPressed: _busy || (_dirty && !_admin) ? null : _apply,
              child: Text(
                _busy
                    ? '处理中…'
                    : _dirty
                    ? '保存到服务器并重启'
                    : _draft.mixed
                    ? '应用混合环境并重启'
                    : _remote
                    ? '使用调试服务器并重启'
                    : '使用真实环境并重启',
              ),
            ),
          ),
        ),
      ),
    );
  }
}
