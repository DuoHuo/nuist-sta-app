part of '../portal_import_page.dart';

/// 移动端导入通行密钥页。
class PortalImportPage extends _PortalImportPageInput {
  const PortalImportPage({super.key});

  @override
  State<PortalImportPage> createState() => _PortalImportPageViewState();
}

class _PortalImportPageViewState
    extends _PortalImportPageState<PortalImportPage> {
  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Scaffold(
      backgroundColor: palette.pageBg,
      appBar: AppBar(title: const Text('导入通行密钥')),
      body: Stack(
        children: [
          ListView(
            padding: EdgeInsets.fromLTRB(
              16,
              12,
              16,
              24 + MediaQuery.paddingOf(context).bottom,
            ),
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                child: Text(
                  '在另一台设备的「导出通行密钥」页生成内容后，选择一种方式读入。',
                  style: TextStyle(
                    fontSize: 13,
                    color: palette.labelText,
                    height: 1.5,
                  ),
                ),
              ),
              PortalCard(
                child: Column(
                  children: [
                    PortalActionRow(
                      icon: Icons.qr_code_scanner,
                      label: '扫描二维码',
                      hint: '对准另一台设备屏幕上的二维码',
                      onTap: _busy ? null : _fromScan,
                      showDivider: true,
                    ),
                    PortalActionRow(
                      icon: Icons.content_paste_outlined,
                      label: '粘贴文本',
                      hint: '粘贴以 nuistkey1: 开头的内容',
                      onTap: _busy ? null : _fromText,
                      showDivider: true,
                    ),
                    PortalActionRow(
                      icon: Icons.folder_open_outlined,
                      label: '选择文件',
                      hint: '读取 .nuistkey 文件',
                      onTap: _busy ? null : _fromFile,
                      showDivider: false,
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (_busy)
            ColoredBox(
              // 半透明遮罩取页面底色：浅色下还是原来的白纱，深色下不会糊成一片白。
              color: palette.pageBg.withValues(alpha: 0.4),
              child: const Center(child: CircularProgressIndicator()),
            ),
        ],
      ),
    );
  }
}
