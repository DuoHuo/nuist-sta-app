import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_snack_bar.dart';
import '../../core/colors.dart';
import 'campus_bus_api.dart';
import 'campus_bus_fonts.dart';
import 'campus_bus_controller.dart';
import 'campus_bus_route_data.dart';
import 'campus_bus_sheets.dart';
import 'campus_bus_topology_view.dart';
import 'campus_bus_tracker.dart';
import 'campus_bus_tracker_models.dart';

part 'windows/campus_bus_page.dart';

abstract class _BusInput extends StatefulWidget {
  const _BusInput({super.key, this.source, this.tracker, this.clock});

  final CampusBusSource? source;
  final CampusBusTracker? tracker;
  final DateTime Function()? clock;
}

/// 「小公交」小程序主页面。
///
/// 采用极简 Ink & Stone 视觉层次（映射 [AppPalette] 明暗双色）：
/// 无边框圆形顶栏按钮、极简文字筛选行、单层圆角纯色拓扑版面与原生底部弹层，
/// 并完整保留 Android 预测性返回手势交互。
class CampusBusPage extends _BusInput {
  const CampusBusPage({super.key, super.source, super.tracker, super.clock});

  @override
  State<CampusBusPage> createState() => _MobileBusState();
}

class _MobileBusState extends _BusState<CampusBusPage> {
  @override
  Widget _layout(Widget header, Widget filters, List<Widget> content) {
    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        10,
        16,
        20 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [header, const SizedBox(height: 6), filters, ...content],
    );
  }
}

