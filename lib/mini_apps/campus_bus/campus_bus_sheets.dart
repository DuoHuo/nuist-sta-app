import 'package:flutter/material.dart';

import '../../core/colors.dart';
import '../../core/radii.dart';
import '../../core/ui/app_bottom_sheet.dart';
import 'campus_bus_fonts.dart';
import 'campus_bus_route_data.dart';
import 'campus_bus_tracker_models.dart';

const double _kSheetTopRadius = 20;
const double _kSheetMaxHeightRatio = 0.78;
const int _kVehicleTimelineLimit = 6;
const int _kStationArrivalLimit = 3;

/// 展示单辆小公交的实时详情底部弹层（车速、运行线路、内外环方向、预测到站时间）。
Future<void> showCampusBusVehicleSheet({
  required BuildContext context,
  required Listenable listenable,
  required TrackedCampusBus? Function() readVehicle,
  required String vehicleId,
}) {
  return _presentCampusBusSheet(
    context,
    (_) => _CampusBusVehicleSheet(
      listenable: listenable,
      readVehicle: readVehicle,
      vehicleId: vehicleId,
    ),
  );
}

/// 展示站点分方向到站预测底部弹层（内环蓝 / 外环黄最近班车 ETA）。
Future<void> showCampusBusStationSheet({
  required BuildContext context,
  required Listenable listenable,
  required CampusBusStationArrivalSummary Function() readSummary,
  ValueChanged<TrackedCampusBus>? onSelectVehicle,
}) {
  return _presentCampusBusSheet(
    context,
    (_) => _CampusBusStationSheet(
      listenable: listenable,
      readSummary: readSummary,
      onSelectVehicle: onSelectVehicle,
    ),
  );
}

/// 统一的小公交底部弹层弹出入口。
Future<void> _presentCampusBusSheet(
  BuildContext context,
  WidgetBuilder builder,
) {
  final palette = AppPalette.of(context);
  return showAppModalBottomSheet<void>(
    context: context,
    useRootNavigator: false,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: palette.surface,
    clipBehavior: Clip.antiAlias,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(_kSheetTopRadius),
      ),
    ),
    builder: builder,
  );
}

/// 在浅色底上压深高明度方向色（如外环黄），保证文字可读对比度。
Color _readableDirectionTextColor({
  required CampusBusLoopDirection direction,
  required AppPalette palette,
  required CampusBusMtrPalette mtr,
}) => mtr.directionInkFor(direction);

/// 在浅色底上适当压深语义色文本，兼顾深浅色主题对比度。
Color _readableSemanticTextColor({
  required Color base,
  required AppPalette palette,
}) {
  if (palette.isDark) return base;
  return Color.lerp(base, palette.titleText, 0.25)!;
}

/// 生成弹层内次级卡片背景色，明暗主题均保持层次感。
Color _cardBackgroundColor(AppPalette palette) => palette.pageBg;

// ==================== 车辆实时详情弹层 ====================

class _CampusBusVehicleSheet extends StatelessWidget {
  const _CampusBusVehicleSheet({
    required this.listenable,
    required this.readVehicle,
    required this.vehicleId,
  });

  final Listenable listenable;
  final TrackedCampusBus? Function() readVehicle;
  final String vehicleId;

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.sizeOf(context).height * _kSheetMaxHeightRatio;
    return ListenableBuilder(
      listenable: listenable,
      builder: (context, _) {
        final vehicle = readVehicle();
        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
              child: vehicle == null
                  ? _VehicleOfflineView(vehicleId: vehicleId)
                  : _VehicleOnlineView(vehicle: vehicle),
            ),
          ),
        );
      },
    );
  }
}

class _VehicleOfflineView extends StatelessWidget {
  const _VehicleOfflineView({required this.vehicleId});

