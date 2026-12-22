part of '../privacy_policy_page.dart';

/// Windows 隐私政策页。
class WindowsPrivacyPolicyPage extends _PrivacyPolicyPageInput {
  const WindowsPrivacyPolicyPage({super.key, super.loader});
  static const assetPath = _PrivacyPolicyPageInput.assetPath;
  @override
  State<WindowsPrivacyPolicyPage> createState() =>
      _WindowsPrivacyPolicyPageViewState();
}

class _WindowsPrivacyPolicyPageViewState
    extends _PrivacyPolicyPageState<WindowsPrivacyPolicyPage> {
  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return WindowsDetail.reading(
      context,
      Scaffold(
        appBar: AppBar(title: const Text('隐私政策')),
        body: FutureBuilder<String>(
          future: _text,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '隐私政策暂时无法显示',
                      style: TextStyle(color: palette.hint, fontSize: 14),
                    ),
                    TextButton(
                      onPressed: () {
                        final next = _load();
                        setState(() {
                          _text = next;
                        });
                      },
                      child: const Text('重试'),
                    ),
                  ],
                ),
              );
            }
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            return UpdateChangelog.scrollable(data: snapshot.data!);
          },
        ),
      ),
    );
  }
}
