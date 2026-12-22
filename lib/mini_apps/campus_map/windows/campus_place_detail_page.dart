part of '../campus_place_detail_page.dart';

/// Windows 地物详情页：建筑、地点 POI、通用地物共用同一个页面。
class WindowsCampusPlaceDetailPage extends _CampusPlaceDetailPageInput {
  const WindowsCampusPlaceDetailPage({
    super.key,
    required super.placeId,
    super.source,
  });

  @override
  State<WindowsCampusPlaceDetailPage> createState() =>
      _WindowsCampusPlaceDetailPageViewState();
}

class _WindowsCampusPlaceDetailPageViewState
    extends _CampusPlaceDetailPageState<WindowsCampusPlaceDetailPage> {
  @override
  Widget build(BuildContext context) {
    final place = _place;
    return WindowsDetail.reading(
      context,
      Scaffold(
        backgroundColor: colors.surface,
        appBar: AppBar(
          title: Text(
            place != null && place.name.isNotEmpty ? place.name : '地物详情',
          ),
          backgroundColor: colors.panel,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
            ? _ErrorView(message: _error!, onRetry: _load)
            : _content(place!),
      ),
    );
  }
}
