part of '../campus_photo_gallery_page.dart';

/// Windows 校园相册页。
class WindowsCampusPhotoGalleryPage extends _CampusPhotoGalleryPageInput {
  const WindowsCampusPhotoGalleryPage({
    super.key,
    required super.source,
    required super.buildingId,
    required super.buildingName,
    super.initialPhotos,
    super.resolveImageUrl,
  });

  @override
  State<WindowsCampusPhotoGalleryPage> createState() =>
      _WindowsCampusPhotoGalleryPageViewState();
}

class _WindowsCampusPhotoGalleryPageViewState
    extends _CampusPhotoGalleryPageState<WindowsCampusPhotoGalleryPage> {
  @override
  Widget build(BuildContext context) => WindowsDetail.reading(
    context,
    Scaffold(
      backgroundColor: colors.surface,
      appBar: AppBar(
        title: Text('${widget.buildingName} · 实拍图片'),
        backgroundColor: colors.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        actions: [
          MapIconButton(
            icon: Icons.refresh_rounded,
            label: '刷新实拍图片',
            onPressed: _loading ? null : _load,
          ),
        ],
      ),
      body: _body(),
    ),
  );
}

/// Windows 照片查看页。
class WindowsCampusPhotoViewerPage extends _CampusPhotoViewerPageInput {
  const WindowsCampusPhotoViewerPage({
    super.key,
    required super.photos,
    required super.buildingName,
    super.initialIndex,
    super.resolveImageUrl,
  });

  @override
  State<WindowsCampusPhotoViewerPage> createState() =>
      _WindowsCampusPhotoViewerPageViewState();
}

class _WindowsCampusPhotoViewerPageViewState
    extends _CampusPhotoViewerPageState<WindowsCampusPhotoViewerPage> {
  @override
  Widget build(BuildContext context) {
    final current = widget.photos[_index];
    return Scaffold(
      extendBodyBehindAppBar: false,
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        surfaceTintColor: Colors.transparent,
        foregroundColor: Colors.white,
        elevation: 0,
        title: Text(
          widget.buildingName,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Center(
              child: Text(
                '${_index + 1}/${widget.photos.length}',
                style: const TextStyle(fontSize: 13, color: Colors.white70),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: PageView.builder(
              controller: _controller,
              itemCount: widget.photos.length,
              onPageChanged: (value) => setState(() => _index = value),
              itemBuilder: (context, index) => InteractiveViewer(
                maxScale: 4,
                child: Center(
                  child: _PhotoImage(
                    photo: widget.photos[index],
                    fit: BoxFit.contain,
                    resolveImageUrl: widget.resolveImageUrl,
                  ),
                ),
              ),
            ),
          ),
          if (current.label.isNotEmpty)
            Padding(
              padding: EdgeInsets.fromLTRB(
                20,
                12,
                20,
                MediaQuery.paddingOf(context).bottom + 16,
              ),
              child: Text(
                current.label,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white, fontSize: 13),
              ),
            ),
        ],
      ),
    );
  }
}
