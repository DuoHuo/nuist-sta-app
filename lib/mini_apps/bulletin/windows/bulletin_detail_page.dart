part of '../bulletin_detail_page.dart';

/// Windows 在应用内优先以原生排版阅读学校官网的公告正文。
class WindowsBulletinDetailPage extends _BulletinDetailPageInput {
  const WindowsBulletinDetailPage({
    super.key,
    required super.bulletin,
    super.api,
    super.repository,
  });

  @override
  State<WindowsBulletinDetailPage> createState() =>
      _WindowsBulletinDetailPageViewState();
}

class _WindowsBulletinDetailPageViewState
    extends _BulletinDetailPageState<WindowsBulletinDetailPage> {
  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final detail = _detail;
    return WindowsDetail.reading(
      context,
      Scaffold(
        backgroundColor: palette.pageBg,
        appBar: AppBar(
          title: const Text('公告详情'),
          actions: [
            if (detail != null) ...[
              IconButton(
                tooltip: '刷新正文',
                icon: const Icon(Icons.refresh),
                onPressed: _refreshing ? null : _refreshDocument,
              ),
              IconButton(
                tooltip: '复制全文',
                icon: const Icon(Icons.copy_outlined),
                onPressed: () => _copyDocument(detail),
              ),
            ],
          ],
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(2),
            child: ValueListenableBuilder<int>(
              valueListenable: _progress,
              builder: (context, progress, _) =>
                  _webViewController != null && progress < 100
                  ? LinearProgressIndicator(
                      minHeight: 2,
                      value: progress / 100,
                      color: palette.accent,
                      backgroundColor: palette.rowDivider,
                    )
                  : const SizedBox(height: 2),
            ),
          ),
        ),
        body: detail != null
            ? _buildNativeDocument(detail, palette)
            : _webViewController != null
            ? _buildWebViewFallback(palette)
            : _failed
            ? Center(
                child: OutlinedButton(
                  onPressed: _refreshing ? null : _refreshDocument,
                  child: const Text('公告加载失败，点击重试'),
                ),
              )
            : const Center(child: CircularProgressIndicator()),
      ),
    );
  }
}
