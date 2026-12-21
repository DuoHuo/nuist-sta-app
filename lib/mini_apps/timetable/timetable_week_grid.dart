import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../../core/app_snack_bar.dart';
import '../../core/ui/app_bottom_sheet.dart';
import '../../core/ui/miuix_dialog.dart';
import '../../core/weather/weather_controller.dart';
import '../../core/weather/weather_icons.dart';
import '../../core/weather/weather_models.dart';
import '../../core/weather/weather_sheet.dart';
import 'timetable_date_edits.dart';
import 'timetable_day_swap_ui.dart';
import 'timetable_schedule_event.dart';
import 'timetable_schedule_event_detail_sheet.dart';
import 'timetable_schedule_event_layout.dart';
import 'timetable_controller.dart';
import 'timetable_models.dart';
import 'timetable_overrides.dart';
import 'timetable_theme.dart';
import 'timetable_course_cell.dart';
import 'timetable_schedule_event_cell.dart';

const _weekdayLabels = ['一', '二', '三', '四', '五', '六', '日'];

/// 面板「此更改应用范围？」的结果；null（点遮罩/下拉关闭）等同取消。
/// 拖动松手后的范围选择。第 1 条起面板只给「只改这一天」（[thisWeek]）/「所有周」
/// （[allWeeks]）；[fromThisWeek] 保留给旧调用方，面板不再提供。
enum DragScopeChoice { thisWeek, fromThisWeek, allWeeks, cancel }

/// 落点恰好在两列分界 / 两节中间时取哪一边。
enum DropTieBreak {
  /// 前一天（左边一列）/ 前一节。
  earlier,

  /// 后一天 / 后一节。
  later,
}

/// 落点平局规则（产品 10/18 定稿：取左边一列、前一节）。
const DropTieBreak kDropTieBreak = DropTieBreak.earlier;

/// 松手落点（纯函数，便于单测）。
///
/// [left]/[top] 为浮动格「格位」（含 [TimetableTheme.cellMargin] 外边距，宽 = [dayWidth]）
/// 的左上角，网格坐标（0 = 第一列左边 / 第 1 节上沿）。
/// - 星期：格子水平中心所在的可见列（[visibleDays] 只含显示的列，隐藏的周末永远落不到）；
/// - 起始节：离格子上沿最近的节次线（四舍五入）；
/// - 夹紧：列在 0..列数-1；起始节在 1..[lastPeriod]-[span]+1，整门课放得下；
/// - 恰好平局按 [tieBreak]。
({int column, int day, int startPeriod}) resolveDropSlot({
  required double left,
  required double top,
  required double dayWidth,
  required double periodHeight,
  required List<int> visibleDays,
  required int span,
  required int lastPeriod,
  DropTieBreak tieBreak = kDropTieBreak,
}) {
  assert(visibleDays.isNotEmpty);
  final earlier = tieBreak == DropTieBreak.earlier;
  var column = 0;
  if (dayWidth > 0) {
    final x = (left + dayWidth / 2) / dayWidth;
    final f = x.floorToDouble();
    column = (x == f && earlier) ? f.toInt() - 1 : f.toInt();
  }
  column = column.clamp(0, visibleDays.length - 1);
  var line = 0;
  if (periodHeight > 0) {
    final y = top / periodHeight;
    final f = y.floorToDouble();
    final frac = y - f;
    line = frac > 0.5 || (frac == 0.5 && !earlier) ? f.toInt() + 1 : f.toInt();
  }
  final maxStart = math.max(1, lastPeriod - span + 1);
  final start = (line + 1).clamp(1, maxStart);
  return (column: column, day: visibleDays[column], startPeriod: start);
}

/// 单周：表头 + 节次列 + 课程网格。
///
/// 长按拖动调课（spec §13.2）：按住约 0.8 秒且手指开始移动后格子才拖起来；
/// 格子按像素连续跟手（保持抓取点，带阴影、不缩放），原位置空出；限制在网格内，
/// 不翻周，拖出网格不取消；拖动中不画落点框、不提示撞课。松手按 [resolveDropSlot]
/// 就近落位并用约 150ms 滑进格位：落回原位什么都不做（滑回原位），否则弹范围面板；
/// 取消（含点遮罩/下拉）时滑回原位。
/// 震动（§13.14，只用系统 HapticFeedback，不加权限）：拖起 mediumImpact，
/// 落进新格 lightImpact；换格、落回原位、取消都不震。
class WeekGrid extends StatefulWidget {
  const WeekGrid({
    super.key,
    required this.week,
    required this.controller,
    this.onCourseTap,
    this.onEventTap,
    this.focusedEvent,
    this.revealFocusedEvent = true,
    this.onFocusedEventRevealed,
    this.enableDrag = true,
    this.previewMode = false,
    this.settingsOverride,
    this.weatherController,
    this.sharedScrollOffset,
  });

  final int week;
  final TimetableController controller;
  final void Function(GridCell cell)? onCourseTap;

  /// 点日程格（考试 / 其他，§14.2）；为空时打开日程详情弹层。
  final void Function(ScheduleEvent event)? onEventTap;

  /// 从考试安排进入时临时展示并强调的日程，不改动显示设置。
  final ScheduleEvent? focusedEvent;

  /// 是否执行本次自动定位；翻离目标周再回来时不重复滚动或弹详情。
  final bool revealFocusedEvent;

  /// 自动定位开始后通知页面消费本次请求。
  final VoidCallback? onFocusedEventRevealed;

  /// 是否允许长按拖动调课。
  final bool enableDrag;

  /// 外观页缩略预览：禁点击/长按/拖动，只随设置即时重绘。
  final bool previewMode;

  /// 局部预览覆盖设置（滑杆拖动过程中避免落盘，只重绘预览）。
  final TimetableSettings? settingsOverride;

  /// 测试可注入天气控制器；为空时使用 [WeatherController.instance]。
  final WeatherController? weatherController;

  /// 跨周垂直滚动偏移共享器；非预览态下由主页透传，翻周时保持同一节次位置。
  final ValueNotifier<double>? sharedScrollOffset;

  /// 仅测试用：累计触发整周行高重新测量的次数。
  @visibleForTesting
  static int get debugPeriodHeightMeasureCount =>
      _WeekGridState._periodHeightMeasureCount;

  /// 仅测试用：累计命中跨周行高 LRU 缓存的次数。
  @visibleForTesting
  static int get debugPeriodHeightCacheHitCount =>
      _WeekGridState._periodHeightCacheHitCount;

  /// 仅测试用：当前跨周行高 LRU 缓存条目数。
  @visibleForTesting
  static int get debugPeriodHeightCacheLength =>
      _WeekGridState._periodHeightCache.length;

  /// 仅测试用：清空跨周行高 LRU 缓存并重置统计计数。
  @visibleForTesting
  static void debugResetPeriodHeightCache() {
    _WeekGridState._periodHeightCache.clear();
    _WeekGridState._periodHeightMeasureCount = 0;
    _WeekGridState._periodHeightCacheHitCount = 0;
  }

  @override
  State<WeekGrid> createState() => _WeekGridState();
}

/// 拖动中的状态。
class _DragState {
  _DragState({
    required this.cell,
    required this.slotIndex,
    required this.originColumn,
  });

  final GridCell cell;
  final int slotIndex;

  /// 原位置所在列（visibleDays 中的下标）。
  final int originColumn;

  /// 手指开始移动后才为 true（按住不动没有任何反馈）。
  bool moving = false;

  /// 手指相对按下点的位移（格子 = 原位置 + 位移，抓取点不跳）。
  Offset offset = Offset.zero;

  /// 拖动期间边缘自动滚动累计的垂直位移补偿。
  double scrollCompensationY = 0;

  /// 最近一次手指全局坐标（供边缘自动滚动热区判断）。
  Offset? lastGlobalPosition;

  /// 松手后格子滑向的左上角（网格坐标）；null = 仍在跟手。
  Offset? settleTo;

  /// 松手后（滑动、等待面板/写入期间）为 true：拖动手势已结束。
  bool resolving = false;
}

