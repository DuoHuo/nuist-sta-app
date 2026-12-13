import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../colors.dart';
import '../ui/app_bottom_sheet.dart';
import 'weather_alert_banner.dart';
import 'weather_controller.dart';
import 'weather_icons.dart';
import 'weather_models.dart';

/// 弹出统一天气半屏底部弹层。
///
/// - 顶部常驻展示全部生效预警（即使已在提示条关闭），支持点击展开全文；
/// - 中部展示 15 天横向日期选择（默认定位今天，从课表日期点击时直接定位到该日）；
/// - 下部展示所选日期的日出日落/风速/降水概率与 24 小时逐小时预报。
Future<void> showWeatherSheet(
  BuildContext context, {
  WeatherController? controller,
  String? initialDate,
}) {
  final c = controller ?? WeatherController.instance;
  return showAppModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    enablePredictiveBackScale: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _WeatherSheet(controller: c, initialDate: initialDate),
  );
}

class _WeatherSheet extends StatefulWidget {
  const _WeatherSheet({required this.controller, this.initialDate});

  final WeatherController controller;
  final String? initialDate;

  @override
  State<_WeatherSheet> createState() => _WeatherSheetState();
}

class _WeatherSheetState extends State<_WeatherSheet> {
  String? _selectedDate;
  final Set<String> _expandedAlertIds = <String>{};

  @override
  void initState() {
    super.initState();
    _selectedDate = _resolveInitialDate(widget.controller.data);
  }

  String? _resolveInitialDate(WeatherData? data) {
    if (data == null) return widget.initialDate;
    final requested = widget.initialDate;
    if (requested != null && data.daysByDate.containsKey(requested)) {
      return requested;
    }
    final todayKey = formatWeatherDateKey(widget.controller.now);
    if (data.daysByDate.containsKey(todayKey)) {
      return todayKey;
    }
    if (data.dailyForecastDays.isNotEmpty) {
      return data.dailyForecastDays.first.date;
    }
    if (data.days.isNotEmpty) {
      return data.days.first.date;
    }
    return null;
  }