  final String vehicleId;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final mtr = CampusBusMtrPalette.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            _DirectionRingBadge(
              color: mtr.unknownRing,
              haloColor: palette.surface,
              size: 20,
              strokeWidth: 4.5,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                vehicleId,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: CampusBusFonts.numeric(
                  color: palette.titleText,
                  fontSize: 22,
                ),
              ),
            ),
            const SizedBox(width: 8),
            _StatusPill(label: '已离线', color: palette.hint),
          ],
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          decoration: BoxDecoration(
            color: _cardBackgroundColor(palette),
            borderRadius: BorderRadius.circular(AppRadii.of(context).card),
            border: Border.all(color: palette.divider),
          ),
          child: Column(
            children: [
              Icon(
                Icons.directions_bus_outlined,
                size: 32,
                color: palette.hint,
              ),
              const SizedBox(height: 10),
              Text(
                '$vehicleId 已离线或离开校园环路',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: palette.titleText,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '车辆重新驶入校园环路后将自动恢复实时追踪',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12.5, color: palette.hint),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _VehicleOnlineView extends StatelessWidget {
  const _VehicleOnlineView({required this.vehicle});

  final TrackedCampusBus vehicle;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final cardRadius = BorderRadius.circular(AppRadii.of(context).card);
    final mtr = CampusBusMtrPalette.of(context);
    final ringColor = mtr.directionColorFor(vehicle.direction);
    final ringTextColor = _readableDirectionTextColor(
      direction: vehicle.direction,
      palette: palette,
      mtr: mtr,
    );
    final upcoming = vehicle.upcomingStations
        .take(_kVehicleTimelineLimit)
        .toList(growable: false);
    final nextEta = upcoming.isEmpty ? null : upcoming.first;
    final followingEtas = upcoming.length > 1
        ? upcoming.sublist(1)
        : const <CampusBusStationEta>[];

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 顶栏：方向圆环徽章 + 车号 + 行驶状态胶囊
        Row(
          children: [
            _DirectionRingBadge(
              color: ringColor,
              haloColor: palette.surface,
              size: 20,
              strokeWidth: 4.5,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                vehicle.id,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: CampusBusFonts.numeric(
                  color: palette.titleText,
                  fontSize: 22,
                ),
              ),
            ),
            const SizedBox(width: 8),
            _StatusPill(
              label: vehicle.isMoving ? '行驶中' : '停靠中',
              color: vehicle.isMoving ? palette.success : palette.warning,
              showDot: true,
            ),
          ],
        ),
        const SizedBox(height: 14),

        // 核心指标卡：当前速度 + 运行线路（两列等宽等高）
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: _VehicleSpeedCard(vehicle: vehicle)),
              const SizedBox(width: 10),
              Expanded(
                child: _VehicleLineCard(
                  vehicle: vehicle,
                  ringColor: ringColor,
                  ringTextColor: ringTextColor,
                ),
              ),
            ],
          ),
        ),

        // 线路辅助推断透明提示
        if (vehicle.lineKind != CampusBusLineKind.regular) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: palette.accent.withValues(
                alpha: palette.isDark ? 0.14 : 0.08,
              ),
              borderRadius: cardRadius,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Icon(
                    Icons.info_outline_rounded,
                    size: 14,
                    color: palette.accent,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '接口未区分班次，线路按时段与位置辅助推断',
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.35,
                      color: palette.labelText,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],

        const SizedBox(height: 10),

        // 当前区段条
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: _cardBackgroundColor(palette),
            borderRadius: cardRadius,
            border: Border.all(color: palette.divider),
          ),
          child: Row(
            children: [
              Icon(
                vehicle.isMoving
                    ? Icons.route_rounded
                    : Icons.location_on_outlined,
                size: 17,
                color: ringTextColor,
              ),
              const SizedBox(width: 8),
              Text(
                '当前区段',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: palette.hint,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  vehicle.currentSegmentLabel,
                  textAlign: TextAlign.end,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: palette.titleText,
                  ),
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 16),

        // 预测到站时间区标题
        Row(
          children: [
            Expanded(
              child: Text(
                '预测到站时间',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: palette.titleText,
                ),
              ),
            ),
            if (nextEta != null)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _DirectionRingBadge(
                    color: ringColor,
                    haloColor: palette.surface,
                    size: 10,
                    strokeWidth: 2.5,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    '${vehicle.direction.label} · ${vehicle.direction.hintFor(onPeakTrack: vehicle.isOnPeakTrack)}',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: ringTextColor,
                    ),
                  ),
                ],
              ),
          ],
        ),
        const SizedBox(height: 10),

        if (nextEta == null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
            decoration: BoxDecoration(
              color: _cardBackgroundColor(palette),
              borderRadius: cardRadius,
              border: Border.all(color: palette.divider),
            ),
            child: Row(
              children: [
                Icon(Icons.explore_outlined, size: 22, color: palette.hint),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '车辆起步后将自动计算预测到站时间',
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.4,
                      color: palette.labelText,
                    ),
                  ),
                ),
              ],
            ),
          )
        else ...[
          // 港铁报站风格「下一站」高亮卡
          _NextStationBanner(
            eta: nextEta,
            ringColor: ringColor,
            ringTextColor: ringTextColor,
          ),
          if (followingEtas.isNotEmpty) ...[
            const SizedBox(height: 12),
            _UpcomingStationsTimeline(
              etas: followingEtas,
              ringColor: ringColor,
            ),
          ],
        ],
      ],
    );
  }
}

