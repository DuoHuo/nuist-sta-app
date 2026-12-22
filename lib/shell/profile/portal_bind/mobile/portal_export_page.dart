part of '../portal_export_page.dart';

/// 移动端导出通行密钥页。
class PortalExportPage extends _PortalExportPageInput {
  const PortalExportPage({super.key});

  @override
  State<PortalExportPage> createState() => _PortalExportPageViewState();
}

class _PortalExportPageViewState
    extends _PortalExportPageState<PortalExportPage> {
  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Scaffold(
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
    );
  }
}