  List<WeatherDay> _selectableDays(WeatherData data) {
    final days = [...data.dailyForecastDays];
    final requested = widget.initialDate;
    if (requested != null &&
        !days.any((d) => d.date == requested) &&
        data.daysByDate.containsKey(requested)) {
      days.add(data.daysByDate[requested]!);
    }
    return days;
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final media = MediaQuery.of(context);
    final maxHeight = math.min(media.size.height * 0.82, 660.0);

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final data = widget.controller.data;
        final selectableDays = data == null
            ? const <WeatherDay>[]
            : _selectableDays(data);
        final activeDate =
            (_selectedDate != null &&
                data != null &&
                data.daysByDate.containsKey(_selectedDate))
            ? _selectedDate
            : _resolveInitialDate(data);
        final selectedDay = (activeDate != null && data != null)
            ? data.daysByDate[activeDate]
            : null;
        final alerts = widget.controller.activeAlerts;
        final realtime = widget.controller.isRealtimeFresh
            ? data?.realtime
            : null;

        return Container(
          key: const Key('weather_sheet'),
          constraints: BoxConstraints(maxHeight: maxHeight),
          decoration: BoxDecoration(
            color: palette.pageBg,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 10, bottom: 4),
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: palette.divider,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 8, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _campusTitle(data?.campus),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: palette.titleText,
                                fontSize: 17,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            if (data?.updatedAtDateTime case final updated?)
                              Text(
                                '更新于 ${_formatMonthDayTime(updated)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: palette.hint,
                                  fontSize: 12,
                                ),
                              ),
                          ],
                        ),
                      ),
                      IconButton(
                        key: const Key('weather_sheet_close'),
                        tooltip: '关闭',
                        icon: Icon(Icons.close, color: palette.hint, size: 20),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: data == null
                      ? Padding(
                          padding: const EdgeInsets.fromLTRB(16, 20, 16, 32),
                          child: Text(
                            '暂无天气数据，请稍后下拉刷新',
                            style: TextStyle(color: palette.hint),
                          ),
                        )
                      : SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (alerts.isNotEmpty) ...[
                                _AlertsSection(
                                  alerts: alerts,
                                  expandedIds: _expandedAlertIds,
                                  onToggle: (id) {
                                    setState(() {
                                      if (!_expandedAlertIds.remove(id)) {
                                        _expandedAlertIds.add(id);
                                      }
                                    });
                                  },
                                ),
                                const SizedBox(height: 12),
                              ],
                              if (selectedDay != null || realtime != null) ...[
                                _SummaryCard(
                                  selectedDay: selectedDay,
                                  realtime: realtime,
                                  todayKey: formatWeatherDateKey(
                                    widget.controller.now,
                                  ),
                                ),
                                const SizedBox(height: 12),
                              ],
                              if (selectableDays.isNotEmpty) ...[
                                Text(
                                  '逐日预报',
                                  style: TextStyle(
                                    color: palette.labelText,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                _DailySelector(
                                  days: selectableDays,
                                  selectedDate: activeDate,
                                  todayKey: formatWeatherDateKey(
                                    widget.controller.now,
                                  ),
                                  onSelect: (date) =>
                                      setState(() => _selectedDate = date),
                                ),
                                const SizedBox(height: 12),
                              ],
                              if (selectedDay != null)
                                _SelectedDayDetail(
                                  day: selectedDay,
                                  now: widget.controller.now,
                                  todayKey: formatWeatherDateKey(
                                    widget.controller.now,
                                  ),
                                ),
                            ],
                          ),
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _AlertsSection extends StatelessWidget {
  const _AlertsSection({
    required this.alerts,
    required this.expandedIds,
    required this.onToggle,
  });

  final List<WeatherAlert> alerts;
  final Set<String> expandedIds;
  final ValueChanged<String> onToggle;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Column(
      key: const Key('weather_sheet_alerts'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < alerts.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          _AlertCard(
            alert: alerts[i],
            expanded: expandedIds.contains(alerts[i].id),
            palette: palette,
            onTap: () => onToggle(alerts[i].id),
          ),
        ],
      ],
    );
  }
}

class _AlertCard extends StatelessWidget {
  const _AlertCard({
    required this.alert,
    required this.expanded,
    required this.palette,
    required this.onTap,
  });

  final WeatherAlert alert;
  final bool expanded;
  final AppPalette palette;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tone = weatherAlertColor(palette, alert.level);
    final levelText = alert.level?.label ?? '气象预警';
    final published = alert.publishedAt;
    return Material(
      color: palette.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: tone.withValues(alpha: 0.35)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: ValueKey('weather_sheet_alert_${alert.id}'),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: tone.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      levelText,
                      style: TextStyle(
                        color: tone,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      alert.title.isNotEmpty ? alert.title : levelText,
                      maxLines: expanded ? 3 : 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: palette.titleText,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Icon(
                    expanded
                        ? Icons.keyboard_arrow_up_rounded
                        : Icons.keyboard_arrow_down_rounded,
                    size: 18,
                    color: palette.hint,
                  ),
                ],
              ),
              if (published != null) ...[
                const SizedBox(height: 4),
                Text(
                  '发布于 ${_formatMonthDayTime(published)}',
                  style: TextStyle(color: palette.hint, fontSize: 12),
                ),
              ],
              if (expanded && alert.description.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  alert.description,
                  style: TextStyle(
                    color: palette.labelText,
                    fontSize: 13,
                    height: 1.45,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.selectedDay,
    required this.realtime,
    required this.todayKey,
  });

  final WeatherDay? selectedDay;
  final WeatherRealtime? realtime;
  final String todayKey;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final day = selectedDay;
    final isToday = day == null || day.date == todayKey;
    final showRealtime = isToday && realtime != null;

