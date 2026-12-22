part of '../library_detail_page.dart';

/// Windows 书目和馆藏分别加载，封面可用时补入书目信息。
class WindowsLibraryDetailPage extends _LibraryDetailPageInput {
  const WindowsLibraryDetailPage({
    super.key,
    required super.api,
    required super.bookId,
  });

  @override
  State<WindowsLibraryDetailPage> createState() =>
      _WindowsLibraryDetailPageViewState();
}

class _WindowsLibraryDetailPageViewState
    extends _LibraryDetailPageState<WindowsLibraryDetailPage> {
  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final heading = Theme.of(context).textTheme.titleMedium;
    return WindowsDetail.reading(
      context,
      Scaffold(
        appBar: AppBar(title: const Text('馆藏详情')),
        backgroundColor: palette.pageBg,
        body: SafeArea(
          top: false,
          // 内容画到导航栏下方，列表末尾留白里补上导航栏高度。
          bottom: false,
          child: Stack(
            fit: StackFit.expand,
            children: [
              _buildDetails(heading, palette),
              if (_isbnCopied case final copied?)
                Positioned(
                  top: 8,
                  left: 16,
                  right: 16,
                  child: IgnorePointer(
                    child: Semantics(
                      liveRegion: true,
                      child: Material(
                        color: palette.surface,
                        elevation: 3,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(color: palette.divider),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.only(left: 16),
                          child: AppSnackBarContent(
                            tone: copied
                                ? AppSnackBarTone.success
                                : AppSnackBarTone.error,
                            child: Text(copied ? 'ISBN 已复制' : '无法复制 ISBN'),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
