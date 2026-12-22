part of '../campus_place_detail_page.dart';

/// 地物详情页：建筑、地点 POI、通用地物共用同一个页面。
///
/// 三类地物各有稳定编号（建筑 `building_id` / POI `poi_id` / 通用地物
/// `feature_id`），因此都能被单独打开、分享与深链（路由 `/place/:placeId`）。
/// 页面按编号自行取数，不依赖地图页是否已经打开；建筑专有的 3D 模型与实景
/// 照片模块按数据源能力显示。
///
/// 注意：只有进了业务库的地物才有详情页。底图瓦片里的道路、绿地等要素没有
/// 业务编号，点不开——要让某类地物能被点开，得先在管理台把它提交进库。
class CampusPlaceDetailPage extends _CampusPlaceDetailPageInput {
  const CampusPlaceDetailPage({
    super.key,
    required super.placeId,
    super.source,
  });

  @override
  State<CampusPlaceDetailPage> createState() =>
      _CampusPlaceDetailPageViewState();
}

class _CampusPlaceDetailPageViewState
    extends _CampusPlaceDetailPageState<CampusPlaceDetailPage> {
  @override
  Widget build(BuildContext context) {
    final place = _place;
    return Scaffold(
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
    );
  }
}
