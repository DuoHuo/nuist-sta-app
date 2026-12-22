part of '../campus_map_page.dart';

/// Windows CampusMapPage 独立布局。
class WindowsCampusMapPage extends _CampusMapPageInput {
  const WindowsCampusMapPage({
    super.key,
    super.styleUrl,
    super.source,
    super.useNativeMap,
    super.location,
    super.heading,
    super.shuttleSource,
  });

  @override
  State<WindowsCampusMapPage> createState() => _WindowsCampusMapPageViewState();
}

class _WindowsCampusMapPageViewState
    extends _CampusMapPageState<WindowsCampusMapPage> {
  @override
  Widget _placeDetails(String id) =>
      WindowsCampusPlaceDetailPage(placeId: id, source: widget.source);

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      // 状态栏压在地图底图上，底图目前只有浅色素材，所以深色模式下也用深色图标；
      // 导航栏底部多为随主题的面板，沿用应用默认样式。
      value: AppSystemBars.of(context).copyWith(
        statusBarBrightness: Brightness.light,
        statusBarIconBrightness: Brightness.dark,
      ),
      child: PopScope<Object?>(
        canPop: _place == null,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) {
            if (_isNavigating) {
              _stopNavigation();
            } else if (_route != null) {
              _endRoute();
            } else if (_floor != null) {
              _leaveIndoor();
            } else {
              _clearSelection();
            }
          }
        },
        child: Scaffold(
          resizeToAvoidBottomInset: false,
          body: LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 740;
              final safe = MediaQuery.paddingOf(context);
              return Stack(
                // 子项几乎都是 Positioned：必须撑满整屏。否则面板收起（导航中）后，
                // 唯一的非定位子项（隐藏态的定位按钮）会把 Stack 压成 0×0，整页被裁成黑屏。
                fit: StackFit.expand,
                children: [
                  Positioned.fill(
                    key: const ValueKey('campus-map-canvas'),
                    child: _style.trim().isEmpty
                        ? (_loading
                              ? const MapLoadingView()
                              : _error != null
                              ? MapUnconfiguredView(
                                  wide: wide,
                                  title: _error!,
                                  message: '检查网络连接后，再试一次。',
                                  action: TextButton(
                                    onPressed: _loadCampus,
                                    child: const Text('重新加载'),
                                  ),
                                )
                              : MapUnconfiguredView(
                                  wide: wide,
                                  message: _campus.warning,
                                ))
                        : ValueListenableBuilder<double?>(
                            valueListenable: _userHeading,
                            builder: (context, heading, _) => ListenableBuilder(
                              listenable: _shuttle,
                              builder: (context, _) => CampusMapCanvas(
                                styleUrl: _style,
                                proxyOrigin: _proxyOrigin,
                                useNativeMap: widget.useNativeMap,
                                places: _campus.places,
                                shuttleVehicles: _shuttle.vehicles,
                                shuttleDirections: _shuttle.directions,
                                selectedPlace: _place,
                                floor: _floor,
                                selectedRoom: _room,
                                rooms: _floorData.rooms,
                                buildingGeoJson: _campus.buildingGeoJson,
                                featuresGeoJson: _campus.featuresGeoJson,
                                floorGeoJson: _floorData.geoJson,
                                ghostFloorsGeoJson: _ghostFloors,
                                streetCoverageGeoJson:
                                    _campus.streetCoverageGeoJson,
                                routeGeoJson: _route?.geoJson,
                                streetCoverage:
                                    _layer == CampusMapLayer.streetView,
                                mapLayer: _layer,
                                showRoute: _route != null,
                                routePassedGeoJson: _isNavigating
                                    ? _routePassed
                                    : null,
                                navigating: _following,
                                fitRoute: !_isNavigating || _overview,
                                navPoint: _navPoint,
                                navBearing: _isNavigating
                                    ? _navProgress?.bearing
                                    : null,
                                category: _category,
                                resetToken: _resetToken,
                                zoomDelta: _zoomDelta,
                                userPoint: _navPoint ?? _userPoint,
                                userHeading: _userPoint == null
                                    ? null
                                    : heading,
                                focusToken: _focusToken,
                                markerPlaces: _markerPlaces(),
                                viewportInsets: _isNavigating
                                    // 导航时把自己放在屏幕偏下处，多看前方的路（同百度）。
                                    ? EdgeInsets.only(
                                        top: _topInset + 140,
                                        bottom: _navInset,
                                      )
                                    : wide
                                    ? EdgeInsets.only(
                                        left: 352 + 32,
                                        top: _route == null ? 0 : _topInset,
                                      )
                                    : EdgeInsets.only(
                                        top: _route == null ? 0 : _topInset,
                                        bottom: _place == null
                                            ? 0
                                            : _sheetInset,
                                      ),
                                onPlaceSelected: _selectPlace,
                                onRoomSelected: (room) {
                                  _routeRevision++;
                                  setState(() {
                                    _room = room;
                                    _route = null;
                                    _routing = false;
                                  });
                                  _expandSheet(.43);
                                },
                                onStreetEntry: _openStreet,
                              ),
                            ),
                          ),
                  ),
                  if (_isNavigating)
                    Positioned.fill(
                      key: const ValueKey('campus-map-nav-drag'),
                      child: Listener(
                        behavior: HitTestBehavior.translucent,
                        onPointerDown: _onMapPointerDown,
                        onPointerMove: _onMapPointerMove,
                      ),
                    ),
                  // 路线态下左上角不再放返回按钮：它与起终点条位置重叠，
                  // 结束路线统一由起终点条上的入口负责。
                  if (_route == null)
                    Positioned(
                      key: const ValueKey('campus-map-back'),
                      top: safe.top + 16,
                      left: 16,
                      right: 80,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          MapSurface(
                            radius: 16,
                            child: MapIconButton(
                              icon: Icons.chevron_left_rounded,
                              label: _floor != null
                                  ? '退出室内'
                                  : _place != null
                                  ? '返回校园总览'
                                  : '返回应用',
                              onPressed: () {
                                if (_floor != null) {
                                  _leaveIndoor();
                                } else if (_place != null) {
                                  _clearSelection();
                                } else {
                                  Navigator.of(context).maybePop();
                                }
                              },
                            ),
                          ),
                          if (_place == null && _route == null) ...[
                            const SizedBox(width: 10),
                            Expanded(child: _topSearchBar()),
                          ],
                        ],
                      ),
                    ),
                  // 路线预览 / 导航时顶部卡片占满宽度，图层工具栏让位。
                  if (_route == null)
                    Positioned(
                      key: const ValueKey('campus-map-tools'),
                      top: safe.top + 16,
                      right: 16,
                      child: _tools(wide),
                    ),
                  if (_floor != null)
                    Positioned(
                      key: const ValueKey('campus-map-floors'),
                      right: 16,
                      top: safe.top + 120,
                      bottom:
                          (wide
                              ? 24.0
                              : _isNavigating
                              ? _navInset
                              : constraints.maxHeight * .43) +
                          16,
                      child: AnimatedBuilder(
                        animation: _sheet,
                        builder: (context, child) {
                          // 面板拉高时楼层用面板里的页签切换，侧边楼层条让位。
                          final hidden =
                              !wide && _sheet.isAttached && _sheet.size >= .2;
                          return IgnorePointer(
                            ignoring: hidden,
                            child: AnimatedOpacity(
                              opacity: hidden ? 0 : 1,
                              duration: const Duration(milliseconds: 150),
                              child: hidden ? const SizedBox.shrink() : child,
                            ),
                          );
                        },
                        child: LayoutBuilder(
                          builder: (context, band) => Align(
                            alignment: Alignment.center,
                            child: _floorSelector(band.maxHeight),
                          ),
                        ),
                      ),
                    ),
                  if (_layer == CampusMapLayer.streetView)
                    Positioned(
                      key: const ValueKey('campus-map-street-tip'),
                      top: safe.top + 94,
                      left: wide ? 392 : 16,
                      right: 80,
                      child: MapSurface(
                        radius: 14,
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          children: [
                            Icon(
                              Icons.streetview_rounded,
                              size: 19,
                              color: colors.blue,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _campus.streetCoverageGeoJson == null
                                    ? '街景暂未开放'
                                    : '点击蓝色覆盖点，进入街景',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: colors.secondary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (wide && !_isNavigating)
                    Positioned(
                      key: const ValueKey('campus-map-side-panel'),
                      left: 16,
                      top: safe.top + 100,
                      bottom: safe.bottom + 24,
                      width: 352,
                      child: MapSurface(
                        radius: 26,
                        child: CustomScrollView(
                          slivers: [
                            SliverPadding(
                              padding: const EdgeInsets.all(20),
                              sliver: SliverMainAxisGroup(
                                slivers: _panelSlivers(context),
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  else if (!_isNavigating)
                    DraggableScrollableSheet(
                      key: const ValueKey('campus-map-sheet'),
                      controller: _sheet,
                      initialChildSize: .33,
                      minChildSize: 0,
                      maxChildSize: _sheetMaxSize = _maxSheetSize(
                        constraints.maxHeight,
                        safe.bottom,
                      ),
                      snap: true,
                      snapSizes: [
                        for (final size in const [.33, .55, .88])
                          if (size <= _sheetMaxSize) size,
                      ],
                      builder: (context, controller) => Container(
                        decoration: BoxDecoration(
                          color: colors.surface,
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(28),
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: colors.shadow,
                              blurRadius: 14,
                              offset: const Offset(0, -3),
                            ),
                          ],
                        ),
                        child: ClipRRect(
                          borderRadius: const BorderRadius.vertical(
                            top: Radius.circular(28),
                          ),
                          child: Material(
                            color: colors.surface,
                            child: CustomScrollView(
                              controller: controller,
                              slivers: [
                                SliverPadding(
                                  padding: EdgeInsets.fromLTRB(
                                    20,
                                    0,
                                    20,
                                    safe.bottom +
                                        MediaQuery.viewInsetsOf(context)
                                            .bottom +
                                        24,
                                  ),
                                  sliver: SliverMainAxisGroup(
                                    slivers: [
                                      SliverToBoxAdapter(
                                        child: Center(
                                          child: Semantics(
                                            label: '展开地图面板',
                                            button: true,
                                            child: InkWell(
                                              onTap: () => _expandSheet(
                                                _sheet.size < .5 ? .88 : .33,
                                              ),
                                              child: SizedBox(
                                                width: 64,
                                                height: 28,
                                                child: Center(
                                                  child: Container(
                                                    width: 36,
                                                    height: 5,
                                                    decoration: BoxDecoration(
                                                      color: colors.handle,
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            4,
                                                          ),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                      if (_isHomePanel)
                                        SliverToBoxAdapter(
                                          child: _SizeReporter(
                                            onHeight: (height) {
                                              if ((height -
                                                          (_homeContentHeight ??
                                                              0))
                                                      .abs() <
                                                  1) {
                                                return;
                                              }
                                              setState(
                                                () =>
                                                    _homeContentHeight = height,
                                              );
                                            },
                                            child: _explorePanel(),
                                          ),
                                        )
                                      else
                                        ..._panelSlivers(context),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (wide)
                    Positioned(
                      key: const ValueKey('campus-map-locate'),
                      left: 384,
                      bottom: safe.bottom + 24,
                      // 导航中相机始终跟随自己，不需要定位按钮。
                      child: _isNavigating
                          ? const SizedBox.shrink()
                          : _locateButton(),
                    )
                  else
                    AnimatedBuilder(
                      key: const ValueKey('campus-map-locate'),
                      animation: _sheet,
                      builder: (context, _) {
                        // 导航中相机始终跟随自己，不需要定位按钮。
                        if (_isNavigating) return const _NoOverlay();
                        final size = _sheet.isAttached ? _sheet.size : .33;
                        if (size > .5) return const _NoOverlay();
                        return Positioned(
                          left: 16,
                          bottom:
                              safe.bottom +
                              12 +
                              (size < .02 ? 0 : size * constraints.maxHeight),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [_locateButton()],
                          ),
                        );
                      },
                    ),
                  // 顶部：预览时是起终点卡，导航时是转向指引条；高度回报给相机内缩。
                  if (_route != null && _navRoute != null)
                    Positioned(
                      key: const ValueKey('campus-map-route-top'),
                      top: safe.top + 12,
                      left: 16,
                      right: wide ? null : 16,
                      width: wide ? 420 : null,
                      child: _SizeReporter(
                        onHeight: (height) {
                          final inset = height + safe.top + 12;
                          if ((inset - _topInset).abs() < 1) return;
                          setState(() => _topInset = inset);
                        },
                        child: _isNavigating
                            ? CampusNavBanner(
                                progress:
                                    _navProgress ?? _navRoute!.progressAt(0),
                                arrived: _arrived,
                                rerouting: _rerouting,
                              )
                            : CampusRouteHeader(
                                originLabel: _routeOriginLabel,
                                destinationLabel:
                                    _room?.name ?? _place?.name ?? '目的地',
                                onBack: _endRoute,
                                onPickOrigin: () =>
                                    _showRoutePlanner(pickOrigin: true),
                              ),
                      ),
                    ),
                  // 右侧竖向进度条（仿百度）：已走过的比例。
                  if (_isNavigating)
                    Positioned(
                      key: const ValueKey('campus-map-nav-rail'),
                      right: 16,
                      top: _topInset + 24,
                      bottom: _navInset + 88,
                      child: CampusNavProgressRail(
                        fraction:
                            (_navProgress ?? _navRoute!.progressAt(0)).fraction,
                      ),
                    ),
                  // 左下：跟随时是「全览」，拖动或全览后是「继续导航」。
                  if (_isNavigating)
                    Positioned(
                      key: const ValueKey('campus-map-nav-camera'),
                      left: 16,
                      bottom: _navInset + 12,
                      child: _following
                          ? MapSurface(
                              radius: 16,
                              child: MapIconButton(
                                icon: Icons.zoom_out_map_rounded,
                                label: '全览路线',
                                onPressed: () =>
                                    setState(() => _overview = true),
                              ),
                            )
                          : MapAction(
                              icon: Icons.navigation_rounded,
                              label: '继续导航',
                              primary: true,
                              onPressed: _resumeFollow,
                            ),
                    ),
                  // 导航底部状态条：剩余距离 / 时间 / 到达时刻 + 退出。
                  if (_isNavigating)
                    Positioned(
                      key: const ValueKey('campus-map-nav-status'),
                      left: 16,
                      right: wide ? null : 16,
                      width: wide ? 420 : null,
                      bottom: safe.bottom + 16,
                      child: _SizeReporter(
                        onHeight: (height) {
                          final inset = height + safe.bottom + 16;
                          if ((inset - _navInset).abs() < 1) return;
                          setState(() => _navInset = inset);
                        },
                        child: CampusNavStatusBar(
                          progress: _navProgress ?? _navRoute!.progressAt(0),
                          destinationLabel:
                              _room?.name ?? _place?.name ?? '目的地',
                          arrived: _arrived,
                          simulating: _simulating,
                          onExit: _stopNavigation,
                          onFinish: _endRoute,
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
