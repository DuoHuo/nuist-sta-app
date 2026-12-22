part of '../portal_export_page.dart';

/// Windows 导出通行密钥页。
class WindowsPortalExportPage extends _PortalExportPageInput {
  const WindowsPortalExportPage({super.key});

  @override
  State<WindowsPortalExportPage> createState() =>
      _WindowsPortalExportPageViewState();
}

class _WindowsPortalExportPageViewState
    extends _PortalExportPageState<WindowsPortalExportPage> {
  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return WindowsDetail.reading(
      context,
      Scaffold(
        backgroundColor: palette.pageBg,
        appBar: AppBar(title: const Text('导出通行密钥')),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: EdgeInsets.fromLTRB(
                  16,
                  12,
                  16,
                  24 + MediaQuery.paddingOf(context).bottom,
                ),
                children: _text == null ? _setupChildren() : _resultChildren(),
              ),
      ),
    );
  }
}