    final skycon = showRealtime
        ? realtime!.skycon
        : (day?.skycon ?? realtime?.skycon ?? 'CLOUDY');
    final skyconText = weatherSkyconLabel(skycon);
    final rangeText = (day?.tempMin != null && day?.tempMax != null)
        ? '${day!.tempMin!.round()}° ~ ${day.tempMax!.round()}°'
        : null;
    final dayLabel = day == null
        ? '今天'
        : '${_dayLabel(day.date, day.parsedDate, todayKey)} · ${day.date}';

    final chips = showRealtime
        ? <String>[
            if (realtime!.apparentTemp != null)
              '体感 ${realtime!.apparentTemp!.round()}°',
            if (realtime!.humidityPercent != null)
              '湿度 ${realtime!.humidityPercent}%',
            if (realtime!.windSpeed != null)
              '${realtime!.windDirectionLabel ?? '风速'} ${realtime!.windSpeed!.round()} km/h',
            if (realtime!.aqi != null)
              '空气 ${realtime!.aqi} ${realtime!.aqiLabel ?? ''}'.trim(),
            if (day?.precipProb != null) '降水 ${day!.precipProb}%',
            if (day?.sunrise != null) '日出 ${day!.sunrise}',
            if (day?.sunset != null) '日落 ${day!.sunset}',
          ]
        : <String>[
            if (day?.precipProb != null) '降水 ${day!.precipProb}%',
            if (day?.windSpeed != null) '风速 ${day!.windSpeed!.round()} km/h',
            if (day?.sunrise != null) '日出 ${day!.sunrise}',
            if (day?.sunset != null) '日落 ${day!.sunset}',
          ];