class _VehicleSpeedCard extends StatelessWidget {
  const _VehicleSpeedCard({required this.vehicle});

  final TrackedCampusBus vehicle;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _cardBackgroundColor(palette),
        borderRadius: BorderRadius.circular(AppRadii.of(context).card),
        border: Border.all(color: palette.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            '当前速度',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
              color: palette.hint,
            ),
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Text(
                  vehicle.speedKmh.toStringAsFixed(1),
                  style: CampusBusFonts.numeric(
                    color: palette.titleText,
                    fontSize: 28,
                  ),
                ),
                const SizedBox(width: 4),
                Text(
                  'km/h',
                  style: CampusBusFonts.enStation(
                    color: palette.labelText,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          if (vehicle.speedEstimated) ...[
            const SizedBox(height: 4),
            Text('轨迹估算', style: TextStyle(fontSize: 11, color: palette.hint)),
          ],
        ],
      ),
    );
  }
}

class _VehicleLineCard extends StatelessWidget {
  const _VehicleLineCard({
    required this.vehicle,
    required this.ringColor,
    required this.ringTextColor,
  });

  final TrackedCampusBus vehicle;
  final Color ringColor;
  final Color ringTextColor;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _cardBackgroundColor(palette),
        borderRadius: BorderRadius.circular(AppRadii.of(context).card),
        border: Border.all(color: palette.divider),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            '运行线路',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
              color: palette.hint,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            vehicle.lineKind.zhName,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14.5,
              fontWeight: FontWeight.w700,
              height: 1.25,
              color: palette.titleText,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              _DirectionRingBadge(
                color: ringColor,
                haloColor: _cardBackgroundColor(palette),
                size: 10,
                strokeWidth: 2.5,
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  '${vehicle.direction.label}（${vehicle.direction.hintFor(onPeakTrack: vehicle.isOnPeakTrack)}）',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: ringTextColor,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _NextStationBanner extends StatelessWidget {
  const _NextStationBanner({
    required this.eta,
    required this.ringColor,
    required this.ringTextColor,
  });

  final CampusBusStationEta eta;
  final Color ringColor;
  final Color ringTextColor;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final mtr = CampusBusMtrPalette.of(context);
    final tintBg = ringColor.withValues(alpha: palette.isDark ? 0.14 : 0.08);
    final borderColor = ringColor.withValues(
      alpha: palette.isDark ? 0.36 : 0.28,
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Container(
        decoration: BoxDecoration(
          color: tintBg,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: borderColor),
        ),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(width: 5, color: ringColor),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 11, 14, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              eta.arriving
                                  ? '即将进站 · ARRIVING'
                                  : '下一站 · NEXT STATION',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: CampusBusFonts.badge(
                                color: ringTextColor,
                                fontSize: 10.5,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            eta.formatDistanceLabel(),
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                              color: palette.labelText,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  eta.station.zhName,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: CampusBusFonts.zhStation(
                                    color: mtr.mtrPrimaryText,
                                    fontSize: 17.5,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  eta.station.enName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: CampusBusFonts.enStation(
                                    color: mtr.mtrSecondaryText,
                                    fontSize: 11,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 110),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerRight,
                              child: Text(
                                eta.formatEtaLabel(),
                                style: TextStyle(
                                  fontSize: 16.5,
                                  fontWeight: FontWeight.w700,
                                  color: eta.arriving
                                      ? _readableSemanticTextColor(
                                          base: palette.success,
                                          palette: palette,
                                        )
                                      : ringTextColor,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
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

class _UpcomingStationsTimeline extends StatelessWidget {
  const _UpcomingStationsTimeline({
    required this.etas,
    required this.ringColor,
  });

  final List<CampusBusStationEta> etas;
  final Color ringColor;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final mtr = CampusBusMtrPalette.of(context);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: _cardBackgroundColor(palette),
        borderRadius: BorderRadius.circular(AppRadii.of(context).card),
        border: Border.all(color: palette.divider),
      ),
      child: Column(
        children: [
          for (var i = 0; i < etas.length; i++)
            _TimelineStationRow(
              eta: etas[i],
              ringColor: ringColor,
              mtr: mtr,
              palette: palette,
              isFirst: i == 0,
              isLast: i == etas.length - 1,
            ),
        ],
      ),
    );
  }
}

class _TimelineStationRow extends StatelessWidget {
  const _TimelineStationRow({
    required this.eta,
    required this.ringColor,
    required this.mtr,
    required this.palette,
    required this.isFirst,
    required this.isLast,
  });

  final CampusBusStationEta eta;
  final Color ringColor;
  final CampusBusMtrPalette mtr;
  final AppPalette palette;
  final bool isFirst;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    final stopsAway = eta.intermediateStops + 1;
    final stopsLabel = eta.arriving ? '进站中' : '距 $stopsAway 站';
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 22,
            child: Column(
              children: [
                Expanded(
                  child: Container(
                    width: 3,
                    color: isFirst
                        ? ringColor.withValues(alpha: 0.45)
                        : ringColor,
                  ),
                ),
                Container(
                  width: 11,
                  height: 11,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: palette.surface,
                    border: Border.all(color: ringColor, width: 2.5),
                  ),
                ),
                Expanded(
                  child: Container(width: 3, color: isLast ? null : ringColor),
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 9),
              decoration: BoxDecoration(
                border: isLast
                    ? null
                    : Border(bottom: BorderSide(color: palette.rowDivider)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          eta.station.zhName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: CampusBusFonts.zhStation(
                            color: mtr.mtrPrimaryText,
                            fontSize: 13.5,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          eta.station.enName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: CampusBusFonts.enStation(
                            color: mtr.mtrSecondaryText,
                            fontSize: 9.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        eta.formatEtaLabel(),
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: palette.titleText,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        stopsLabel,
                        style: TextStyle(fontSize: 11, color: palette.hint),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ==================== 站点分方向到站预测弹层 ====================

class _CampusBusStationSheet extends StatelessWidget {
  const _CampusBusStationSheet({
    required this.listenable,
    required this.readSummary,
    this.onSelectVehicle,
  });

  final Listenable listenable;
  final CampusBusStationArrivalSummary Function() readSummary;
  final ValueChanged<TrackedCampusBus>? onSelectVehicle;

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.sizeOf(context).height * _kSheetMaxHeightRatio;
    return ListenableBuilder(
      listenable: listenable,
      builder: (context, _) {
        final summary = readSummary();
        final palette = AppPalette.of(context);
        final mtr = CampusBusMtrPalette.of(context);
        final station = summary.station;

        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 港铁站牌风格顶栏
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              station.zhName,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: CampusBusFonts.zhHeading(
                                color: mtr.mtrPrimaryText,
                                fontSize: 20,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              station.enName,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: CampusBusFonts.enStation(
                                color: mtr.mtrSecondaryText,
                                fontSize: 11.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 148),
                        child: Wrap(
                          alignment: WrapAlignment.end,
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            if (station.isRegularStop)
                              _LineBadge(label: '普通环线', color: mtr.regularLine),
                            if (station.isPeakStop)
                              _LineBadge(label: '高峰线', color: mtr.peakLine),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // 港铁站牌双色细分割线
                  ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: SizedBox(
                      height: 3,
                      child: Row(
                        children: [
                          if (station.isRegularStop)
                            Expanded(child: Container(color: mtr.regularLine)),
                          if (station.isPeakStop)
                            Expanded(child: Container(color: mtr.peakLine)),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),

                  // 内环卡片
                  _DirectionArrivalCard(
                    direction: CampusBusLoopDirection.inner,
                    onPeakOnlyStation: !station.isRegularStop,
                    ringColor: mtr.innerRing,
                    nextStation: summary.nextInnerStation,
                    arrivals: summary.innerArrivals
                        .take(_kStationArrivalLimit)
                        .toList(growable: false),
                    emptyLabel: '暂无在线内环车辆',
                    onSelectVehicle: onSelectVehicle,
                  ),
                  const SizedBox(height: 12),

                  // 外环卡片
                  _DirectionArrivalCard(
                    direction: CampusBusLoopDirection.outer,
                    onPeakOnlyStation: !station.isRegularStop,
                    ringColor: mtr.outerRing,
                    nextStation: summary.nextOuterStation,
                    arrivals: summary.outerArrivals
                        .take(_kStationArrivalLimit)
                        .toList(growable: false),
                    emptyLabel: '暂无在线外环车辆',
                    onSelectVehicle: onSelectVehicle,
                  ),

                  if (onSelectVehicle != null &&
                      (summary.innerArrivals.isNotEmpty ||
                          summary.outerArrivals.isNotEmpty)) ...[
                    const SizedBox(height: 10),
                    Text(
                      '点击班车可查看实时车速与沿途到站预测',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 11.5, color: palette.hint),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _DirectionArrivalCard extends StatelessWidget {
  const _DirectionArrivalCard({
    required this.direction,
    required this.onPeakOnlyStation,
    required this.ringColor,
    required this.nextStation,
    required this.arrivals,
    required this.emptyLabel,
    this.onSelectVehicle,
  });

  final CampusBusLoopDirection direction;
  final bool onPeakOnlyStation;
  final Color ringColor;
  final CampusBusTopologyStation nextStation;
  final List<CampusBusStationArrivalItem> arrivals;
  final String emptyLabel;
  final ValueChanged<TrackedCampusBus>? onSelectVehicle;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final mtr = CampusBusMtrPalette.of(context);
    final ringTextColor = _readableDirectionTextColor(
      direction: direction,
      palette: palette,
      mtr: mtr,
    );

    return Container(
      decoration: BoxDecoration(
        color: _cardBackgroundColor(palette),
        borderRadius: BorderRadius.circular(AppRadii.of(context).card),
        border: Border.all(color: palette.divider),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 方向头栏
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            color: ringColor.withValues(alpha: palette.isDark ? 0.14 : 0.08),
            child: Row(
              children: [
                _DirectionRingBadge(
                  color: ringColor,
                  haloColor: palette.surface,
                  size: 16,
                  strokeWidth: 3.5,
                ),
                const SizedBox(width: 8),
                Text(
                  '${direction.label}（${direction.hintFor(onPeakTrack: onPeakOnlyStation)}）',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: ringTextColor,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '开往 ${nextStation.zhName}',
                    textAlign: TextAlign.end,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: palette.labelText,
                    ),
                  ),
                ),
              ],
            ),
          ),

          if (arrivals.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 18),
              child: Text(
                emptyLabel,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: palette.hint),
              ),
            )
          else
            for (var i = 0; i < arrivals.length; i++) ...[
              if (i > 0)
                Divider(
                  height: 1,
                  thickness: 1,
                  indent: 12,
                  endIndent: 12,
                  color: palette.rowDivider,
                ),
              _ArrivalVehicleRow(
                item: arrivals[i],
                ringColor: ringColor,
                ringTextColor: ringTextColor,
                onSelectVehicle: onSelectVehicle,
              ),
            ],
        ],
      ),
    );
  }
}

class _ArrivalVehicleRow extends StatelessWidget {
  const _ArrivalVehicleRow({
    required this.item,
    required this.ringColor,
    required this.ringTextColor,
    this.onSelectVehicle,
  });

  final CampusBusStationArrivalItem item;
  final Color ringColor;
  final Color ringTextColor;
  final ValueChanged<TrackedCampusBus>? onSelectVehicle;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final eta = item.eta;
    final statusText = eta.arriving
        ? '进站中'
        : '距 ${eta.intermediateStops + 1} 站';
    final etaColor = eta.arriving
        ? _readableSemanticTextColor(base: palette.success, palette: palette)
        : ringTextColor;

    final rowContent = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      child: Row(
        children: [
          _DirectionRingBadge(
            color: ringColor,
            haloColor: _cardBackgroundColor(palette),
            size: 12,
            strokeWidth: 3,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      item.shuttle.id,
                      style: CampusBusFonts.numeric(
                        color: palette.titleText,
                        fontSize: 14.5,
                      ),
                    ),
                    Text(
                      statusText,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: palette.labelText,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  item.shuttle.currentSegmentLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: palette.hint),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                eta.formatEtaLabel(),
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: etaColor,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                eta.formatDistanceLabel(),
                style: TextStyle(fontSize: 11, color: palette.hint),
              ),
            ],
          ),
          if (onSelectVehicle != null) ...[
            const SizedBox(width: 4),
            Icon(Icons.chevron_right_rounded, size: 18, color: palette.chevron),
          ],
        ],
      ),
    );

    if (onSelectVehicle == null) {
      return rowContent;
    }

    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: () {
          Navigator.of(context).pop();
          onSelectVehicle!(item.shuttle);
        },
        splashColor: ringColor.withValues(alpha: 0.12),
        highlightColor: ringColor.withValues(alpha: 0.06),
        child: rowContent,
      ),
    );
  }
}

// ==================== 共享小组件 ====================

/// 空心圆环方向徽章（内环蓝 / 外环黄 / 未知灰）。
class _DirectionRingBadge extends StatelessWidget {
  const _DirectionRingBadge({
    required this.color,
    required this.haloColor,
    required this.size,
    required this.strokeWidth,
  });

  final Color color;
  final Color haloColor;
  final double size;
  final double strokeWidth;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: haloColor,
        border: Border.all(color: color, width: strokeWidth),
      ),
    );
  }
}

/// 状态胶囊（行驶中 / 停靠中 / 已离线）。
class _StatusPill extends StatelessWidget {
  const _StatusPill({
    required this.label,
    required this.color,
    this.showDot = false,
  });

  final String label;
  final Color color;
  final bool showDot;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final textColor = _readableSemanticTextColor(base: color, palette: palette);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: palette.isDark ? 0.18 : 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showDot) ...[
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(shape: BoxShape.circle, color: color),
            ),
            const SizedBox(width: 5),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: textColor,
            ),
          ),
        ],
      ),
    );
  }
}

/// 港铁站牌风格线路胶囊（普通环线红 / 高峰线紫）。
class _LineBadge extends StatelessWidget {
  const _LineBadge({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final labelColor = palette.isDark ? palette.pageBg : palette.surface;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          height: 1.15,
          color: labelColor,
        ),
      ),
    );
  }
}
