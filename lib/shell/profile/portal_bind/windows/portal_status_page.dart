part of '../portal_status_page.dart';

/// Windows 统一门户状态页。
class WindowsPortalStatusPage extends _PortalStatusPageInput {
  const WindowsPortalStatusPage({super.key});

  @override
  State<WindowsPortalStatusPage> createState() =>
      _WindowsPortalStatusPageViewState();
}

class _WindowsPortalStatusPageViewState
    extends _PortalStatusPageState<WindowsPortalStatusPage> {
  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return WindowsDetail.reading(
      context,
      Scaffold(
        backgroundColor: palette.pageBg,
        appBar: AppBar(title: const Text('统一门户')),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : ValueListenableBuilder<PortalCredentialError?>(
                valueListenable: PortalSession.instance.credentialError,
                builder: (context, credentialError, _) {
                  final bundle = _bundle;
                  return CenteredListScope(
                    builder: (context, side) => ListView(
                      padding: EdgeInsets.fromLTRB(
                        side,
                        12,
                        side,
                        24 + MediaQuery.paddingOf(context).bottom,
                      ),
                      children: [
                        _StatusHeader(
                          bundle: bundle,
                          // 没绑定就谈不上失效，避免解绑后还挂着红色横幅。
                          revoked: bundle != null && credentialError != null,
                          revokedMessage: credentialError?.message,
                        ),
                        if (bundle != null) ...[
                          const SizedBox(height: 12),
                          _InfoCard(bundle: bundle, user: _user),
                        ],
                        const SizedBox(height: 12),
                        _actions(bundle),
                        if (kDebugMode) ...[
                          const SizedBox(height: 12),
                          _debugSection(bundle),
                        ],
                      ],
                    ),
                  );
                },
              ),
      ),
    );
  }
}