    return Container(
      key: const Key('weather_sheet_summary_card'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              WeatherIcon(skycon: skycon, color: palette.accent, size: 32),
              const SizedBox(width: 12),
              if (showRealtime) ...[
                Text(
                  '${realtime!.temp.round()}°',
                  style: TextStyle(
                    color: palette.titleText,
                    fontSize: 30,
                    fontWeight: FontWeight.w600,
                    height: 1.05,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        skyconText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: palette.titleText,
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      Text(
                        rangeText != null ? '今天 $rangeText' : dayLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: palette.hint, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ] else ...[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        rangeText != null
                            ? '$skyconText  $rangeText'
                            : skyconText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: palette.titleText,
                          fontSize: 18,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        dayLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: palette.hint, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
          if (showRealtime && realtime!.keypoint.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              realtime!.keypoint,
              style: TextStyle(
                color: palette.labelText,
                fontSize: 13,
                height: 1.35,
              ),
            ),
          ],
          if (chips.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final label in chips)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: palette.pageBg,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      label,
                      style: TextStyle(color: palette.labelText, fontSize: 12),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// 计算横向逐日选择器的理论最大滚距（像素）。
double weatherDailyMaxScrollExtent({
  required int itemCount,
  required double viewportWidth,
  required double itemWidth,
  required double itemGap,
  required double paddingH,
}) {
  if (itemCount <= 0) return 0.0;
  final contentWidth =
      2 * paddingH + itemCount * itemWidth + (itemCount - 1) * itemGap;
  return math.max(0.0, contentWidth - viewportWidth);
}

/// 计算目标日期索引 [index] 对应的精确吸附滚距。
double weatherDailyTargetOffset({
  required int index,
  required int itemCount,
  required double maxScrollExtent,
}) {
  if (itemCount <= 1 || maxScrollExtent <= 0) return 0.0;
  final clamped = index.clamp(0, itemCount - 1);
  return (clamped / (itemCount - 1)) * maxScrollExtent;
}

/// 根据当前滚距 [offset] 计算当前聚焦的日期索引。
int weatherDailyFocusIndex({
  required double offset,
  required int itemCount,
  required double maxScrollExtent,
}) {
  if (itemCount <= 1 || maxScrollExtent <= 0) return 0;
  final p = offset.clamp(0.0, maxScrollExtent) / maxScrollExtent;
  return (p * (itemCount - 1)).round().clamp(0, itemCount - 1);
}

/// 计算竖形高亮焦点框在视口内的左侧坐标。
///
/// - 可滚动时（`itemCount > 1 && maxScrollExtent > 0`）：随滚动进度 `p` 从左端
///   `paddingH` 平滑移动到右端 `viewportWidth - paddingH - itemWidth`，
///   保证首尾日期都能精准落入焦点框且完整可见。
/// - 宽屏无需滚动时（`maxScrollExtent <= 0 || itemCount <= 1`）：直接对齐选中项。
double weatherDailyFrameLeft({
  required double offset,
  required int selectedIndex,
  required int itemCount,
  required double viewportWidth,
  required double itemWidth,
  required double itemGap,
  required double paddingH,
  required double maxScrollExtent,
}) {
  if (itemCount <= 1 || maxScrollExtent <= 0) {
    final safeIndex = itemCount <= 0
        ? 0
        : selectedIndex.clamp(0, itemCount - 1);
    return paddingH + safeIndex * (itemWidth + itemGap);
  }
  final p = offset.clamp(0.0, maxScrollExtent) / maxScrollExtent;
  final travel = math.max(0.0, viewportWidth - 2 * paddingH - itemWidth);
  return paddingH + p * travel;
}

class _WeatherDailySnapPhysics extends ScrollPhysics {
  const _WeatherDailySnapPhysics({required this.itemCount, super.parent});

  final int itemCount;

  @override
  _WeatherDailySnapPhysics applyTo(ScrollPhysics? ancestor) =>
      _WeatherDailySnapPhysics(
        itemCount: itemCount,
        parent: buildParent(ancestor),
      );

  double _targetPixels(
    ScrollMetrics position,
    Tolerance tolerance,
    double velocity,
  ) {
    final maxExtent = position.maxScrollExtent;
    if (itemCount <= 1 || maxExtent <= 0) return position.pixels;
    final step = maxExtent / (itemCount - 1);
    final projected = velocity.abs() > tolerance.velocity
        ? (position.pixels + velocity * 0.15).clamp(0.0, maxExtent)
        : position.pixels.clamp(0.0, maxExtent);
    var targetIndex = (projected / step).round().clamp(0, itemCount - 1);
    final currentIndex = (position.pixels / step).round().clamp(
      0,
      itemCount - 1,
    );
    if (targetIndex == currentIndex) {
      if (velocity > tolerance.velocity && currentIndex < itemCount - 1) {
        targetIndex = currentIndex + 1;
      } else if (velocity < -tolerance.velocity && currentIndex > 0) {
        targetIndex = currentIndex - 1;
      }
    }
    return weatherDailyTargetOffset(
      index: targetIndex,
      itemCount: itemCount,
      maxScrollExtent: maxExtent,
    );
  }

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    if ((velocity <= 0.0 && position.pixels <= position.minScrollExtent) ||
        (velocity >= 0.0 && position.pixels >= position.maxScrollExtent)) {
      return super.createBallisticSimulation(position, velocity);
    }
    final maxExtent = position.maxScrollExtent;
    if (itemCount <= 1 || maxExtent <= 0) {
      return super.createBallisticSimulation(position, velocity);
    }
    final tolerance = toleranceFor(position);
    final target = _targetPixels(position, tolerance, velocity);
    if ((target - position.pixels).abs() > tolerance.distance) {
      return ScrollSpringSimulation(
        spring,
        position.pixels,
        target,
        velocity,
        tolerance: tolerance,
      );
    }
    return null;
  }

  @override
  bool get allowImplicitScrolling => false;
}

class _DailySelector extends StatefulWidget {
  const _DailySelector({
    required this.days,
    required this.selectedDate,
    required this.todayKey,
    required this.onSelect,
  });

  final List<WeatherDay> days;
  final String? selectedDate;
  final String todayKey;
  final ValueChanged<String> onSelect;

  @override
  State<_DailySelector> createState() => _DailySelectorState();
}

class _DailySelectorState extends State<_DailySelector> {
  static const double _baseItemWidth = 68.0;
  static const double _itemGap = 8.0;
  static const double _paddingH = 4.0;

  late final ScrollController _scrollController = ScrollController();
  bool _didInitialAlign = false;
  bool _initialAlignScheduled = false;
  bool _isProgrammaticScroll = false;
  int _animGeneration = 0;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  int _selectedIndex() {
    if (widget.days.isEmpty) return 0;
    final idx = widget.days.indexWhere((d) => d.date == widget.selectedDate);
    return idx >= 0 ? idx : 0;
  }

  void _scheduleInitialAlign() {
    if (_didInitialAlign || _initialAlignScheduled) return;
    _initialAlignScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _initialAlignScheduled = false;
      if (!mounted || !_scrollController.hasClients) return;
      _didInitialAlign = true;
      final maxExtent = _scrollController.position.maxScrollExtent;
      if (maxExtent <= 0 || widget.days.length <= 1) return;
      final target = weatherDailyTargetOffset(
        index: _selectedIndex(),
        itemCount: widget.days.length,
        maxScrollExtent: maxExtent,
      );
      if ((_scrollController.offset - target).abs() > 0.5) {
        _isProgrammaticScroll = true;
        try {
          _scrollController.jumpTo(target);
        } finally {
          _isProgrammaticScroll = false;
        }
      }
    });
  }

  void _onScroll() {
    if (!_didInitialAlign ||
        _isProgrammaticScroll ||
        !_scrollController.hasClients) {
      return;
    }
    final maxExtent = _scrollController.position.maxScrollExtent;
    if (maxExtent <= 0 || widget.days.length <= 1) return;
    final focusIdx = weatherDailyFocusIndex(
      offset: _scrollController.offset,
      itemCount: widget.days.length,
      maxScrollExtent: maxExtent,
    );
    final focusedDate = widget.days[focusIdx].date;
    if (focusedDate != widget.selectedDate) {
      widget.onSelect(focusedDate);
    }
  }

  void _handleTapItem(int index) {
    final day = widget.days[index];
    if (day.date != widget.selectedDate) {
      widget.onSelect(day.date);
    }
    if (!_scrollController.hasClients || widget.days.length <= 1) return;
    final maxExtent = _scrollController.position.maxScrollExtent;
    if (maxExtent <= 0) return;
    final target = weatherDailyTargetOffset(
      index: index,
      itemCount: widget.days.length,
      maxScrollExtent: maxExtent,
    );
    if ((_scrollController.offset - target).abs() <= 0.5) return;
    final gen = ++_animGeneration;
    _isProgrammaticScroll = true;
    _scrollController
        .animateTo(
          target,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOutCubic,
        )
        .whenComplete(() {
          if (mounted && gen == _animGeneration) {
            _isProgrammaticScroll = false;
          }
        });
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final cardHeight = math.max(92.0, 92.0 * textScale.clamp(1.0, 1.45));
    final itemWidth = (_baseItemWidth * textScale.clamp(1.0, 1.35))
        .roundToDouble();
    final selectedIndex = _selectedIndex();

    _scheduleInitialAlign();

    return LayoutBuilder(
      builder: (context, constraints) {
        final viewportWidth = constraints.maxWidth;
        final computedMaxExtent = weatherDailyMaxScrollExtent(
          itemCount: widget.days.length,
          viewportWidth: viewportWidth,
          itemWidth: itemWidth,
          itemGap: _itemGap,
          paddingH: _paddingH,
        );
        final isScrollable = computedMaxExtent > 0 && widget.days.length > 1;

        final isDark = Theme.of(context).brightness == Brightness.dark;
        Widget buildFocusFrame(double left) => Container(
          key: const Key('weather_daily_focus_frame'),
          width: itemWidth,
          height: cardHeight - 8,
          decoration: BoxDecoration(
            color: palette.accent.withValues(alpha: isDark ? 0.12 : 0.08),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: palette.accent.withValues(alpha: isDark ? 0.34 : 0.28),
              width: 1.0,
            ),
          ),
        );

        return Container(
          height: cardHeight,
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: BorderRadius.circular(14),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              if (isScrollable)
                AnimatedBuilder(
                  animation: _scrollController,
                  builder: (context, _) {
                    final hasClients = _scrollController.hasClients;
                    final maxExtent = hasClients
                        ? _scrollController.position.maxScrollExtent
                        : computedMaxExtent;
                    final currentOffset = hasClients
                        ? _scrollController.offset
                        : weatherDailyTargetOffset(
                            index: selectedIndex,
                            itemCount: widget.days.length,
                            maxScrollExtent: maxExtent,
                          );
                    final left = weatherDailyFrameLeft(
                      offset: currentOffset,
                      selectedIndex: selectedIndex,
                      itemCount: widget.days.length,
                      viewportWidth: viewportWidth,
                      itemWidth: itemWidth,
                      itemGap: _itemGap,
                      paddingH: _paddingH,
                      maxScrollExtent: maxExtent,
                    );
                    return Positioned(
                      left: left,
                      top: 4,
                      child: IgnorePointer(child: buildFocusFrame(left)),
                    );
                  },
                )
              else
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  left: weatherDailyFrameLeft(
                    offset: 0,
                    selectedIndex: selectedIndex,
                    itemCount: widget.days.length,
                    viewportWidth: viewportWidth,
                    itemWidth: itemWidth,
                    itemGap: _itemGap,
                    paddingH: _paddingH,
                    maxScrollExtent: 0,
                  ),
                  top: 4,
                  child: IgnorePointer(child: buildFocusFrame(0)),
                ),
              NotificationListener<ScrollStartNotification>(
                onNotification: (notification) {
                  if (notification.dragDetails != null &&
                      _isProgrammaticScroll) {
                    _animGeneration++;
                    _isProgrammaticScroll = false;
                  }
                  return false;
                },
                child: SingleChildScrollView(
                  key: const Key('weather_sheet_daily_list'),
                  controller: _scrollController,
                  scrollDirection: Axis.horizontal,
                  physics: _WeatherDailySnapPhysics(
                    itemCount: widget.days.length,
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: _paddingH),
                  child: Row(
                    children: [
                      for (
                        var index = 0;
                        index < widget.days.length;
                        index++
                      ) ...[
                        if (index > 0) const SizedBox(width: _itemGap),
                        Builder(
                          builder: (context) {
                            final day = widget.days[index];
                            final selected = day.date == widget.selectedDate;
                            final isPast = isWeatherPastDay(
                              day.date,
                              widget.todayKey,
                            );
                            final parsed = day.parsedDate;
                            final weekdayLabel = _dayLabel(
                              day.date,
                              parsed,
                              widget.todayKey,
                            );
                            final dateLabel = parsed == null
                                ? day.date
                                : '${parsed.month}/${parsed.day}';
                            final rangeLabel =
                                (day.tempMin != null && day.tempMax != null)
                                ? '${day.tempMin!.round()}°/${day.tempMax!.round()}°'
                                : '--';
                            return SizedBox(
                              width: itemWidth,
                              height: cardHeight,
                              child: Material(
                                color: isPast
                                    ? palette.pageBg.withValues(alpha: 0.42)
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(12),
                                clipBehavior: Clip.antiAlias,
                                child: InkWell(
                                  key: ValueKey('weather_day_item_${day.date}'),
                                  onTap: () => _handleTapItem(index),
                                  child: Opacity(
                                    opacity: isPast
                                        ? (selected ? 0.72 : 0.48)
                                        : 1.0,
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                        vertical: 8,
                                      ),
                                      child: Column(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: [
                                          Text(
                                            weekdayLabel,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: selected
                                                  ? palette.accent
                                                  : palette.titleText,
                                              fontSize: 12,
                                              fontWeight: selected
                                                  ? FontWeight.w600
                                                  : FontWeight.w500,
                                            ),
                                          ),
                                          Text(
                                            dateLabel,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: palette.hint,
                                              fontSize: 11,
                                            ),
                                          ),
                                          WeatherIcon(
                                            skycon: day.skycon ?? 'CLOUDY',
                                            color: selected
                                                ? palette.accent
                                                : palette.labelText,
                                            size: 20,
                                          ),
                                          Text(
                                            rangeLabel,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: selected
                                                  ? palette.accent
                                                  : palette.titleText,
                                              fontSize: 12,
                                              fontWeight: FontWeight.w500,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 判断日期键 [dateKey] 是否早于今天 [todayKey]。
bool isWeatherPastDay(String dateKey, String todayKey) {
  final date = parseWeatherDateKey(dateKey);
  final today = parseWeatherDateKey(todayKey);
  if (date == null || today == null) return dateKey.compareTo(todayKey) < 0;
  return date.isBefore(today);
}

/// 判断某日期下的某小时 [hour] 是否早于当前时刻。
///
/// 早于今天的全部小时，以及今天早于 [nowHour] 的小时均视为已过去。
bool isWeatherPastHour({
  required String dateKey,
  required int hour,
  required String todayKey,
  required int nowHour,
}) {
  if (isWeatherPastDay(dateKey, todayKey)) return true;
  if (dateKey == todayKey) return hour < nowHour;
  return false;
}

/// 计算逐小时列表在选中 [day] 时应自动定位的滚距。
///
/// - 选中「今天」时，对齐到当前小时 [nowHour]（若缺该小时则取其后最近一项）；
/// - 选中其他日期时，自动回到列表起点 `0.0`；结果钳制在 `0..maxScrollExtent`。
double weatherHourlyInitialOffset({
  required WeatherDay day,
  required String todayKey,
  required int nowHour,
  required double itemWidth,
  required double itemGap,
  required double maxScrollExtent,
}) {
  if (day.hours.isEmpty || maxScrollExtent <= 0) return 0.0;
  if (day.date != todayKey) return 0.0;
  var targetIndex = day.hours.indexWhere((item) => item.h == nowHour);
  if (targetIndex < 0) {
    targetIndex = day.hours.indexWhere((item) => item.h > nowHour);
  }
  if (targetIndex < 0) {
    targetIndex = day.hours.length - 1;
  }
  return (targetIndex * (itemWidth + itemGap)).clamp(0.0, maxScrollExtent);
}

class _SelectedDayDetail extends StatefulWidget {
  const _SelectedDayDetail({
    required this.day,
    required this.now,
    required this.todayKey,
  });

  final WeatherDay day;
  final DateTime now;
  final String todayKey;

  @override
  State<_SelectedDayDetail> createState() => _SelectedDayDetailState();
}

class _SelectedDayDetailState extends State<_SelectedDayDetail> {
  static const double _baseHourWidth = 58.0;
  static const double _hourGap = 8.0;

  late final ScrollController _hourlyController = ScrollController();
  double _lastHourWidth = _baseHourWidth;

  @override
  void initState() {
    super.initState();
    _scheduleHourlyAlign();
  }

  @override
  void didUpdateWidget(covariant _SelectedDayDetail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.day.date != widget.day.date ||
        (oldWidget.day.hours.isEmpty && widget.day.hours.isNotEmpty)) {
      _scheduleHourlyAlign();
    }
  }

  @override
  void dispose() {
    _hourlyController.dispose();
    super.dispose();
  }

  void _scheduleHourlyAlign() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_hourlyController.hasClients) return;
      final maxExtent = _hourlyController.position.maxScrollExtent;
      final target = weatherHourlyInitialOffset(
        day: widget.day,
        todayKey: widget.todayKey,
        nowHour: widget.now.hour,
        itemWidth: _lastHourWidth,
        itemGap: _hourGap,
        maxScrollExtent: maxExtent,
      );
      if ((_hourlyController.offset - target).abs() > 0.5) {
        _hourlyController.jumpTo(target);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final hourCardHeight = math.max(86.0, 86.0 * textScale.clamp(1.0, 1.45));
    final hourWidth = (_baseHourWidth * textScale.clamp(1.0, 1.35))
        .roundToDouble();
    _lastHourWidth = hourWidth;

    final day = widget.day;
    final metaItems = <String>[
      if (day.skycon != null) weatherSkyconLabel(day.skycon),
      if (day.tempMin != null && day.tempMax != null)
        '${day.tempMin!.round()}° ~ ${day.tempMax!.round()}°',
      if (day.precipProb != null) '降水 ${day.precipProb}%',
      if (day.windSpeed != null) '风速 ${day.windSpeed!.round()} km/h',
      if (day.sunrise != null) '日出 ${day.sunrise}',
      if (day.sunset != null) '日落 ${day.sunset}',
    ];

    return Container(
      key: ValueKey('weather_day_detail_${day.date}'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${day.date} 逐小时预报',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: palette.titleText,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          if (metaItems.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final item in metaItems)
                  Text(
                    item,
                    style: TextStyle(color: palette.labelText, fontSize: 12),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 12),
          if (day.hours.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                '暂无逐小时预报',
                key: const Key('weather_hourly_empty'),
                style: TextStyle(color: palette.hint, fontSize: 13),
              ),
            )
          else
            SizedBox(
              height: hourCardHeight,
              child: ListView.separated(
                key: const Key('weather_hourly_list'),
                controller: _hourlyController,
                scrollDirection: Axis.horizontal,
                itemCount: day.hours.length,
                separatorBuilder: (_, _) => const SizedBox(width: _hourGap),
                itemBuilder: (context, index) {
                  final hour = day.hours[index];
                  final isPast = isWeatherPastHour(
                    dateKey: day.date,
                    hour: hour.h,
                    todayKey: widget.todayKey,
                    nowHour: widget.now.hour,
                  );
                  final isCurrent =
                      day.date == widget.todayKey && hour.h == widget.now.hour;
                  return Container(
                    key: ValueKey('weather_hour_item_${hour.h}'),
                    width: hourWidth,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: isCurrent
                          ? palette.accent.withValues(alpha: 0.14)
                          : isPast
                          ? palette.pageBg.withValues(alpha: 0.55)
                          : palette.pageBg,
                      borderRadius: BorderRadius.circular(10),
                      border: isCurrent
                          ? Border.all(color: palette.accent, width: 1.2)
                          : null,
                    ),
                    child: Opacity(
                      opacity: isPast ? 0.46 : 1.0,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            '${hour.h.toString().padLeft(2, '0')}:00',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: isCurrent ? palette.accent : palette.hint,
                              fontSize: 11,
                              fontWeight: isCurrent
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                          ),
                          WeatherIcon(
                            skycon: hour.skycon,
                            color: isCurrent
                                ? palette.accent
                                : palette.labelText,
                            size: 18,
                          ),
                          Text(
                            '${hour.temp.round()}°',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: isCurrent
                                  ? palette.accent
                                  : palette.titleText,
                              fontSize: 13,
                              fontWeight: isCurrent
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                            ),
                          ),
                          Text(
                            hour.prob != null && hour.prob! > 0
                                ? '${hour.prob}%'
                                : '',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: palette.accent,
                              fontSize: 10,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

String _dayLabel(String dateKey, DateTime? parsed, String todayKey) {
  if (dateKey == todayKey) return '今天';
  if (parsed == null) return dateKey;
  final today = parseWeatherDateKey(todayKey);
  if (today != null) {
    final diff = parsed.difference(today).inDays;
    if (diff == -1) return '昨天';
    if (diff == 1) return '明天';
  }
  const weekdays = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
  return weekdays[parsed.weekday - 1];
}

String _formatMonthDayTime(DateTime dt) =>
    '${dt.month}/${dt.day} '
    '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';

String _campusTitle(String? campus) {
  final trimmed = campus?.trim() ?? '';
  if (trimmed.isEmpty) return '校园天气';
  if (trimmed.toLowerCase() == 'nuist') return '南信大天气';
  return '$trimmed天气';
}