class _WeekGridState extends State<WeekGrid>
    with SingleTickerProviderStateMixin {
  _DragState? _drag;
  final _dragUpdates = ValueNotifier<int>(0);
  late final ScrollController _scrollController;
  final _scrollViewportKey = GlobalKey();
  bool _syncingSharedOffset = false;
  bool _userVerticalScrolling = false;
  Ticker? _autoScrollTicker;
  Duration? _lastAutoScrollElapsed;

  /// 拖动至视口上下边缘触发自动滚动的热区高度（dp）。
  static const double _autoScrollEdgeExtent = 56.0;

  /// 边缘自动滚动速度区间（lp/s）。
  static const double _autoScrollMinSpeed = 160.0;
  static const double _autoScrollMaxSpeed = 520.0;

  /// 松手后格子滑进落点 / 滑回原位的时长。
  static const Duration _settleDuration = Duration(milliseconds: 150);

  /// 浮动格阴影（约 Material elevation 6）。
  static final List<BoxShadow> _dragShadow = kElevationToShadow[6]!;

  // 跨周复用整周行高测量（有界 LRU，字体变化时清空），左右翻周滑回已访问周次免重测。
  static const int _periodHeightCacheCapacity = 32;
  static final _periodHeightCache = <Object, double>{};
  static bool _periodHeightFontListenerStarted = false;
  static int _periodHeightMeasureCount = 0;
  static int _periodHeightCacheHitCount = 0;

  TimetableController get controller => widget.controller;
  int get week => widget.week;

  // 最近一次布局的几何参数（拖动吸附用）。
  List<int> _days = const [];
  double _dayW = 0;
  double _periodH = 0;
  double _fontReferenceWidth = 0;
  int _nodes = 0;

  ScheduleEvent? get _focusedEvent {
    final target = widget.focusedEvent;
    if (target == null || widget.previewMode) return null;
    final event = controller.scheduleEvents
        .where((e) => e.id == target.id)
        .firstOrNull;
    return event != null && controller.actualDisplayWeek(event.date) == week
        ? event
        : null;
  }

  @override
  void initState() {
    super.initState();
    final initialOffset = widget.previewMode
        ? 0.0
        : math.max(0.0, widget.sharedScrollOffset?.value ?? 0.0);
    _scrollController = ScrollController(initialScrollOffset: initialOffset);
    if (!widget.previewMode) {
      widget.sharedScrollOffset?.addListener(_onSharedScrollOffsetChanged);
    }
    PaintingBinding.instance.systemFonts.addListener(_onFontsChanged);
    _revealUnplacedEvent();
  }

  void _onFontsChanged() {
    _periodHeightCache.clear();
    if (mounted) setState(() {});
  }

  void _onSharedScrollOffsetChanged() {
    if (widget.previewMode ||
        _syncingSharedOffset ||
        _userVerticalScrolling ||
        _drag != null) {
      return;
    }
    final shared = widget.sharedScrollOffset;
    if (shared == null || !_scrollController.hasClients) return;
    final pos = _scrollController.position;
    final target = shared.value.clamp(pos.minScrollExtent, pos.maxScrollExtent);
    if ((pos.pixels - target).abs() > 0.5) {
      _syncingSharedOffset = true;
      try {
        _scrollController.jumpTo(target);
      } finally {
        _syncingSharedOffset = false;
      }
    }
  }

  void _publishSharedScrollOffset(double pixels) {
    if (widget.previewMode) return;
    final shared = widget.sharedScrollOffset;
    if (shared == null) return;
    final next = math.max(0.0, pixels);
    if ((shared.value - next).abs() > 0.5) {
      _syncingSharedOffset = true;
      try {
        shared.value = next;
      } finally {
        _syncingSharedOffset = false;
      }
    }
  }

  bool _handleVerticalScroll(ScrollNotification notification) {
    if (widget.previewMode ||
        notification.depth != 0 ||
        notification.metrics.axis != Axis.vertical) {
      return false;
    }
    if (notification is ScrollStartNotification) {
      _userVerticalScrolling = true;
    } else if (notification is ScrollEndNotification) {
      _userVerticalScrolling = false;
      if (!_syncingSharedOffset) {
        _publishSharedScrollOffset(notification.metrics.pixels);
      }
    }
    return false;
  }

  @override
  void didUpdateWidget(covariant WeekGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sharedScrollOffset != widget.sharedScrollOffset ||
        oldWidget.previewMode != widget.previewMode) {
      if (!oldWidget.previewMode) {
        oldWidget.sharedScrollOffset?.removeListener(
          _onSharedScrollOffsetChanged,
        );
      }
      if (!widget.previewMode) {
        widget.sharedScrollOffset?.addListener(_onSharedScrollOffsetChanged);
        _onSharedScrollOffsetChanged();
      }
    }
    if (oldWidget.focusedEvent != widget.focusedEvent) {
      _revealUnplacedEvent();
    }
  }

  @override
  void dispose() {
    _stopAutoScroll();
    _autoScrollTicker?.dispose();
    if (!widget.previewMode) {
      widget.sharedScrollOffset?.removeListener(_onSharedScrollOffsetChanged);
    }
    _scrollController.dispose();
    PaintingBinding.instance.systemFonts.removeListener(_onFontsChanged);
    _dragUpdates.dispose();
    super.dispose();
  }

  void _revealUnplacedEvent() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.revealFocusedEvent) return;
      final event = _focusedEvent;
      if (event != null &&
          scheduleNodeRange(controller.periods, event.start, event.end) ==
              null) {
        widget.onFocusedEventRevealed?.call();
        _openEvent(context, event);
      }
    });
  }

  List<ScheduleGridItem> _scheduleItemsForDay(int day) {
    final items = scheduleItemsForColumn(controller, week, day);
    final event = _focusedEvent;
    if (event != null &&
        event.date.weekday == day &&
        !items.any((item) => item.event.id == event.id)) {
      final range = scheduleNodeRange(
        controller.periods,
        event.start,
        event.end,
      );
      final units = scheduleTimeUnitRange(
        controller.periods,
        event.start,
        event.end,
      );
      if (range != null && units != null) {
        items.add(
          ScheduleGridItem(
            event: event,
            startNode: range.startNode,
            endNode: range.endNode,
            startUnit: units.startUnit,
            endUnit: units.endUnit,
          ),
        );
      }
    }
    return items;
  }

  @override
  Widget build(BuildContext context) {
    final settings = widget.settingsOverride ?? controller.settings;
    final colors = TimetableTheme.colorsOf(context);
    final effectivePalette = controller.paletteForScheme(
      settings.paletteScheme,
    );
    final bgSpec =
        (widget.settingsOverride == null
            ? TimetableBackgroundScope.maybeOf(context)
            : null) ??
        TimetableTheme.resolveBackground(
          brightness: colors.brightness,
          settings: settings,
          palette: effectivePalette,
        );
    final nodes = settings.nodesPerDay.clamp(1, TimetableTheme.maxNodesPerDay);
    final basePeriodH = settings.periodHeight.clamp(
      TimetableTheme.periodHeightMin,
      TimetableTheme.periodHeightMax,
    );
    final radius = settings.cellRadius;
    // 列顺序（含「每周第一天」与周末自动显示）由数据层给出；周次仍按周一开头。
    // 周末列：当周周六/周日有可见日程时也自动显示（§14.2，同「有课自动显示」）。
    final days = [...visibleDaysWithEvents(controller, week)];
    final focusedEvent = _focusedEvent;
    if (focusedEvent != null && !days.contains(focusedEvent.date.weekday)) {
      days.add(focusedEvent.date.weekday);
      days.sort(
        (a, b) => settings.weekStartsSunday
            ? (a % 7).compareTo(b % 7)
            : a.compareTo(b),
      );
    }
    final today = controller.now;
    final todayDate = DateTime(today.year, today.month, today.day);
    // item 7：第 N 节下方的「其他」行，只放本周的无节次教务课。
    final others = otherCoursesForWeek(controller, week);

    return LayoutBuilder(
      builder: (context, constraints) {
        final periodW = TimetableTheme.periodColumnWidth;
        final dayW = (constraints.maxWidth - periodW) / days.length;
        final dpr = MediaQuery.devicePixelRatioOf(context);
        // 格宽单独向上对齐像素，左右位置仍独立对齐；多出的不足一个像素
        // 使用格外边距，避免某一列少一个像素就把整列字号缩小一级。
        final rawCellWidth = dayW - TimetableTheme.cellMargin * 2;
        _fontReferenceWidth = dpr.isFinite && dpr > 0
            ? (rawCellWidth * dpr).ceilToDouble() / dpr
            : rawCellWidth;
        // 单次 build 预先按列分组一次，行高测量与网格绘制共用，避免重复分组。
        final dayBlocks = [for (final day in days) _blocksForDay(day, nodes)];
        // 用户行高作为下限；整周共用内容所需的行高，保持节次与拖动坐标对齐。
        // 长按开始到调课结束期间冻结，防止组内主课程切换时格子在手指下跳动。
        final periodH = _drag != null && _periodH > 0
            ? _periodH
            : _preferredPeriodHeight(
                context,
                days: days,
                dayBlocks: dayBlocks,
                dayW: dayW,
                basePeriodH: basePeriodH,
                radius: radius,
                nodes: nodes,
                dpr: dpr,
              );
        final gridH = periodH * nodes;
        _days = days;
        _dayW = dayW;
        _periodH = periodH;
        _nodes = nodes;

        final weather = widget.weatherController ?? WeatherController.instance;

        return TimetableBackgroundScope(
          spec: bgSpec,
          child: Column(
            children: [
              SizedBox(
                height: TimetableTheme.weekHeaderHeight,
                child: ListenableBuilder(
                  listenable: weather,
                  builder: (context, _) => Row(
                    children: [
                      SizedBox(
                        width: periodW,
                        child: Center(
                          child: Text(
                            '${controller.monthLabelOf(week, firstVisibleDay: days.first)}月',
                            style: TimetableTheme.microStyle(
                              color: bgSpec.useWakeupStyle
                                  ? bgSpec.titleText
                                  : bgSpec.hint,
                            ),
                          ),
                        ),
                      ),
                      for (var i = 0; i < days.length; i++)
                        Builder(
                          builder: (context) {
                            final date = controller.dateOfColumn(week, days[i]);
                            // EV-2：与任何节次都不重叠的日程不进网格，在日期下画圆点，
                            // 点表头列出。
                            final unplaced = scheduleUnplacedForColumn(
                              controller,
                              week,
                              days[i],
                            );
                            final focusHeader =
                                focusedEvent != null &&
                                focusedEvent.date.weekday == days[i] &&
                                scheduleNodeRange(
                                      controller.periods,
                                      focusedEvent.start,
                                      focusedEvent.end,
                                    ) ==
                                    null;
                            if (focusHeader &&
                                !unplaced.any((e) => e.id == focusedEvent.id)) {
                              unplaced.add(focusedEvent);
                            }
                            final weatherDay = settings.showWeather
                                ? weather.dailyForecastFor(date)
                                : null;
                            final isPastDay = date.isBefore(todayDate);
                            Widget header = _DayHeader(
                              label: _weekdayLabels[days[i] - 1],
                              day: date.day,
                              isToday:
                                  date.year == todayDate.year &&
                                  date.month == todayDate.month &&
                                  date.day == todayDate.day,
                              isPast: isPastDay,
                              headerTextSize: settings.headerTextSize,
                              dotColor: unplaced.isEmpty
                                  ? null
                                  : scheduleUnplacedDotColor(
                                      controller,
                                      unplaced,
                                    ),
                              swapped: controller.isSwappedDate(date),
                              weatherSkycon: weatherDay?.skycon,
                              weatherIconWeight: settings.weatherIconWeight,
                            );
                            if (!widget.previewMode && unplaced.isNotEmpty) {
                              final baseLabel = scheduleUnplacedSemantics(
                                days[i],
                                unplaced.length,
                              );
                              header = Semantics(
                                button: true,
                                excludeSemantics: true,
                                label: weatherDay == null
                                    ? baseLabel
                                    : '$baseLabel，'
                                          '${weatherSkyconLabel(weatherDay.skycon)}',
                                child: GestureDetector(
                                  key: ValueKey(
                                    'day_header_unplaced_${days[i]}',
                                  ),
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () => _showUnplacedSheet(
                                    context,
                                    days[i],
                                    unplaced,
                                    weatherDay: weatherDay,
                                    weather: weather,
                                  ),
                                  child: header,
                                ),
                              );
                            } else if (!widget.previewMode &&
                                weatherDay != null) {
                              header = Semantics(
                                button: true,
                                excludeSemantics: true,
                                label:
                                    '${date.month}月${date.day}日，'
                                    '${weatherSkyconLabel(weatherDay.skycon)}，'
                                    '点击查看天气预报',
                                child: GestureDetector(
                                  key: ValueKey(
                                    'day_header_weather_${days[i]}',
                                  ),
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () => showWeatherSheet(
                                    context,
                                    controller: weather,
                                    initialDate: weatherDay.date,
                                  ),
                                  child: header,
                                ),
                              );
                            }
                            // 第 8 条：长按表头整天调课 / 撤销调课。
                            if (!widget.previewMode) {
                              header = GestureDetector(
                                key: ValueKey('day_header_${days[i]}'),
                                behavior: HitTestBehavior.opaque,
                                onLongPress: () =>
                                    showDaySwapSheet(context, controller, date),
                                child: header,
                              );
                            } else {
                              header = KeyedSubtree(
                                key: ValueKey('day_header_${days[i]}'),
                                child: header,
                              );
                            }
                            return SizedBox(
                              width: dayW,
                              child: focusHeader
                                  ? _FocusedScheduleTarget(
                                      eventId: focusedEvent.id,
                                      reveal: widget.revealFocusedEvent,
                                      onRevealed: widget.onFocusedEventRevealed,
                                      radius: TimetableTheme.todayHeaderRadius,
                                      scrollIntoView: false,
                                      child: header,
                                    )
                                  : header,
                            );
                          },
                        ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: NotificationListener<ScrollNotification>(
                  onNotification: _handleVerticalScroll,
                  child: SingleChildScrollView(
                    key: _scrollViewportKey,
                    controller: _scrollController,
                    primary: false,
                    // 网格画到导航栏下方，末尾留出导航栏高度让最后一节可完整滚出；
                    // 取 viewPadding，键盘升起时不重排周视图。
                    padding: EdgeInsets.only(
                      bottom: widget.previewMode
                          ? 0
                          : MediaQuery.viewPaddingOf(context).bottom,
                    ),
                    child: Column(
                      children: [
                        SizedBox(
                          height: gridH,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SizedBox(
                                width: periodW,
                                height: gridH,
                                child: Column(
                                  children: [
                                    for (var n = 1; n <= nodes; n++)
                                      SizedBox(
                                        height: periodH,
                                        child: _PeriodLabel(
                                          node: n,
                                          period: controller.periodAt(n),
                                          showTimes: settings.showPeriodTimes,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              Expanded(
                                child: SizedBox(
                                  height: gridH,
                                  child: Stack(
                                    children: [
                                      // 网格与浮动格分开记录绘制指令，垂直滚动与跟手位移时复用底层课程光栅化图层。
                                      Positioned.fill(
                                        child: RepaintBoundary(
                                          key: const Key(
                                            'week_grid_static_layer',
                                          ),
                                          child: Stack(
                                            children: [
                                              if (bgSpec.showGridLines)
                                                CustomPaint(
                                                  size: Size(
                                                    dayW * days.length,
                                                    gridH,
                                                  ),
                                                  painter: _GridPainter(
                                                    days: days.length,
                                                    nodes: nodes,
                                                    periodH: periodH,
                                                    dayW: dayW,
                                                    color: bgSpec.useWakeupStyle
                                                        ? bgSpec.titleText
                                                              .withValues(
                                                                alpha: 0.06,
                                                              )
                                                        : bgSpec.divider,
                                                  ),
                                                ),
                                              for (
                                                var di = 0;
                                                di < days.length;
                                                di++
                                              )
                                                ..._cellsFor(
                                                  context,
                                                  blocks: dayBlocks[di],
                                                  dayIndex: di,
                                                  dayW: dayW,
                                                  periodH: periodH,
                                                  radius: radius,
                                                  nodes: nodes,
                                                  dpr: dpr,
                                                ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      ?_draggedCell(dayW, periodH, radius),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (others.isNotEmpty)
                          _OtherCoursesRow(
                            courses: others,
                            periodW: periodW,
                            onTap: widget.previewMode
                                ? (_) {}
                                : (c) => _showOtherCourseSheet(context, c),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  bool _isDragged(GridCell c) {
    final d = _drag;
    if (d == null || !(d.moving || d.resolving)) return false;
    final a = c.slot, b = d.cell.slot;
    return c.course.id == d.cell.course.id &&
        a.day == b.day &&
        a.startNode == b.startNode &&
        a.endNode == b.endNode &&
        a.weeks == b.weeks;
  }

  /// 测量与绘制共用当前列的数据，保留调课虚影过滤和日程节次夹紧规则。
  ({List<GridCell> courses, List<ScheduleGridItem> events}) _dayLayoutItems(
    int day,
    int nodes,
  ) {
    final colWeek = controller.columnTeachingWeek(week, day);
    return (
      courses: [
        for (final c in controller.cellsForColumn(week, day))
          if (!isMovedAwayGhost(c, colWeek)) c,
      ],
      events: [
        for (final e in _scheduleItemsForDay(day))
          if (e.startUnit < nodes)
            ScheduleGridItem(
              event: e.event,
              startNode: e.startNode.clamp(1, nodes),
              endNode: e.endNode.clamp(1, nodes),
              startUnit: e.startUnit.clamp(0.0, nodes.toDouble()),
              endUnit: e.endUnit.clamp(0.0, nodes.toDouble()),
              activeThisWeek: e.activeThisWeek,
            ),
      ],
    );
  }

  /// 计算单列（一天）的课程与日程块分组，供行高测量与网格绘制复用。
  List<DayColumnBlock> _blocksForDay(int day, int nodes) {
    final items = _dayLayoutItems(day, nodes);
    // 同一列内本周活跃项按节次连通分组，非本周课与非本周幽灵考试让位本周并按最近择一。
    return planDayColumnBlocks(
      courses: items.courses,
      events: items.events,
      week: controller.columnTeachingWeek(week, day),
      weekOfDate: controller.weekOfDate,
    );
  }

  /// 根据可见格内的完整内容增加统一节次行高，不回写用户的高度设置。
  double _preferredPeriodHeight(
    BuildContext context, {
    required List<int> days,
    required List<List<DayColumnBlock>> dayBlocks,
    required double dayW,
    required double basePeriodH,
    required double radius,
    required int nodes,
    required double dpr,
  }) {
    if (!_periodHeightFontListenerStarted) {
      _periodHeightFontListenerStarted = true;
      PaintingBinding.instance.systemFonts.addListener(
        _periodHeightCache.clear,
      );
    }
    final settings = widget.settingsOverride ?? controller.settings;
    final inputs = (
      identityHashCode(controller),
      controller.weekGridContentKey,
      week,
      days.join(','),
      dayW,
      _fontReferenceWidth,
      basePeriodH,
      radius,
      nodes,
      dpr,
      _focusedEvent,
      settings.fontScale,
      settings.showLocation,
      settings.showTeacher,
      DefaultTextStyle.of(context).style,
      MediaQuery.textScalerOf(context),
      Directionality.of(context),
    );
    final cached = _periodHeightCache.remove(inputs);
    if (cached != null) {
      _periodHeightCache[inputs] = cached;
      _periodHeightCacheHitCount++;
      return cached;
    }
    _periodHeightMeasureCount++;
    final result = _measurePreferredPeriodHeight(
      context,
      days: days,
      dayBlocks: dayBlocks,
      dayW: dayW,
      basePeriodH: basePeriodH,
      radius: radius,
      nodes: nodes,
      dpr: dpr,
    );
    if (_periodHeightCache.length >= _periodHeightCacheCapacity) {
      _periodHeightCache.remove(_periodHeightCache.keys.first);
    }
    _periodHeightCache[inputs] = result;
    return result;
  }

  double _measurePreferredPeriodHeight(
    BuildContext context, {
    required List<int> days,
    required List<List<DayColumnBlock>> dayBlocks,
    required double dayW,
    required double basePeriodH,
    required double radius,
    required int nodes,
    required double dpr,
  }) {
    final settings = widget.settingsOverride ?? controller.settings;
    final baseStyle = DefaultTextStyle.of(context).style;
    final textScaler = MediaQuery.textScalerOf(context);
    final textDirection = Directionality.of(context);
    var result = basePeriodH;
    // 格子上下边分别对齐物理像素，预留一个物理像素避免取整后差一点高度。
    final pixelAllowance = dpr.isFinite && dpr > 0 ? 1 / dpr : 1.0;
    void take(double preferredHeight, int span) {
      result = math.max(
        result,
        (preferredHeight + TimetableTheme.cellMargin * 2 + pixelAllowance) /
            span,
      );
    }

    for (var di = 0; di < days.length; di++) {
      final width = _fontReferenceWidth;
      if (width <= 0) continue;
      final blocks = dayBlocks[di];
      for (final block in blocks) {
        if (block.startNode > nodes) continue;
        final blockSpan =
            block.endNode.clamp(1, nodes) - block.startNode.clamp(1, nodes) + 1;
        // 本周组内每门都测量，拖起主课后剩余课程仍能完整显示；非本周块仅含最近一门。
        // 日程格（考试/日程）以及以「【考试】」导出的导入考试课程已在格子内部自适应，
        // 不额外撑大整周行高，避免与拉取课表不一致或导致「格子高度」设置无法缩小。
        for (final cell in block.courses) {
          if (cell.course.name.startsWith('【考试】')) continue;
          final span = cell.slot.startNode > nodes
              ? blockSpan
              : cell.slot.endNode.clamp(1, nodes) -
                    cell.slot.startNode.clamp(1, nodes) +
                    1;
          take(
            preferredCourseCellHeight(
              cell: cell,
              settings: settings,
              width: width,
              baseStyle: baseStyle,
              textScaler: textScaler,
              textDirection: textDirection,
              stackCount: block.stackCount,
              stackLabel: block.stackLabel,
              displaySpan: span,
            ),
            span,
          );
        }
      }
    }
    return result;
  }

  List<Widget> _cellsFor(
    BuildContext context, {
    required List<DayColumnBlock> blocks,
    required int dayIndex,
    required double dayW,
    required double periodH,
    required double radius,
    required int nodes,
    required double dpr,
  }) {
    final widgets = <Widget>[];
    final focusedId = _focusedEvent?.id;
    final maxUnit = nodes.toDouble();
    for (final block in blocks) {
      if (block.startUnit >= maxUnit || block.startNode > nodes) continue;
      final startU = block.startUnit.clamp(0.0, maxUnit);
      final endU = block.endUnit.clamp(0.0, maxUnit);
      if (endU <= startU) continue;
      final visibleSpan = math.max(1, (endU - startU).round().clamp(1, nodes));
      final rawHeight =
          (endU - startU) * periodH - TimetableTheme.cellMargin * 2;
      final box = TimetableTheme.snapDeviceRect(
        left: dayIndex * dayW + TimetableTheme.cellMargin,
        top: startU * periodH + TimetableTheme.cellMargin,
        width: dayW - TimetableTheme.cellMargin * 2,
        height: math.max(12.0, rawHeight),
        dpr: dpr,
      );
      final left = box.left;
      final top = box.top;
      final width = _fontReferenceWidth;
      final height = box.height;

      final primaryEvent = block.primaryEvent(focusedEventId: focusedId);
      if (primaryEvent != null) {
        final primary = primaryEvent.event;
        final isFocused = primary.id == focusedId;
        final stack = block.stackCount;
        final orderedEvents = [
          primary,
          for (final e in block.events)
            if (e.event.id != primary.id) e.event,
        ];
        final eventCell = ScheduleEventCell(
          controller: controller,
          event: primary,
          width: width,
          fontReferenceWidth: _fontReferenceWidth,
          height: height,
          radius: radius,
          stackCount: stack,
          activeThisWeek: primaryEvent.activeThisWeek,
          onTap: stack > 1
              ? () => _showStackSheet(
                  context,
                  block.courses,
                  events: orderedEvents,
                  eventsFirst: true,
                )
              : () => _openEvent(context, primary),
        );
        widgets.add(
          Positioned(
            key: ValueKey('schedule_slot_${primary.id}'),
            left: left,
            top: top,
            width: width,
            height: height,
            child: isFocused
                ? _FocusedScheduleTarget(
                    eventId: primary.id,
                    reveal: widget.revealFocusedEvent,
                    onRevealed: widget.onFocusedEventRevealed,
                    radius: radius,
                    child: eventCell,
                  )
                : eventCell,
          ),
        );
        continue;
      }

      // 课程为主格（含仅非本周课程，或本周课程 + 其他日程）。
      // 拖起来的那一格：原位置空出来（不留虚影）。为了不打断进行中的长按手势，
      // 原格子的 CourseCell 保留在树里（结构不变），改为隐藏或显示同组剩下的课。
      final dragCell = block.primaryCourse!;
      final hasDragged = block.courses.any(_isDragged);
      var cell = dragCell;
      var remainingCourses = block.courses;
      var hidden = false;
      if (hasDragged) {
        remainingCourses = [
          for (final c in block.courses)
            if (!_isDragged(c)) c,
        ];
        if (remainingCourses.isEmpty) {
          hidden = true;
        } else {
          cell = SlotCellGroup(remainingCourses).primary;
        }
      }
      final stack = block.isActive
          ? remainingCourses.length + block.events.length
          : 1;
      final stackLabel = block.events.isEmpty ? '$stack 门' : '$stack 项';
      final draggable =
          widget.enableDrag &&
          !widget.previewMode &&
          dragCell.activeThisWeek &&
          dragCell.slot.hasFixedTime;

      final courseWidget = Visibility(
        visible: !hidden,
        maintainState: true,
        maintainAnimation: true,
        maintainSize: true,
        child: CourseCell(
          controller: controller,
          settingsOverride: widget.settingsOverride,
          cell: cell,
          width: width,
          fontReferenceWidth: _fontReferenceWidth,
          height: height,
          radius: radius,
          stackCount: stack,
          stackLabel: stackLabel,
          displaySpan: visibleSpan,
          onTap: widget.onCourseTap == null
              ? null
              : stack > 1
              ? () => _showStackSheet(
                  context,
                  remainingCourses,
                  events: [for (final e in block.events) e.event],
                )
              : () => widget.onCourseTap!(cell),
          onDragStart: draggable ? (_) => _onDragStart(dragCell) : null,
          onDragUpdate: draggable ? _onDragUpdate : null,
          onDragEnd: draggable ? _onDragEnd : null,
          onDragCancel: draggable ? _onDragCancel : null,
        ),
      );

      // 拖起唯一课程而同组还有「其他日程」时，底层露出日程格，同时保留上层隐藏的
      // CourseCell 维持拖动手势不中断。
      final Widget slotChild = hidden && block.events.isNotEmpty
          ? Stack(
              fit: StackFit.expand,
              children: [
                ScheduleEventCell(
                  controller: controller,
                  event: block.events.first.event,
                  width: width,
                  fontReferenceWidth: _fontReferenceWidth,
                  height: height,
                  radius: radius,
                  stackCount: block.events.length,
                  activeThisWeek: block.events.first.activeThisWeek,
                ),
                courseWidget,
              ],
            )
          : courseWidget;

      widgets.add(
        Positioned(
          left: left,
          top: top,
          width: width,
          height: height,
          child: slotChild,
        ),
      );
    }
    return widgets;
  }

  void _openEvent(BuildContext context, ScheduleEvent e) {
    if (widget.previewMode) return;
    final cb = widget.onEventTap;
    if (cb != null) {
      cb(e);
      return;
    }
    showScheduleEventDetailSheet(context, event: e, controller: controller);
  }

  /// 跟手的格子：按像素跟手（松手后滑进落点），大小与原格一致、带阴影、不缩放；
  /// 不画落点框、不显示撞课。
  Widget? _draggedCell(double dayW, double periodH, double radius) {
    final d = _drag;
    if (d == null || !(d.moving || d.resolving)) return null;
    final span = d.cell.slot.span;
    // 浮动格与原格同大小：按原格位对齐物理像素后取宽高，避免拖动时比原格窄/高一点点。
    final origin = _slotTopLeft(d.originColumn, d.cell.slot.startNode);
    final originBox = TimetableTheme.snapDeviceRect(
      left: origin.dx,
      top: origin.dy,
      width: dayW - TimetableTheme.cellMargin * 2,
      height: span * periodH - TimetableTheme.cellMargin * 2,
      dpr: MediaQuery.devicePixelRatioOf(context),
    );
    final height = originBox.height;
    final width = _fontReferenceWidth;
    return Positioned(
      left: 0,
      top: 0,
      width: width,
      height: height,
      child: ValueListenableBuilder<int>(
        valueListenable: _dragUpdates,
        builder: (context, _, child) {
          final pos = d.settleTo ?? _followTopLeft(d);
          // 改变绘制变换而非 Positioned 的布局参数，拖动与吸附都不重排整张 Stack。
          return TweenAnimationBuilder<Offset>(
            tween: Tween(begin: pos, end: pos),
            duration: d.settleTo == null ? Duration.zero : _settleDuration,
            curve: Curves.easeOut,
            builder: (context, offset, child) =>
                Transform.translate(offset: offset, child: child),
            child: child,
          );
        },
        child: RepaintBoundary(
          key: const Key('week_grid_dragging_cell'),
          child: IgnorePointer(
            child: DecoratedBox(
              key: const Key('week_grid_dragging_shadow'),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(radius),
                boxShadow: _dragShadow,
              ),
              child: CourseCell(
                controller: controller,
                cell: GridCell(
                  course: d.cell.course,
                  slot: d.cell.slot,
                  conflictCount: 0,
                  activeThisWeek: true,
                  date: d.cell.date,
                  dateEdit: d.cell.dateEdit,
                  swappedFrom: d.cell.swappedFrom,
                ),
                width: width,
                fontReferenceWidth: _fontReferenceWidth,
                height: height,
                radius: radius,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 第 [column] 列、第 [start] 节起的格子左上角（网格坐标，含外边距）。
  Offset _slotTopLeft(int column, int start) => Offset(
    column * _dayW + TimetableTheme.cellMargin,
    (start - 1) * _periodH + TimetableTheme.cellMargin,
  );

  /// 拖动落点对应的全局矩形，作为原地弹层的锚点（计入表头、节次列与垂直滚动偏移）。
  Rect? _dropAnchor(int column, int start) {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return null;
    final scrollOffset = _scrollController.hasClients
        ? _scrollController.offset
        : 0.0;
    final origin = box.localToGlobal(
      _slotTopLeft(column, start) +
          Offset(
            TimetableTheme.periodColumnWidth,
            TimetableTheme.weekHeaderHeight - scrollOffset,
          ),
    );
    return Rect.fromLTWH(origin.dx, origin.dy, _dayW, _periodH);
  }

  /// 跟手位置：原位置 + 手指位移 + 自动滚动补偿，夹紧在网格内（不出网格，不取消）。
  Offset _followTopLeft(_DragState d) {
    const m = TimetableTheme.cellMargin;
    final origin = _slotTopLeft(d.originColumn, d.cell.slot.startNode);
    final maxX = math.max(m, (_days.length - 1) * _dayW + m);
    final maxY = math.max(m, (_nodes - d.cell.slot.span) * _periodH + m);
    return Offset(
      (origin.dx + d.offset.dx).clamp(m, maxX),
      (origin.dy + d.offset.dy + d.scrollCompensationY).clamp(m, maxY),
    );
  }

  double _autoScrollVelocityFor(Offset globalPosition) {
    if (!_scrollController.hasClients) return 0;
    final viewportObj = _scrollViewportKey.currentContext?.findRenderObject();
    if (viewportObj is! RenderBox || !viewportObj.hasSize) return 0;
    final viewportHeight = viewportObj.size.height;
    if (viewportHeight <= 0) return 0;
    final localY = viewportObj.globalToLocal(globalPosition).dy;
    final edge = math.min(_autoScrollEdgeExtent, viewportHeight * 0.2);
    if (edge <= 0) return 0;
    final pos = _scrollController.position;
    if (localY < edge && pos.pixels > pos.minScrollExtent) {
      final t = ((edge - localY) / edge).clamp(0.0, 1.0);
      return -(_autoScrollMinSpeed +
          (_autoScrollMaxSpeed - _autoScrollMinSpeed) * t);
    }
    if (localY > viewportHeight - edge && pos.pixels < pos.maxScrollExtent) {
      final t = ((localY - (viewportHeight - edge)) / edge).clamp(0.0, 1.0);
      return _autoScrollMinSpeed +
          (_autoScrollMaxSpeed - _autoScrollMinSpeed) * t;
    }
    return 0;
  }

  void _updateAutoScroll() {
    final d = _drag;
    if (d == null ||
        !d.moving ||
        d.resolving ||
        d.lastGlobalPosition == null ||
        _autoScrollVelocityFor(d.lastGlobalPosition!) == 0) {
      _stopAutoScroll();
      return;
    }
    _autoScrollTicker ??= createTicker(_onAutoScrollTick);
    if (!_autoScrollTicker!.isActive) {
      _lastAutoScrollElapsed = null;
      _autoScrollTicker!.start();
    }
  }

  void _stopAutoScroll() {
    _lastAutoScrollElapsed = null;
    if (_autoScrollTicker?.isActive ?? false) {
      _autoScrollTicker!.stop();
    }
  }

  void _onAutoScrollTick(Duration elapsed) {
    final d = _drag;
    if (!mounted ||
        d == null ||
        !d.moving ||
        d.resolving ||
        d.lastGlobalPosition == null) {
      _stopAutoScroll();
      return;
    }
    final velocity = _autoScrollVelocityFor(d.lastGlobalPosition!);
    if (velocity == 0) {
      _stopAutoScroll();
      return;
    }
    final prev = _lastAutoScrollElapsed;
    _lastAutoScrollElapsed = elapsed;
    if (prev == null) return;
    final dt = ((elapsed - prev).inMicroseconds / 1e6).clamp(0.0, 0.05);
    if (dt <= 0) return;
    final pos = _scrollController.position;
    final next = (pos.pixels + velocity * dt).clamp(
      pos.minScrollExtent,
      pos.maxScrollExtent,
    );
    final delta = next - pos.pixels;
    if (delta.abs() <= 0) {
      _stopAutoScroll();
      return;
    }
    _scrollController.jumpTo(next);
    d.scrollCompensationY += delta;
    _dragUpdates.value++;
  }

  /// 把浮动格滑到 [to]（约 150ms）。
  Future<void> _settleTo(_DragState d, Offset to) async {
    if (!mounted) return;
    d.settleTo = to;
    _dragUpdates.value++;
    await Future<void>.delayed(_settleDuration);
  }

  // ---- 拖动 ----

  static int _slotIndexOf(Course course, CourseSlot slot) {
    final i = course.slots.indexWhere((s) => identical(s, slot));
    if (i >= 0) return i;
    return course.slots.indexWhere(
      (s) =>
          s.day == slot.day &&
          s.startNode == slot.startNode &&
          s.endNode == slot.endNode &&
          s.weeks == slot.weeks,
    );
  }

  /// 可落的最后一节：网格可见节数与作息最后一节取小。
  int get _lastStartLimit {
    final last = controller.lastPeriod;
    return last < _nodes ? last : _nodes;
  }

  /// 长按被系统打断（如来电、手势被取消）：格子回原位，数据不变。
  void _onDragCancel() {
    _stopAutoScroll();
    final d = _drag;
    if (d == null || d.resolving) return;
    if (mounted) setState(() => _drag = null);
  }

  void _onDragStart(GridCell cell) {
    if (_drag != null) return;
    // 整天调课 / 单日修改后的格子不在 course.slots 里：按底层那次课找下标。
    var idx = _slotIndexOf(cell.course, cell.slot);
    if (idx < 0) {
      idx =
          controller
              .baseOccurrenceOf(
                cell,
                week: controller.columnTeachingWeek(week, cell.slot.day),
              )
              ?.slotIndex ??
          -1;
    }
    if (idx < 0) return;
    final col = _days.indexOf(cell.slot.day);
    if (col < 0) return;
    // 只记下，不 setState：按住不动时没有任何反馈（不震动、不放大）。
    _drag = _DragState(cell: cell, slotIndex: idx, originColumn: col);
  }

  void _onDragUpdate(LongPressMoveUpdateDetails details) {
    final d = _drag;
    if (d == null || d.resolving) return;
    final offset = details.offsetFromOrigin;
    d.lastGlobalPosition = details.globalPosition;
    if (!d.moving && offset == Offset.zero) return;
    if (d.moving && d.offset == offset) {
      _updateAutoScroll();
      return;
    }
    // §13.14：长按满 0.8s 并开始移动 = 拖起，一次中等震动；拖动中换格不震。
    d.offset = offset;
    if (!d.moving) {
      HapticFeedback.mediumImpact();
      // 仅首次拖起重建原格（隐藏/显示同组剩余课程）。后续坐标只通知浮层，
      // 不再逐帧重算所有列、冲突分组与文字布局。
      setState(() => d.moving = true);
    } else {
      _dragUpdates.value++;
    }
    _updateAutoScroll();
  }

  Future<void> _onDragEnd(LongPressEndDetails details) async {
    _stopAutoScroll();
    final d = _drag;
    if (d == null || d.resolving) return;
    if (!d.moving) {
      // 按住后没动就松手：什么都不做。
      _drag = null;
      return;
    }
    d.resolving = true;
    if (d.scrollCompensationY != 0 && _scrollController.hasClients) {
      _publishSharedScrollOffset(_scrollController.offset);
    }
    final messenger = ScaffoldMessenger.maybeOf(context);
    final pos = _followTopLeft(d);
    final drop = resolveDropSlot(
      left: pos.dx - TimetableTheme.cellMargin,
      top: pos.dy - TimetableTheme.cellMargin,
      dayWidth: _dayW,
      periodHeight: _periodH,
      visibleDays: _days,
      span: d.cell.slot.span,
      lastPeriod: _lastStartLimit,
    );
    final toDay = drop.day;
    final toStart = drop.startPeriod;
    final home = _slotTopLeft(d.originColumn, d.cell.slot.startNode);
    if (toDay == d.cell.slot.day && toStart == d.cell.slot.startNode) {
      // 拖回原位置：滑回原位，不弹面板，不写任何东西，也不震（QA 默认，见 HP-1）。
      await _settleTo(d, home);
      if (mounted) setState(() => _drag = null);
      return;
    }
    // §13.14：松手落进新格一下轻震；之后弹面板、取消滑回都不再震。
    HapticFeedback.lightImpact();
    await _settleTo(d, _slotTopLeft(drop.column, toStart));
    if (!mounted) return;
    final choice = await showDragScopeSheet(
      context,
      anchorBounds: _dropAnchor(drop.column, toStart),
      week: week,
      date: d.cell.date,
    );
    if (!mounted) return;
    if (choice == null || choice == DragScopeChoice.cancel) {
      // 取消 / 点遮罩 / 下拉关闭：滑回原位，数据不变。
      await _settleTo(d, home);
      if (mounted) setState(() => _drag = null);
      return;
    }
    final originColWeek = controller.columnTeachingWeek(week, d.cell.slot.day);
    final toDate = controller.dateOfColumn(week, toDay);
    MoveResult result;
    try {
      result = switch (choice) {
        // 第 1 条：只改这一天（普通格仍是拖动调课「只改本周」；整天调课 / 单日修改 /
        // 跨教学周落点写单日修改记录，见 moveOccurrenceThisDay）。
        DragScopeChoice.thisWeek => await controller.moveOccurrenceThisDay(
          d.cell,
          toDay: toDay,
          toStartPeriod: toStart,
          week: originColWeek,
          toDate: toDate,
        ),
        DragScopeChoice.allWeeks => await controller.moveOccurrenceAllWeeks(
          d.cell,
          toDay: toDay,
          toStartPeriod: toStart,
          week: originColWeek,
        ),
        _ => await controller.moveSlot(
          d.cell.course,
          d.slotIndex,
          toDay: toDay,
          toStartPeriod: toStart,
          week: originColWeek,
          scope: MoveScope.fromThisWeek,
        ),
      };
    } catch (_) {
      result = const MoveResult.error(MoveError.invalidSlot);
    }
    if (mounted) setState(() => _drag = null);
    switch (result.status) {
      case MoveStatus.moved:
        final msg = result.conflictMessage;
        if (msg != null) {
          messenger?.showSnackBar(
            AppSnackBar(
              tone: AppSnackBarTone.warning,
              behavior: SnackBarBehavior.floating,
              content: Text(msg),
            ),
          );
        }
      case MoveStatus.noChange:
        break;
      case MoveStatus.error:
        messenger?.showSnackBar(
          AppSnackBar(
            tone: AppSnackBarTone.error,
            behavior: SnackBarBehavior.floating,
            content: Text('调课失败，课程未改动'),
          ),
        );
    }
  }

  /// 「其他」行里的一门课（item 7）：底部弹层显示课名、周次、老师、地点。
  Future<void> _showOtherCourseSheet(BuildContext context, Course course) {
    final colors = TimetableTheme.colorsOf(context);
    final slot = course.slots.isEmpty ? null : course.slots.first;
    final weeks = slot == null || slot.weeksLabel.trim().isEmpty
        ? '无固定时间'
        : slot.weeksLabel;
    return showAppModalBottomSheet<void>(
      context: context,
      backgroundColor: colors.surface,
      builder: (sheetContext) => SafeArea(
        child: Column(
          key: const Key('other_course_sheet'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text(
                slot == null
                    ? course.displayName
                    : courseDisplayName(course: course, slot: slot),
                style: TimetableTheme.titleStyle(color: colors.titleText),
              ),
            ),
            for (final (icon, text) in [
              (Icons.date_range_outlined, weeks),
              if (slot != null && slot.teacher.isNotEmpty)
                (Icons.person_outline, slot.teacher),
              if (slot != null && slot.location.isNotEmpty)
                (Icons.place_outlined, slot.location),
            ])
              ListTile(
                leading: Icon(icon, size: 20, color: colors.hint),
                title: Text(
                  text,
                  style: TimetableTheme.bodyStyle(color: colors.labelText),
                ),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  /// 当天不在节次内的日程（EV-2）：底部弹层列出，点某项打开其详情。
  Future<void> _showUnplacedSheet(
    BuildContext context,
    int day,
    List<ScheduleEvent> events, {
    WeatherDay? weatherDay,
    WeatherController? weather,
  }) {
    final colors = TimetableTheme.colorsOf(context);
    return showAppModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          key: const Key('unplaced_events_sheet'),
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text(
                '${scheduleWeekdayName(day)}不在节次内的 ${events.length} 项',
                style: TimetableTheme.titleStyle(color: colors.titleText),
              ),
            ),
            for (final e in events)
              ListTile(
                key: ValueKey('unplaced_item_${e.id}'),
                title: Text(e.title),
                subtitle: Text(
                  '${schedulePillLabel(e)} · ${scheduleTimeText(e)}'
                  '${e.location.isEmpty ? '' : ' · ${e.location}'}',
                ),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _openEvent(context, e);
                },
              ),
            if (weatherDay != null && weather != null) ...[
              Divider(height: 1, color: colors.divider),
              ListTile(
                key: const Key('unplaced_sheet_weather_entry'),
                leading: WeatherIcon(
                  skycon: weatherDay.skycon!,
                  color: colors.accent,
                  size: 20,
                ),
                title: Text('查看当日天气（${weatherSkyconLabel(weatherDay.skycon)}）'),
                trailing: Icon(
                  Icons.chevron_right,
                  color: colors.hint,
                  size: 18,
                ),
                onTap: () {
                  Navigator.pop(sheetContext);
                  showWeatherSheet(
                    context,
                    controller: weather,
                    initialDate: weatherDay.date,
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// 同一时段多门课（含重叠的考试 / 日程）：底部弹层列出，点某项打开其详情。
  Future<void> _showStackSheet(
    BuildContext context,
    List<GridCell> cells, {
    List<ScheduleEvent> events = const [],
    bool eventsFirst = false,
  }) {
    List<Widget> courseTiles(BuildContext sheetContext) => [
      for (final c in cells)
        ListTile(
          key: ValueKey('stack_item_${c.course.id}'),
          title: Text(courseDisplayName(course: c.course, slot: c.slot)),
          subtitle: Text(
            '第 ${c.slot.startNode}–${c.slot.endNode} 节'
            '${c.slot.location.isEmpty ? '' : ' · ${c.slot.location}'}',
          ),
          onTap: () {
            Navigator.pop(sheetContext);
            widget.onCourseTap?.call(c);
          },
        ),
    ];

    List<Widget> eventTiles(BuildContext sheetContext) => [
      for (final e in events)
        ListTile(
          key: ValueKey('stack_item_event_${e.id}'),
          title: Text(e.title),
          subtitle: Text(
            '${schedulePillLabel(e)} · ${scheduleDateText(e.date)} · '
            '${scheduleTimeText(e)}'
            '${e.location.isEmpty ? '' : ' · ${e.location}'}',
          ),
          onTap: () {
            Navigator.pop(sheetContext);
            _openEvent(context, e);
          },
        ),
    ];

    return showAppModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text(
                events.isEmpty
                    ? '本时段 ${cells.length} 门课'
                    : '本时段 ${cells.length + events.length} 项',
                style: TimetableTheme.titleStyle(
                  color: TimetableTheme.colorsOf(context).titleText,
                ),
              ),
            ),
            if (eventsFirst) ...[
              ...eventTiles(sheetContext),
              ...courseTiles(sheetContext),
            ] else ...[
              ...courseTiles(sheetContext),
              ...eventTiles(sheetContext),
            ],
          ],
        ),
      ),
    );
  }
}

/// 范围面板浅色底色（纯白）；实际取 [TimetableColors.surface]，深色下随主题变暗。
const Color kDragScopeSheetColor = Color(0xFFFFFFFF);

/// 拖动松手后的范围面板（spec §13.2，产品经理 10/18：先做三项）。
/// 点遮罩或下拉关闭返回 null，调用方按取消处理。
///
/// 第 1 条：「只改这一天（M月D日）」（默认，第一项）/「所有周」/「取消」。
/// [date] 为空（旧调用方）时第一项显示「只改本周（第 N 周）」。
Future<DragScopeChoice?> showDragScopeSheet(
  BuildContext anchorContext, {
  required int week,
  DateTime? date,
  Rect? anchorBounds,
}) {
  return showMiuixOptionMenu<DragScopeChoice>(
    anchorContext,
    anchorBounds: anchorBounds ?? miuixAnchorRect(anchorContext),
    menuKey: const Key('drag_scope_sheet'),
    items: [
      MiuixOptionItem(
        key: const Key('drag_scope_this_week'),
        value: DragScopeChoice.thisWeek,
        label: date == null ? '只改本周（第 $week 周）' : editScopeThisDayLabel(date),
      ),
      const MiuixOptionItem(
        key: Key('drag_scope_all_weeks'),
        value: DragScopeChoice.allWeeks,
        label: '所有周',
      ),
      const MiuixOptionItem(
        key: Key('drag_scope_cancel'),
        value: DragScopeChoice.cancel,
        label: '取消',
        destructive: true,
      ),
    ],
  );
}

/// 周视图单列中的一个渲染块（同一列内各块节次区间严格不相交）。
///
/// - 活跃块（[isActive] == true）：由本周课程与本周日程/考试按节次重叠求连通分量构成；
///   [stackCount] 仅统计本周真实冲突项数，≥2 时显示「N 门」（纯课）或「N 项」（含日程/考试）。
/// - 非本周块（[isActive] == false）：不与任何本周活跃块重叠，且在冲突的未来非本周课与
///   未来幽灵考试中按距离当前查看周最近（`nextWeek` 最小，同周考试优先于课程）贪心择一，
///   永远只有 1 项、不显示冲突点或「N 门」。
@immutable
class DayColumnBlock {
  const DayColumnBlock({
    required this.startNode,
    required this.endNode,
    double? startUnit,
    double? endUnit,
    required this.courses,
    required this.events,
    required this.isActive,
  }) : startUnit = startUnit ?? (startNode - 1) * 1.0,
       endUnit = endUnit ?? endNode * 1.0;

  final int startNode;
  final int endNode;
  final double startUnit;
  final double endUnit;
  final List<GridCell> courses;
  final List<ScheduleGridItem> events;
  final bool isActive;

  int get totalCount => courses.length + events.length;

  /// 仅统计本周真实冲突项数；非本周块永远为 1（跨周不冲突）。
  int get stackCount => isActive ? totalCount : 1;

  String get stackLabel => events.isEmpty ? '$stackCount 门' : '$stackCount 项';

  /// 当前块应由哪条日程作主格绘制；返回 null 时由课程作主格。
  ///
  /// 优先级：定位目标（[focusedEventId]）> 本周考试 > 本周课程 > 本周其他日程；
  /// 非本周块若包含日程（未来幽灵考试）则直接返回该日程。
  ScheduleGridItem? primaryEvent({String? focusedEventId}) {
    if (events.isEmpty) return null;
    if (focusedEventId != null) {
      for (final e in events) {
        if (e.event.id == focusedEventId) return e;
      }
    }
    if (!isActive) return events.first;
    for (final e in events) {
      if (e.event.isExam) return e;
    }
    return courses.isEmpty ? events.first : null;
  }

  /// 当前块的主课程格；无课程时返回 null。
  GridCell? get primaryCourse =>
      courses.isEmpty ? null : SlotCellGroup(courses).primary;
}

const double _unitOverlapEps = 1e-6;

bool _unitsOverlap(double aStart, double aEnd, double bStart, double bEnd) =>
    aStart < bEnd - _unitOverlapEps && bStart < aEnd - _unitOverlapEps;

int _compareActiveEvents(ScheduleGridItem a, ScheduleGridItem b) {
  final byKind = (a.event.isExam ? 0 : 1).compareTo(b.event.isExam ? 0 : 1);
  if (byKind != 0) return byKind;
  final byTime = a.event.start.compareTo(b.event.start);
  if (byTime != 0) return byTime;
  final byNode = a.startNode.compareTo(b.startNode);
  if (byNode != 0) return byNode;
  final byTitle = a.event.title.compareTo(b.event.title);
  if (byTitle != 0) return byTitle;
  return a.event.id.compareTo(b.event.id);
}

/// 规划单列中所有课程与日程块的布局（纯函数，测量与绘制共用）。
///
/// 1. 活跃层（`activeThisWeek == true`）：课程（含实验课、体育课，按整节区间
///    `[startNode - 1, endNode]`）与日程/考试（按实际时间比例区间 `[startUnit, endUnit]`）
///    统一按实际绘制区间重叠求连通分量，避免误吸附整节或互相遮挡；仅统计本周真实冲突。
/// 2. 非本周层（`activeThisWeek == false`）：凡与活跃层绘制区间重叠的一律让位隐藏（包含
///    非本周课与未来周幽灵考试）；其余按距离当前查看周最近（`nextWeek` 升序，同周考试优先于课程）
///    贪心择一放置，不合并、不标「N 门」。
List<DayColumnBlock> planDayColumnBlocks({
  required List<GridCell> courses,
  required List<ScheduleGridItem> events,
  required int week,
  required int Function(DateTime date) weekOfDate,
}) {
  // ---- 1. 活跃层：本周课程 + 本周日程统一按绘制区间求连通分量 ----
  final activeEntries =
      <
          ({
            int startNode,
            int endNode,
            double startUnit,
            double endUnit,
            GridCell? course,
            ScheduleGridItem? event,
          })
        >[
          for (final c in courses)
            if (c.activeThisWeek)
              (
                startNode: c.slot.startNode,
                endNode: c.slot.endNode,
                startUnit: (c.slot.startNode - 1).toDouble(),
                endUnit: c.slot.endNode.toDouble(),
                course: c,
                event: null,
              ),
          for (final e in events)
            if (e.activeThisWeek)
              (
                startNode: e.startNode,
                endNode: e.endNode,
                startUnit: e.startUnit,
                endUnit: e.endUnit,
                course: null,
                event: e,
              ),
        ]
        ..sort((a, b) {
          final byStart = a.startUnit.compareTo(b.startUnit);
          if (byStart != 0) return byStart;
          return a.endUnit.compareTo(b.endUnit);
        });

  final activeBlocks = <DayColumnBlock>[];
  var curStartNode = -1;
  var curEndNode = -1;
  var curStartUnit = 0.0;
  var curEndUnit = 0.0;
  var curCourses = <GridCell>[];
  var curEvents = <ScheduleGridItem>[];

  void flushActive() {
    if (curCourses.isEmpty && curEvents.isEmpty) return;
    curCourses.sort(SlotCellGroup.compareByName);
    curEvents.sort(_compareActiveEvents);
    activeBlocks.add(
      DayColumnBlock(
        startNode: curStartNode,
        endNode: curEndNode,
        startUnit: curStartUnit,
        endUnit: curEndUnit,
        courses: List.unmodifiable(curCourses),
        events: List.unmodifiable(curEvents),
        isActive: true,
      ),
    );
  }

  for (final entry in activeEntries) {
    if ((curCourses.isNotEmpty || curEvents.isNotEmpty) &&
        entry.startUnit < curEndUnit - _unitOverlapEps) {
      if (entry.startNode < curStartNode) curStartNode = entry.startNode;
      if (entry.endNode > curEndNode) curEndNode = entry.endNode;
      if (entry.endUnit > curEndUnit) curEndUnit = entry.endUnit;
      if (entry.course != null) curCourses.add(entry.course!);
      if (entry.event != null) curEvents.add(entry.event!);
    } else {
      flushActive();
      curStartNode = entry.startNode;
      curEndNode = entry.endNode;
      curStartUnit = entry.startUnit;
      curEndUnit = entry.endUnit;
      curCourses = [if (entry.course != null) entry.course!];
      curEvents = [if (entry.event != null) entry.event!];
    }
  }
  flushActive();

  // ---- 2. 非本周层：让位活跃层后，按距离当前周最近贪心放置 ----
  bool overlapsActive(double startUnit, double endUnit) => activeBlocks.any(
    (b) => _unitsOverlap(b.startUnit, b.endUnit, startUnit, endUnit),
  );

  final ghostCandidates =
      <
          ({
            int nextWeek,
            bool isExam,
            int startNode,
            int endNode,
            double startUnit,
            double endUnit,
            int startMinutes,
            String name,
            String id,
            GridCell? course,
            ScheduleGridItem? event,
          })
        >[
          for (final c in courses)
            if (!c.activeThisWeek &&
                !overlapsActive(
                  (c.slot.startNode - 1).toDouble(),
                  c.slot.endNode.toDouble(),
                ))
              (
                nextWeek: c.slot.nextActiveWeek(week) ?? (1 << 30),
                isExam: false,
                startNode: c.slot.startNode,
                endNode: c.slot.endNode,
                startUnit: (c.slot.startNode - 1).toDouble(),
                endUnit: c.slot.endNode.toDouble(),
                startMinutes: c.slot.startNode * 60,
                name: normalizeCourseName(
                  courseDisplayName(course: c.course, slot: c.slot),
                ),
                id: c.course.id,
                course: c,
                event: null,
              ),
          for (final e in events)
            if (!e.activeThisWeek && !overlapsActive(e.startUnit, e.endUnit))
              (
                nextWeek: weekOfDate(e.event.date),
                isExam: e.event.isExam,
                startNode: e.startNode,
                endNode: e.endNode,
                startUnit: e.startUnit,
                endUnit: e.endUnit,
                startMinutes: e.event.start.totalMinutes,
                name: e.event.title,
                id: e.event.id,
                course: null,
                event: e,
              ),
        ]
        ..sort((a, b) {
          final byWeek = a.nextWeek.compareTo(b.nextWeek);
          if (byWeek != 0) return byWeek;
          final byKind = (a.isExam ? 0 : 1).compareTo(b.isExam ? 0 : 1);
          if (byKind != 0) return byKind;
          final byStart = a.startUnit.compareTo(b.startUnit);
          if (byStart != 0) return byStart;
          final byMin = a.startMinutes.compareTo(b.startMinutes);
          if (byMin != 0) return byMin;
          final byName = a.name.compareTo(b.name);
          if (byName != 0) return byName;
          return a.id.compareTo(b.id);
        });

  final ghostBlocks = <DayColumnBlock>[];
  for (final g in ghostCandidates) {
    if (ghostBlocks.any(
      (placed) => _unitsOverlap(
        placed.startUnit,
        placed.endUnit,
        g.startUnit,
        g.endUnit,
      ),
    )) {
      continue;
    }
    ghostBlocks.add(
      DayColumnBlock(
        startNode: g.startNode,
        endNode: g.endNode,
        startUnit: g.startUnit,
        endUnit: g.endUnit,
        courses: g.course == null ? const [] : [g.course!],
        events: g.event == null ? const [] : [g.event!],
        isActive: false,
      ),
    );
  }
  ghostBlocks.sort((a, b) => a.startUnit.compareTo(b.startUnit));

  return [...activeBlocks, ...ghostBlocks];
}

/// 同一天里节次重叠（传递闭包）的一组课程格。
class SlotCellGroup {
  SlotCellGroup(this.cells);

  /// 组内格子（全为本周课，或全为非本周灰格；见 [groupSlotCells]）。
  final List<GridCell> cells;

  /// 本周有课的格子，按课名排序（「N 门」= 其数量，≥2 才叠放）。
  late final List<GridCell> active =
      cells.where((c) => c.activeThisWeek).toList()..sort(compareByName);

  /// 实际绘制的一格。
  ///
  /// 按课名（[normalizeCourseName]）排序的第一门。
  late final GridCell primary = () {
    final base = (List.of(cells)..sort(compareByName)).first;
    // 冲突点/「N 门」由 WeekGrid 按本周叠放数决定，不沿用 controller 的 conflictCount。
    return GridCell(
      course: base.course,
      slot: base.slot,
      conflictCount: active.length > 1 ? active.length - 1 : 0,
      activeThisWeek: base.activeThisWeek,
      date: base.date,
      dateEdit: base.dateEdit,
      swappedFrom: base.swappedFrom,
    );
  }();

  /// 组的并集节次范围（叠放时一格覆盖全部，避免遮挡）。
  int get startNode =>
      cells.map((c) => c.slot.startNode).reduce((a, b) => a < b ? a : b);

  int get endNode =>
      cells.map((c) => c.slot.endNode).reduce((a, b) => a > b ? a : b);

  static int compareByName(GridCell a, GridCell b) {
    final byName =
        normalizeCourseName(courseDisplayName(course: a.course, slot: a.slot))
            .compareTo(
              normalizeCourseName(
                courseDisplayName(course: b.course, slot: b.slot),
              ),
            );
    if (byName != 0) return byName;
    return a.course.id.compareTo(b.course.id);
  }
}

bool _periodsOverlap(GridCell a, GridCell b) =>
    a.slot.startNode <= b.slot.endNode && b.slot.startNode <= a.slot.endNode;

List<SlotCellGroup> _clusters(List<GridCell> cells) {
  final sorted = List.of(cells)
    ..sort((a, b) => a.slot.startNode.compareTo(b.slot.startNode));
  final groups = <SlotCellGroup>[];
  var current = <GridCell>[];
  var currentEnd = -1;
  for (final c in sorted) {
    if (current.isNotEmpty && c.slot.startNode <= currentEnd) {
      current.add(c);
      if (c.slot.endNode > currentEnd) currentEnd = c.slot.endNode;
    } else {
      if (current.isNotEmpty) groups.add(SlotCellGroup(current));
      current = [c];
      currentEnd = c.slot.endNode;
    }
  }
  if (current.isNotEmpty) groups.add(SlotCellGroup(current));
  return groups;
}

/// 「只改本周」后原位置剩下的时段（教务课覆盖记录，[SlotOrigin.moved] 为 false）：
/// 本周那次已调走，原位置不画「[非本周]」虚影。
bool isMovedAwayGhost(GridCell c, int week) {
  if (c.activeThisWeek) return false;
  final o = slotOriginOf(c.slot);
  return o != null && !o.moved && o.original.hasClassInWeek(week);
}

/// 把一天的格子分组，每组画一格。
///
/// - 本周有课的格子之间按节次重叠（传递）成组：同组 ≥2 门 = 本周真实冲突
///   （同星期 + 节次重叠 + 本周都有课，等价于对本周做 slotsConflict）→「N 门」+ 冲突点。
///   单双周同节次的两门课在任一周只有一门本周有课 → 正常单格。
/// - 非本周灰格（「显示非本周课程」开启时）：与任一本周课重叠则让位不画、不计数；
///   传入 [afterWeek] 时，重叠的灰格按距离 [afterWeek] 最近者择一保留，不显示「N 门」。
List<SlotCellGroup> groupSlotCells(List<GridCell> cells, {int? afterWeek}) {
  final active = [
    for (final c in cells)
      if (c.activeThisWeek) c,
  ];
  final ghosts = [
    for (final c in cells)
      if (!c.activeThisWeek && !active.any((a) => _periodsOverlap(a, c))) c,
  ];
  if (afterWeek == null) {
    return [..._clusters(active), ..._clusters(ghosts)];
  }
  ghosts.sort((a, b) {
    final na = a.slot.nextActiveWeek(afterWeek) ?? (1 << 30);
    final nb = b.slot.nextActiveWeek(afterWeek) ?? (1 << 30);
    if (na != nb) return na.compareTo(nb);
    final byStart = a.slot.startNode.compareTo(b.slot.startNode);
    if (byStart != 0) return byStart;
    return SlotCellGroup.compareByName(a, b);
  });
  final picked = <GridCell>[];
  for (final g in ghosts) {
    if (picked.any((p) => _periodsOverlap(p, g))) continue;
    picked.add(g);
  }
  picked.sort((a, b) => a.slot.startNode.compareTo(b.slot.startNode));
  return [
    ..._clusters(active),
    for (final g in picked) SlotCellGroup([g]),
  ];
}

/// 「其他」行（item 7）：只放教务（jwxt）里没有排节次的课，手动课与日程不进来
/// （不在节次内的日程仍是表头圆点）。周次只认 weeksLabel 里读得出的「a-b周」「a周」
/// （可带单/双）；读不出或为空时每周都显示。
List<Course> otherCoursesForWeek(TimetableController c, int week) => [
  for (final course in c.otherCourses())
    if (course.source == CourseSource.jwxt && otherCourseInWeek(course, week))
      course,
];

/// [course]（无节次课）在第 [week] 周是否显示，规则见 [otherCoursesForWeek]。
bool otherCourseInWeek(Course course, int week) {
  for (final s in course.slots) {
    if (s.weeksLabel.trim().isEmpty) return true;
    final weeks = parseOtherWeeksLabel(s.weeksLabel);
    if (weeks == null || weeks.contains(week)) return true;
  }
  return course.slots.isEmpty;
}

final _otherWeeksPartPattern = RegExp(
  r'^第?(\d+)(?:[-–~至](\d+))?周?(?:[(（]?([单双])周?[)）]?)?$',
);
final _otherWeeksSeparatorPattern = RegExp(r'[,，、;；\s]+');

/// 「1-16周」「2-17周(双)」「1-8,10-16周」「第3周」→ 周次集合；读不出返回 null。
Set<int>? parseOtherWeeksLabel(String label) {
  final out = <int>{};
  for (final part in label.trim().split(_otherWeeksSeparatorPattern)) {
    if (part.isEmpty) continue;
    final m = _otherWeeksPartPattern.firstMatch(part);
    if (m == null) return null;
    final a = int.parse(m[1]!);
    final b = m[2] == null ? a : int.parse(m[2]!);
    if (a < 1 || b < a || b > 60) return null;
    for (var w = a; w <= b; w++) {
      if (m[3] == '单' && w.isEven) continue;
      if (m[3] == '双' && w.isOdd) continue;
      out.add(w);
    }
  }
  return out.isEmpty ? null : out;
}

class _OtherCoursesRow extends StatelessWidget {
  const _OtherCoursesRow({
    required this.courses,
    required this.periodW,
    required this.onTap,
  });

  final List<Course> courses;
  final double periodW;
  final void Function(Course course) onTap;

  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    final bgSpec = TimetableBackgroundScope.maybeOf(context);
    final titleColor = bgSpec?.titleText ?? colors.titleText;
    final labelColor = bgSpec?.labelText ?? colors.labelText;
    final dividerColor = bgSpec?.divider ?? colors.divider;
    final chipColor = bgSpec != null && bgSpec.hasCustomBackground
        ? bgSpec.titleText.withValues(alpha: bgSpec.isDarkSurface ? 0.16 : 0.08)
        : colors.chipBg;
    return Container(
      key: const Key('week_grid_other_row'),
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: dividerColor, width: 0.5)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: periodW,
            child: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Center(
                child: Text(
                  '其他',
                  style: TimetableTheme.captionStyle(color: labelColor),
                ),
              ),
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final c in courses)
                    Semantics(
                      button: true,
                      excludeSemantics: true,
                      label: '其他课程，${c.displayName}',
                      child: Material(
                        color: chipColor,
                        shape: const StadiumBorder(),
                        child: InkWell(
                          key: ValueKey('other_course_${c.id}'),
                          customBorder: const StadiumBorder(),
                          onTap: () => onTap(c),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 32),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              child: Text(
                                c.displayName,
                                style: TimetableTheme.captionStyle(
                                  color: titleColor,
                                ),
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
        ],
      ),
    );
  }
}

/// 定位完成后保持描边与阴影，再淡出；只重绘强调层，不改变格子尺寸。
class _FocusedScheduleTarget extends StatefulWidget {
  const _FocusedScheduleTarget({
    required this.eventId,
    required this.radius,
    required this.child,
    this.scrollIntoView = true,
    required this.reveal,
    this.onRevealed,
  });

  final String eventId;
  final double radius;
  final Widget child;
  final bool scrollIntoView;
  final bool reveal;
  final VoidCallback? onRevealed;

  @override
  State<_FocusedScheduleTarget> createState() => _FocusedScheduleTargetState();
}

class _FocusedScheduleTargetState extends State<_FocusedScheduleTarget> {
  Timer? _holdTimer;
  bool _visible = false;
  bool _finished = false;
  int _revealGeneration = 0;

  @override
  void initState() {
    super.initState();
    _scheduleReveal();
  }

  @override
  void didUpdateWidget(covariant _FocusedScheduleTarget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.eventId != widget.eventId) {
      _holdTimer?.cancel();
      _visible = false;
      _finished = false;
      _scheduleReveal();
    }
  }

  void _scheduleReveal() {
    final generation = ++_revealGeneration;
    if (!widget.reveal) {
      _finished = true;
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || generation != _revealGeneration) return;
      widget.onRevealed?.call();
      final reduceMotion = MediaQuery.disableAnimationsOf(context);
      if (widget.scrollIntoView) {
        await Scrollable.ensureVisible(
          context,
          alignment: 0.35,
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 250),
          curve: Curves.easeOutCubic,
        );
      }
      if (!mounted || generation != _revealGeneration) return;
      setState(() => _visible = true);
      _holdTimer = Timer(const Duration(milliseconds: 1800), () {
        if (!mounted) return;
        setState(() {
          _visible = false;
          if (MediaQuery.disableAnimationsOf(context)) _finished = true;
        });
      });
    });
  }

  @override
  void dispose() {
    _holdTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    return Semantics(
      selected: _visible,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          widget.child,
          if (!_finished)
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _visible ? 1 : 0,
                  duration: MediaQuery.disableAnimationsOf(context)
                      ? Duration.zero
                      : const Duration(milliseconds: 350),
                  onEnd: () {
                    if (!_visible && mounted) {
                      setState(() => _finished = true);
                    }
                  },
                  child: DecoratedBox(
                    key: Key('schedule_focus_${widget.eventId}'),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(widget.radius),
                      border: Border.all(color: colors.accent, width: 2),
                      boxShadow: [
                        BoxShadow(
                          color: colors.accent.withValues(
                            alpha: colors.isDark ? 0.4 : 0.25,
                          ),
                          blurRadius: 10,
                          spreadRadius: 1,
                          blurStyle: BlurStyle.outer,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _DayHeader extends StatelessWidget {
  const _DayHeader({
    required this.label,
    required this.day,
    required this.isToday,
    this.isPast = false,
    this.headerTextSize = kDefaultHeaderTextSize,
    this.dotColor,
    this.swapped = false,
    this.weatherSkycon,
    required this.weatherIconWeight,
  });

  /// 这一天参与了整天调课：星期旁显示「调」（第 8 条）。
  final bool swapped;

  final String label;
  final int day;
  final bool isToday;

  /// 早于今天的历史日期：天气底纹略作弱化，与今日及未来区分。
  final bool isPast;

  /// 表头文字大小（sp）；来自 [TimetableSettings.headerTextSize]。
  final double headerTextSize;

  /// 非空：当天有不在节次内的日程，日期下画 4dp 圆点（EV-2）。
  final Color? dotColor;

  /// 非空：当天有完整逐日天气预报且课表天气开关开启，在角落叠极简线性底纹。
  final String? weatherSkycon;
  final WeatherIconWeight weatherIconWeight;

  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    final bgSpec = TimetableBackgroundScope.maybeOf(context);
    final isWakeup = bgSpec?.useWakeupStyle == true;
    final nonTodayAlpha = bgSpec?.nonTodayHeaderAlpha ?? 1.0;

    // 大字号下缩放而非溢出（表头高度固定，与网格对齐）。
    final Color labelColor;
    final Color dayColor;
    if (isWakeup) {
      labelColor = isToday
          ? bgSpec!.todayWeekdayText
          : bgSpec!.titleText.withValues(alpha: nonTodayAlpha);
      dayColor = isToday
          ? bgSpec.todayBadgeText
          : bgSpec.titleText.withValues(alpha: nonTodayAlpha);
    } else {
      labelColor = isToday
          ? (bgSpec?.todayWeekdayText ?? colors.accent)
          : (bgSpec?.labelText ?? colors.labelText);
      dayColor = isToday
          ? (bgSpec?.todayWeekdayText ?? colors.accent)
          : (bgSpec?.hint ?? colors.hint);
    }

    final Widget dayWidget = isWakeup && isToday
        ? Container(
            key: const Key('day_header_wakeup_today_badge'),
            margin: const EdgeInsets.only(top: 1),
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
            constraints: const BoxConstraints(minWidth: 20, minHeight: 17),
            decoration: BoxDecoration(
              color: bgSpec!.todayBadgeBg,
              borderRadius: BorderRadius.circular(4),
            ),
            alignment: Alignment.center,
            child: Text(
              '$day',
              style: TimetableTheme.microStyle(color: dayColor)
                  .copyWith(fontWeight: FontWeight.w700, height: 1.05),
            ),
          )
        : Text('$day', style: TimetableTheme.microStyle(color: dayColor));

    final child = Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: headerTextSize,
                    fontWeight: isWakeup && isToday
                        ? FontWeight.w700
                        : FontWeight.w500,
                    color: labelColor,
                    height: 1.1,
                  ),
                ),
                if (swapped)
                  Padding(
                    padding: const EdgeInsets.only(left: 1),
                    child: Text(
                      '调',
                      key: const Key('day_header_swap_badge'),
                      semanticsLabel: '已调课',
                      style: TimetableTheme.microStyle(color: colors.warning),
                    ),
                  ),
              ],
            ),
            dayWidget,
            if (dotColor case final c?)
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: SizedBox(
                  key: const Key('day_header_dot'),
                  width: 4,
                  height: 4,
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: c, shape: BoxShape.circle),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    final double weatherAlpha = isToday
        ? 0.28
        : isPast
        ? 0.16
        : 0.24;
    const watermarkScale = 0.7;
    const baseSize = 18.0;
    const watermarkSize = baseSize * watermarkScale;
    // 补回缩放减少的内部留白，固定图案的右下角。
    const insetDelta = (baseSize - watermarkSize) * WeatherIcon.insetFraction;
    final Widget content = weatherSkycon == null
        ? child
        : ClipRect(
            child: Stack(
              fit: StackFit.expand,
              children: [
                Positioned(
                  right: 2 + insetDelta,
                  bottom: 1 + insetDelta,
                  child: IgnorePointer(
                    child: ExcludeSemantics(
                      child: WeatherIcon(
                        key: const Key('day_header_weather_watermark'),
                        skycon: weatherSkycon!,
                        size: watermarkSize,
                        strokeWidth: weatherIconWeight.strokeWidth,
                        color: labelColor.withValues(alpha: weatherAlpha),
                      ),
                    ),
                  ),
                ),
                child,
              ],
            ),
          );
    if (!isToday || isWakeup) return content;
    final todayBoxBg = bgSpec != null && bgSpec.hasCustomBackground
        ? bgSpec.todayWeekdayText.withValues(alpha: 0.14)
        : colors.accentSoft;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
      decoration: BoxDecoration(
        color: todayBoxBg,
        borderRadius: BorderRadius.circular(TimetableTheme.todayHeaderRadius),
      ),
      clipBehavior: Clip.antiAlias,
      child: content,
    );
  }
}

class _PeriodLabel extends StatelessWidget {
  const _PeriodLabel({
    required this.node,
    required this.period,
    this.showTimes = true,
  });

  final int node;
  final PeriodTime? period;
  final bool showTimes;

  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    final bgSpec = TimetableBackgroundScope.maybeOf(context);
    final titleColor = bgSpec?.titleText ?? colors.titleText;
    final timeColor = bgSpec?.useWakeupStyle == true
        ? titleColor.withValues(alpha: bgSpec!.periodTimeAlpha)
        : (bgSpec?.hint ?? colors.hint);
    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '$node',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                height: 1.05,
                color: titleColor,
              ),
            ),
            if (showTimes && period != null)
              Text(
                '${period!.start}\n${period!.end}',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 9, height: 1.05, color: timeColor),
              ),
          ],
        ),
      ),
    );
  }
}

class _GridPainter extends CustomPainter {
  _GridPainter({
    required this.days,
    required this.nodes,
    required this.periodH,
    required this.dayW,
    required this.color,
  });

  final int days;
  final int nodes;
  final double periodH;
  final double dayW;

  /// 网格线颜色（随明暗取 [TimetableColors.divider]）。
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 0.5;
    for (var i = 0; i <= nodes; i++) {
      final y = i * periodH;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
    for (var i = 0; i <= days; i++) {
      final x = i * dayW;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _GridPainter oldDelegate) =>
      oldDelegate.days != days ||
      oldDelegate.nodes != nodes ||
      oldDelegate.periodH != periodH ||
      oldDelegate.dayW != dayW ||
      oldDelegate.color != color;
}
