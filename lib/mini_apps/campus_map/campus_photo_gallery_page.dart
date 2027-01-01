import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/navigation/app_page.dart';
import '../../core/logging/app_log.dart';
import '../../core/radii.dart';
import 'campus_map_photos.dart';
import 'campus_map_source.dart';
import 'campus_map_widgets.dart';

/// 实拍图片浏览页：先看缩略图网格，点开进入大图左右翻页（百度地图式）。
class CampusPhotoGalleryPage extends StatefulWidget {
  const CampusPhotoGalleryPage({
    super.key,
    required this.source,
    required this.buildingId,
    required this.buildingName,
    this.initialPhotos = const [],
    this.resolveImageUrl,
  });

  final CampusBuildingPhotosSource? source;
  final String buildingId;
  final String buildingName;
  final List<CampusPhoto> initialPhotos;
  final String Function(String url)? resolveImageUrl;

  @override
  State<CampusPhotoGalleryPage> createState() => _CampusPhotoGalleryPageState();
}

class _CampusPhotoGalleryPageState extends State<CampusPhotoGalleryPage> {
  static final _log = AppLog.logger('campus_map.photos');
  MapPalette get colors => MapPalette.of(context);

  late List<CampusPhoto> _photos = widget.initialPhotos;
  bool _loading = false;
  String? _error;
  Uri? _proxyOrigin;

  @override
  void initState() {
    super.initState();
    if (_photos.isEmpty) {
      _load();
    } else if (widget.resolveImageUrl == null &&
        widget.source is CampusMapResourceProxySource) {
      unawaited(_ensureProxy());
    }
  }

  Future<void> _ensureProxy() async {
    final source = widget.source;
    if (source is! CampusMapResourceProxySource) return;
    final proxy = source as CampusMapResourceProxySource;
    try {
      final origin = await proxy.ensureResourceProxy();
      if (!mounted || origin == _proxyOrigin) return;
      setState(() => _proxyOrigin = origin);
    } catch (_) {
      // 代理启动失败时回退直连地址。
    }
  }

  String _resolveUrl(String url) {
    final resolver = widget.resolveImageUrl;
    if (resolver != null) return resolver(url);
    final source = widget.source;
    if (source case final CampusMapResourceProxySource proxy) {
      final parsed = Uri.tryParse(url);
      if (parsed != null) {
        return proxy
            .rewriteResourceUri(parsed, proxyOrigin: _proxyOrigin)
            .toString();
      }
    }
    return url;
  }

  Future<void> _load() async {
    final source = widget.source;
    if (source == null) {
      setState(() => _error = '当前地图服务未提供实拍图片');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final proxyFuture = source is CampusMapResourceProxySource
          ? (source as CampusMapResourceProxySource)
                .ensureResourceProxy()
                .catchError((Object _) => null)
          : Future<Uri?>.value(null);
      final photosFuture = _log.operation(
        'photos.load',
        () => source.loadBuildingPhotos(widget.buildingId),
        resultFields: (items) => {'count': items.length},
      );
      final origin = await proxyFuture;
      final photos = await photosFuture;
      if (!mounted) return;
      setState(() {
        _proxyOrigin = origin;
        _photos = photos;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error is CampusPhotoException ? error.message : '实拍图片加载失败';
      });
    }
  }

  void _openViewer(int index) {
    Navigator.of(context).push(
      AppPageRoute<void>(
        builder: (_) => CampusPhotoViewerPage(
          photos: _photos,
          initialIndex: index,
          buildingName: widget.buildingName,
          resolveImageUrl: _resolveUrl,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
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
  );

  Widget _body() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2.4));
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.image_not_supported_outlined,
                size: 34,
                color: colors.secondary,
              ),
              const SizedBox(height: 12),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, color: colors.ink),
              ),
              const SizedBox(height: 12),
              TextButton(onPressed: _load, child: const Text('重新加载')),
            ],
          ),
        ),
      );
    }
    if (_photos.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.photo_library_outlined,
                size: 34,
                color: colors.secondary,
              ),
              const SizedBox(height: 12),
              const Text(
                '暂无实拍图片',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Text(
                '采集并上传后，这里会显示建筑实景。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: colors.secondary),
              ),
            ],
          ),
        ),
      );
    }
    return GridView.builder(
      padding: EdgeInsets.fromLTRB(
        12,
        12,
        12,
        12 + MediaQuery.paddingOf(context).bottom,
      ),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        crossAxisSpacing: 8,
        mainAxisSpacing: 8,
      ),
      itemCount: _photos.length,
      itemBuilder: (context, index) {
        final photo = _photos[index];
        return Semantics(
          button: true,
          label: photo.label.isEmpty ? '第 ${index + 1} 张实拍图片' : photo.label,
          child: InkWell(
            onTap: () => _openViewer(index),
            borderRadius: BorderRadius.circular(12),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: _PhotoImage(photo: photo, resolveImageUrl: _resolveUrl),
            ),
          ),
        );
      },
    );
  }
}

/// 大图浏览：左右翻页 + 双指缩放 + 页码/说明。
class CampusPhotoViewerPage extends StatefulWidget {
  const CampusPhotoViewerPage({
    super.key,
    required this.photos,
    required this.buildingName,
    this.initialIndex = 0,
    this.resolveImageUrl,
  });

  final List<CampusPhoto> photos;
  final String buildingName;
  final int initialIndex;
  final String Function(String url)? resolveImageUrl;

  @override
  State<CampusPhotoViewerPage> createState() => _CampusPhotoViewerPageState();
}