abstract class _BusState<T extends _BusInput> extends State<T>
    with WidgetsBindingObserver {
  Widget _layout(Widget header, Widget filters, List<Widget> content);

  late final CampusBusController _controller;
  bool _routeActive = true;
  CampusBusTopologyOrientation _orientation =
      CampusBusTopologyOrientation.horizontal;

  @override
  void initState() {
    super.initState();
    CampusBusFonts.ensureLicensesRegistered();
    WidgetsBinding.instance.addObserver(this);
    _controller = CampusBusController(
      source: widget.source,
      tracker: widget.tracker,
      clock: widget.clock,
    )..onFirstFailure = _onFirstFailure;
    _syncLifecycle();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tickerActive = TickerMode.valuesOf(context).enabled;
    if (_routeActive != tickerActive) {
      _routeActive = tickerActive;
      _syncLifecycle();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _syncLifecycle();

  void _syncLifecycle() {
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    final foreground =
        lifecycle == null || lifecycle == AppLifecycleState.resumed;
    _controller.setActive(_routeActive && foreground);
  }

  void _onFirstFailure() {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      AppSnackBar(
        tone: AppSnackBarTone.warning,
        content: const Text('车辆位置暂时无法更新'),
      ),
    );
  }

  Future<void> _openVehicleSheet(TrackedCampusBus vehicle) async {
    _controller.selectVehicle(vehicle.id);
    try {
      await showCampusBusVehicleSheet(
        context: context,
        listenable: _controller,
        readVehicle: () => _controller.findTrackedVehicle(vehicle.id),
        vehicleId: vehicle.id,
      );
    } finally {
      if (mounted && _controller.selectedVehicleId == vehicle.id) {
        _controller.selectVehicle(null);
      }
    }
  }

  Future<void> _openStationSheet(CampusBusTopologyStation station) async {
    _controller.selectStation(station.id);
    TrackedCampusBus? switchToVehicle;
    try {
      await showCampusBusStationSheet(
        context: context,
        listenable: _controller,
        readSummary: () => _controller.stationSummary(station.id),
        onSelectVehicle: (vehicle) => switchToVehicle = vehicle,
      );
    } finally {
      if (mounted && _controller.selectedStationId == station.id) {
        _controller.selectStation(null);
      }
    }
    if (mounted && switchToVehicle != null) {
      unawaited(_openVehicleSheet(switchToVehicle!));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final mtr = CampusBusMtrPalette.of(context);

    return Scaffold(
      backgroundColor: palette.pageBg,
      body: SafeArea(
        bottom: false,
        child: ListenableBuilder(
          listenable: _controller,
          builder: (context, _) {
            final c = _controller;
            return _layout(
              _InkStoneHeader(
                controller: c,
                palette: palette,
                onBack: () => Navigator.of(context).maybePop(),
                onRefresh: () => unawaited(c.refreshNow()),
              ),
              _LineFilterRow(
                current: c.filter,
                orientation: _orientation,
                palette: palette,
                mtr: mtr,
                onChanged: c.setFilter,
                onToggleOrientation: () => setState(() {
                  _orientation =
                      _orientation == CampusBusTopologyOrientation.horizontal
                      ? CampusBusTopologyOrientation.vertical
                      : CampusBusTopologyOrientation.horizontal;
                }),
              ),
              [
                if (c.hasError) ...[
                  const SizedBox(height: 8),
                  _ErrorRetryBar(
                    hasLoaded: c.hasLoaded,
                    palette: palette,
                    onRetry: () => unawaited(c.refreshNow()),
                  ),
                ] else if (!c.hasLoaded) ...[
                  const SizedBox(height: 8),
                  _StatusNoticeBar(
                    dotColor: palette.accent,
                    message: '正在获取车辆位置…',
                    palette: palette,
                  ),
                ] else if (c.trackedVehicles.isEmpty) ...[
                  const SizedBox(height: 8),
                  _StatusNoticeBar(
                    dotColor: palette.warning,
                    message: c.onlineVehicleCount > 0
                        ? '校园环路当前暂无车辆进入'
                        : '暂无投入运行车辆',
                    palette: palette,
                  ),
                ],
                const SizedBox(height: 10),
                _TopologyPlate(
                  controller: c,
                  orientation: _orientation,
                  palette: palette,
                  mtr: mtr,
                  onVehicleTap: _openVehicleSheet,
                  onStationTap: _openStationSheet,
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _InkStoneHeader extends StatelessWidget {
  const _InkStoneHeader({
    required this.controller,
    required this.palette,
    required this.onBack,
    required this.onRefresh,
  });

  final CampusBusController controller;
  final AppPalette palette;
  final VoidCallback onBack;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        _CircularHeaderButton(
          palette: palette,
          tooltip: '返回',
          onPressed: onBack,
          child: Icon(
            Icons.arrow_back_rounded,
            size: 20,
            color: palette.titleText,
          ),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              '小公交',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.2,
                color: palette.titleText,
              ),
            ),
          ),
        ),
        _CircularHeaderButton(
          palette: palette,
          tooltip: '刷新车辆位置',
          onPressed: controller.isRefreshing ? null : onRefresh,
          child: controller.isRefreshing && controller.hasLoaded
              ? SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: palette.titleText,
                  ),
                )
              : Icon(Icons.refresh_rounded, size: 19, color: palette.titleText),
        ),
      ],
    );
  }
}

class _CircularHeaderButton extends StatelessWidget {
  const _CircularHeaderButton({
    required this.palette,
    required this.tooltip,
    required this.onPressed,
    required this.child,
  });

  final AppPalette palette;
  final String tooltip;
  final VoidCallback? onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 44,
      height: 44,
      child: Center(
        child: Material(
          color: palette.surface,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: IconButton(
            tooltip: tooltip,
            onPressed: onPressed,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 40, height: 40),
            icon: child,
          ),
        ),
      ),
    );
  }
}

class _LineFilterRow extends StatelessWidget {
  const _LineFilterRow({
    required this.current,
    required this.orientation,
    required this.palette,
    required this.mtr,
    required this.onChanged,
    required this.onToggleOrientation,
  });

  final CampusBusLineFilter current;
  final CampusBusTopologyOrientation orientation;
  final AppPalette palette;
  final CampusBusMtrPalette mtr;
  final ValueChanged<CampusBusLineFilter> onChanged;
  final VoidCallback onToggleOrientation;

