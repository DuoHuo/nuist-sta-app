import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/logging/app_log.dart';
import '../../core/shuttle/shuttle_stations.dart';
import '../../core/windows_webview.dart';
import 'campus_map_canvas.dart';
import 'campus_map_data.dart';
import 'campus_map_native.dart';

/// 仅在 Windows 替换地图画布，搜索、楼层、详情及车辆订阅仍由原生页面管理。
class CampusMapWindows extends StatefulWidget {
  const CampusMapWindows({
    super.key,
    required this.configuration,
    required this.origin,
  });
  final CampusMapCanvas configuration;
  final Uri origin;
  @override
  State<CampusMapWindows> createState() => _CampusMapWindowsState();
}

class _CampusMapWindowsState extends State<CampusMapWindows> {
  late WebViewController _web;
  Timer? _timer;
  bool _ready = false, _failed = false;
  int _generation = 0;
  CampusMapCanvas get c => widget.configuration;
  @override
  void initState() {
    super.initState();
    _open();
  }

  void _open() {
    final generation = ++_generation;
    _timer?.cancel();
    _ready = _failed = false;
    final url = widget.origin.resolve('/desktop/map.html');
    void fail() {
      if (mounted && generation == _generation) {
        _timer?.cancel();
        setState(() => _failed = true);
      }
    }

    _timer = Timer(const Duration(seconds: 45), fail);
    _web = WebViewController();
    WindowsWebViewPlatform.configure(
      _web.platform,
      policy: WindowsWebViewPolicy(
        profile: 'map',
        clearCookiesOnLogout: false,
        allowedNavigation: (uri, _) => uri.toString() == url.toString(),
      ),
    );
    _web
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel(
        'CampusMap',
        onMessageReceived: (m) {
          if (!mounted || generation != _generation) return;
          if (m.message == 'error') {
            fail();
            return;
          }
          if (m.message == 'ready') {
            _timer?.cancel();
            _ready = true;
            _update();
            return;
          }
          final parts = m.message.split(':');
          final id = parts.skip(1).join(':');
          if (id.isEmpty ||
              !{'room', 'place', 'street', 'feature'}.contains(parts.first)) {
            return;
          }
          if (parts.first == 'room') {
            for (final room in c.rooms) {
              if (room.id == id && room.floorId == c.floor?.id) {
                c.onRoomSelected(room);
                return;
              }
            }
            return;
          }
          for (final place in [...c.markerPlaces, ...c.places]) {
            if (parts.first == 'feature'
                ? place.featureId?.toString() != id
                : place.id != id) {
              continue;
            }
            if (parts.first == 'street') {
              c.onStreetEntry?.call(place);
            } else {
              c.onPlaceSelected(place);
            }
            return;
          }
        },
      )
      ..setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (req) => req.url == url.toString()
              ? NavigationDecision.navigate
              : NavigationDecision.prevent,
          onWebResourceError: (e) {
            if (e.isForMainFrame == true) fail();
          },
          onPageFinished: (_) async {
            if (!mounted || generation != _generation) return;
            try {
              final style = jsonDecode(c.styleUrl);
              await _web.runJavaScript(
                'window.startCampus(${jsonEncode(style)})',
              );
            } catch (e, st) {
              AppLog.logger('campus_map.windows')
                  .warning('style.failed', error: e, stackTrace: st);
              fail();
            }
          },
        ),
      )
      ..loadRequest(url);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(CampusMapWindows oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_ready && !_failed) _update(oldWidget.configuration);
  }

  Future<void> _update([CampusMapCanvas? old]) async {
    final generation = _generation;
    final selected = c.selectedPlace;
    final transit = c.mapLayer == CampusMapLayer.transit;
    final state = {
      if (old == null ||
          old.buildingGeoJson != c.buildingGeoJson ||
          old.places != c.places)
        'buildings': c.buildingGeoJson == null
            ? null
            : CampusMapNative.buildBuildingsGeoJsonWithHeights(
                c.buildingGeoJson!,
                CampusMapNative.extractBuildingHeights(c.places),
              ),
      if (old == null || old.featuresGeoJson != c.featuresGeoJson)
        'features': c.featuresGeoJson,
      if (old == null || old.floorGeoJson != c.floorGeoJson)
        'rooms': c.floorGeoJson,
      if (old == null ||
          old.streetCoverage != c.streetCoverage ||
          old.streetCoverageGeoJson != c.streetCoverageGeoJson)
        'street': c.streetCoverage ? c.streetCoverageGeoJson : null,
      if (old == null ||
          old.routeGeoJson != c.routeGeoJson ||
          old.showRoute != c.showRoute)
        'route': c.showRoute ? c.routeGeoJson : null,
      'passed': c.routePassedGeoJson,
      'layer': c.mapLayer.name,
      'zoom': c.zoomDelta,
      'reset': c.resetToken,
      'focus': c.focusToken,
      'user': c.userPoint?.toJson(),
      'nav': c.navigating ? c.navPoint?.toJson() : null,
      'bearing': c.navBearing,
      'fit': c.fitRoute,
      'room': c.selectedRoom?.id,
      'building': selected?.buildingId ?? selected?.id,
      'selected': selected?.id,
      'center': (selected?.center ?? selected?.entrance)?.toJson(),
      'offset': [
        (c.viewportInsets.left - c.viewportInsets.right) / 2,
        (c.viewportInsets.top - c.viewportInsets.bottom) / 2,
      ],
      'pins': [
        for (final p in c.markerPlaces)
          if (p.center != null)
            {'id': p.id, 'point': p.center!.toJson(), 'name': p.name},
      ],
      'buses': [
        if (transit)
          for (final v in c.shuttleVehicles)
            if (v.online) {'point': v.point.toJson(), 'name': '小公交'},
      ],
      'stops': [
        if (transit)
          for (final s in shuttleStations)
            for (final point in [s.first, s.second])
              {'point': point.toJson(), 'name': s.name},
      ],
    };
    try {
      await _web.runJavaScript('window.updateCampus(${jsonEncode(state)})');
    } catch (e, st) {
      AppLog.logger('campus_map.windows')
          .warning('update.failed', error: e, stackTrace: st);
      if (mounted && generation == _generation) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) => _failed
      ? Center(
          child: TextButton(
            onPressed: () => setState(_open),
            child: const Text('地图加载失败，点击重试'),
          ),
        )
      : WebViewWidget(controller: _web);
}