class _CampusPhotoViewerPageState extends State<CampusPhotoViewerPage> {
  late final PageController _controller = PageController(
    initialPage: widget.initialIndex,
  );
  late int _index = widget.initialIndex;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.photos[_index];
    return Scaffold(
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

class _PhotoImage extends StatelessWidget {
  const _PhotoImage({
    required this.photo,
    this.fit = BoxFit.cover,
    this.resolveImageUrl,
  });
  final CampusPhoto photo;
  final BoxFit fit;
  final String Function(String url)? resolveImageUrl;

  @override
  Widget build(BuildContext context) {
    final colors = MapPalette.of(context);
    final effectiveUrl = resolveImageUrl?.call(photo.url) ?? photo.url;
    return LayoutBuilder(
      builder: (context, constraints) {
        ImageProvider provider = NetworkImage(effectiveUrl);
        if (fit == BoxFit.cover &&
            constraints.hasBoundedWidth &&
            constraints.hasBoundedHeight) {
          // 缩略图按物理展示尺寸解码，避免网格中的每张相机原图占用数十 MB。
          // 留两倍余量给 cover 裁切，大图浏览继续保留原始分辨率用于缩放。
          final ratio = MediaQuery.devicePixelRatioOf(context);
          provider = ResizeImage(
            provider,
            width: (constraints.maxWidth * ratio * 2).ceil().clamp(1, 1024),
            height: (constraints.maxHeight * ratio * 2).ceil().clamp(1, 1024),
            policy: ResizeImagePolicy.fit,
          );
        }
        return Image(
          image: provider,
          fit: fit,
          width: double.infinity,
          height: double.infinity,
          loadingBuilder: (context, child, progress) => progress == null
              ? child
              : ColoredBox(
                  color: colors.field,
                  child: const Center(
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                ),
          errorBuilder: (context, error, stack) => ColoredBox(
            color: colors.field,
            child: Center(
              child: Icon(
                Icons.broken_image_outlined,
                color: colors.secondary,
                size: 26,
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 详情卡片里的实拍图片入口：有图时显示缩略图条与张数，点击进入浏览页。
class CampusBuildingPhotosEntry extends StatefulWidget {
  const CampusBuildingPhotosEntry({
    super.key,
    required this.source,
    required this.buildingId,
    required this.buildingName,
  });

  final CampusBuildingPhotosSource? source;
  final String buildingId;
  final String buildingName;

  @override
  State<CampusBuildingPhotosEntry> createState() =>
      _CampusBuildingPhotosEntryState();
}

class _CampusBuildingPhotosEntryState extends State<CampusBuildingPhotosEntry> {
  MapPalette get colors => MapPalette.of(context);

  List<CampusPhoto> _photos = const [];
  bool _loading = false;
  String? _error;
  Uri? _proxyOrigin;
  int _revision = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant CampusBuildingPhotosEntry oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.buildingId != widget.buildingId ||
        oldWidget.source != widget.source) {
      _photos = const [];
      _proxyOrigin = null;
      unawaited(_load());
    }
  }

  String _resolveUrl(String url) {
    final source = widget.source;
    if (source case final CampusMapResourceProxySource proxy) {
      final parsed = Uri.tryParse(url);
      if (parsed != null) {
        return proxy
            .rewriteResourceUri(parsed, proxyOrigin: _proxyOrigin)
            .toString();
      }
    }
    return url;
  }

  Future<void> _load() async {
    final revision = ++_revision;
    final source = widget.source;
    if (source == null) {
      setState(() => _error = '当前地图服务未提供实拍图片');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final proxyFuture = source is CampusMapResourceProxySource
          ? (source as CampusMapResourceProxySource)
                .ensureResourceProxy()
                .catchError((Object _) => null)
          : Future<Uri?>.value(null);
      final photosFuture = source.loadBuildingPhotos(widget.buildingId);
      final origin = await proxyFuture;
      final photos = await photosFuture;
      if (!mounted || revision != _revision) return;
      setState(() {
        _proxyOrigin = origin;
        _photos = photos;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || revision != _revision) return;
      setState(() {
        _loading = false;
        _error = error is CampusPhotoException ? error.message : '实拍图片加载失败';
      });
    }
  }

  void _open() {
    Navigator.of(context).push(
      AppPageRoute<void>(
        builder: (_) => CampusPhotoGalleryPage(
          source: widget.source,
          buildingId: widget.buildingId,
          buildingName: widget.buildingName,
          initialPhotos: _photos,
          resolveImageUrl: _resolveUrl,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 没有照片（加载中或确认为空）时整块不占位，免得空卡片挤占面板；
    // 加载失败仍显示，让用户能看到原因并重试。
    if (_error == null && _photos.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: _card(context),
    );
  }

  Widget _card(BuildContext context) => MapSurface(
    child: InkWell(
      onTap: _photos.isEmpty ? null : _open,
      borderRadius: BorderRadius.circular(AppRadii.of(context).card),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.photo_library_outlined,
                  color: colors.blue,
                  size: 22,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '实拍图片',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          _loading
                              ? '正在加载…'
                              : _error ??
                                    (_photos.isEmpty
                                        ? '暂无实拍图片'
                                        : '${_photos.length} 张实景照片'),
                          style: TextStyle(
                            fontSize: 12,
                            color: colors.secondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (_loading)
                  const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                else if (_photos.isEmpty)
                  IconButton(
                    tooltip: '重新加载实拍图片',
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    onPressed: widget.source == null ? null : _load,
                    icon: const Icon(Icons.refresh_rounded),
                  )
                else
                  const Icon(Icons.chevron_right_rounded),
              ],
            ),
            if (_photos.isNotEmpty) ...[
              const SizedBox(height: 12),
              SizedBox(
                height: 72,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _photos.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, index) => ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: SizedBox(
                      width: 96,
                      child: _PhotoImage(
                        photo: _photos[index],
                        resolveImageUrl: _resolveUrl,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    ),
  );
}