  @override
  Widget build(BuildContext context) {
    final isHorizontal = orientation == CampusBusTopologyOrientation.horizontal;
    final nextLabel = isHorizontal ? '竖版' : '横版';
    return Row(
      children: [
        Expanded(
          child: Wrap(
            alignment: WrapAlignment.start,
            spacing: 12,
            runSpacing: 4,
            children: [
              for (final mode in CampusBusLineFilter.values)
                _FilterTabItem(
                  mode: mode,
                  selected: current == mode,
                  palette: palette,
                  mtr: mtr,
                  onTap: () => onChanged(mode),
                ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Semantics(
          button: true,
          label: '切换为$nextLabel线路图',
          child: Material(
            color: palette.surface,
            borderRadius: BorderRadius.circular(999),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: const ValueKey('campus-bus-orientation-toggle'),
              onTap: onToggleOrientation,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 34),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        isHorizontal
                            ? Icons.stay_current_portrait_rounded
                            : Icons.stay_current_landscape_rounded,
                        size: 14,
                        color: palette.labelText,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        nextLabel,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: palette.labelText,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _FilterTabItem extends StatelessWidget {
  const _FilterTabItem({
    required this.mode,
    required this.selected,
    required this.palette,
    required this.mtr,
    required this.onTap,
  });

  final CampusBusLineFilter mode;
  final bool selected;
  final AppPalette palette;
  final CampusBusMtrPalette mtr;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final dotColor = switch (mode) {
      CampusBusLineFilter.all => palette.titleText,
      CampusBusLineFilter.regular => mtr.regularLine,
      CampusBusLineFilter.peak => mtr.peakLine,
    };

    return Semantics(
      button: true,
      selected: selected,
      label: '筛选${mode.label}',
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 38),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 6.5,
                  height: 6.5,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: dotColor.withValues(alpha: selected ? 1.0 : 0.30),
                  ),
                ),
                const SizedBox(width: 6),
                Text(
                  mode.label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected ? palette.titleText : palette.hint,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StatusNoticeBar extends StatelessWidget {
  const _StatusNoticeBar({
    required this.dotColor,
    required this.message,
    required this.palette,
  });

  final Color dotColor;
  final String message;
  final AppPalette palette;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(fontSize: 12.5, color: palette.labelText),
            ),
          ),
        ],
      ),
    );
  }
}

class _ErrorRetryBar extends StatelessWidget {
  const _ErrorRetryBar({
    required this.hasLoaded,
    required this.palette,
    required this.onRetry,
  });

  final bool hasLoaded;
  final AppPalette palette;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final message = hasLoaded ? '位置更新中断，当前保留上次结果' : '车辆位置获取失败，请检查网络后重试';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              color: hasLoaded ? palette.warning : palette.danger,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(fontSize: 12.5, color: palette.labelText),
            ),
          ),
          TextButton(
            onPressed: onRetry,
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
              minimumSize: const Size(44, 32),
            ),
            child: const Text('重试'),
          ),
        ],
      ),
    );
  }
}

class _TopologyPlate extends StatelessWidget {
  const _TopologyPlate({
    required this.controller,
    required this.orientation,
    required this.palette,
    required this.mtr,
    required this.onVehicleTap,
    required this.onStationTap,
  });

  final CampusBusController controller;
  final CampusBusTopologyOrientation orientation;
  final AppPalette palette;
  final CampusBusMtrPalette mtr;
  final ValueChanged<TrackedCampusBus> onVehicleTap;
  final ValueChanged<CampusBusTopologyStation> onStationTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(24),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 12, 6, 8),
            child: CampusBusTopologyView(
              vehicles: controller.trackedVehicles,
              filter: controller.filter,
              orientation: orientation,
              selectedVehicleId: controller.selectedVehicleId,
              selectedStationId: controller.selectedStationId,
              onVehicleTap: onVehicleTap,
              onStationTap: onStationTap,
            ),
          ),
          Divider(height: 1, thickness: 1, color: palette.rowDivider),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
            child: Row(
              children: [
                _DirectionLegendBus(
                  color: mtr.innerRingInk,
                  label: '内环',
                  textColor: palette.labelText,
                ),
                const SizedBox(width: 14),
                _DirectionLegendBus(
                  color: mtr.outerRingInk,
                  label: '外环',
                  textColor: palette.labelText,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    '普通 14 站 · 高峰 11 站',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                    style: TextStyle(
                      fontSize: 11,
                      color: palette.hint,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DirectionLegendBus extends StatelessWidget {
  const _DirectionLegendBus({
    required this.color,
    required this.label,
    required this.textColor,
  });

  final Color color;
  final String label;
  final Color textColor;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 16,
          height: 11,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(3.5),
          ),
          child: Align(
            alignment: const Alignment(0.55, 0),
            child: Container(
              width: 3.5,
              height: 6.5,
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.48),
                borderRadius: BorderRadius.circular(1),
              ),
            ),
          ),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w500,
            color: textColor,
          ),
        ),
      ],
    );
  }
}
