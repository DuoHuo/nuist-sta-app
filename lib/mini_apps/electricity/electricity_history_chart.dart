import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../../core/colors.dart';
import 'electricity_analytics.dart';
import 'electricity_controller.dart';
import 'electricity_format.dart';

const double _kChartHeight = 156;
const double _kEmptyChartHeight = 132;
const Duration _kChartDataDuration = Duration(milliseconds: 260);
const Duration _kTooltipMotionDuration = Duration(milliseconds: 160);

/// 历史电量图表区块：支持「余额走势 / 每日耗电」切换、「7天 / 30天 / 全部」范围切换、
/// 周期翻页、全垂直区域灵敏点击/滑动吸附，以及手离开后持久停留的数据浮窗。
class ElectricityHistoryChart extends StatelessWidget {
  const ElectricityHistoryChart({
    super.key,
    required this.analysis,
    required this.mode,
    required this.onModeChanged,
    required this.onRangeChanged,
    required this.onPrevPeriod,
    required this.onNextPeriod,
    required this.selectedDate,
    required this.onSelectDate,
  });

  /// 当前窗口分析结果。
  final ElecHistoryAnalysis analysis;

  /// 当前图表模式（余额折线 / 日耗电柱状图）。
  final ElecChartMode mode;

  /// 切换图表模式回调。
  final ValueChanged<ElecChartMode> onModeChanged;

  /// 切换时间范围回调。
  final ValueChanged<ElecHistoryRange> onRangeChanged;

  /// 翻至上一周期（更早）。
  final VoidCallback onPrevPeriod;

  /// 翻至下一周期（更新）。
  final VoidCallback onNextPeriod;

  /// 当前选中日期（为 null 时不显示数据浮窗）。
  final DateTime? selectedDate;

  /// 点击或滑动吸附选中某天时的回调；传 null 表示收起浮窗。
  final ValueChanged<DateTime?> onSelectDate;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final elec = ElecColors.of(palette);
    final summary = analysis.summary;
    final selectedRow = analysis.rowForDate(selectedDate);
    final showPager =
        analysis.range != ElecHistoryRange.all &&
        (summary.hasEarlierHistory || summary.hasNewerHistory);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ControlBar(
          mode: mode,
          range: analysis.range,
          onModeChanged: onModeChanged,
          onRangeChanged: onRangeChanged,
        ),
        if (showPager) ...[
          const SizedBox(height: 6),
          _PeriodPager(
            windowStart: analysis.windowStart,
            windowEnd: analysis.windowEnd,
            hasEarlier: summary.hasEarlierHistory,
            hasNewer: summary.hasNewerHistory,
            onPrev: onPrevPeriod,
            onNext: onNextPeriod,
          ),
        ],
        const SizedBox(height: 10),
        if (summary.totalHistoryCount == 0)
          const _EmptyChartState(message: '暂无记录，刷新后再来看')
        else if (analysis.dailyRows.isEmpty)
          _EmptyChartState(
            message: '当前区间暂无记录',
            actionLabel: '查看全部',
            onAction: () => onRangeChanged(ElecHistoryRange.all),
          )
        else ...[
          SizedBox(
            height: _kChartHeight,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 180),
              switchInCurve: Curves.easeOutCubic,
              // 只渲染当前图表做轻量淡入，避免旧新两张图表与浮窗叠层交叉淡出产生重影。
              layoutBuilder: (currentChild, _) =>
                  currentChild ?? const SizedBox.shrink(),
              child: KeyedSubtree(
                key: ValueKey(mode),
                child: mode == ElecChartMode.balance
                    ? _BalanceLineChart(
                        analysis: analysis,
                        selectedRow: selectedRow,
                        palette: palette,
                        elec: elec,
                        onSelectDate: onSelectDate,
                      )
                    : _DailyUsageBarChart(
                        analysis: analysis,
                        selectedRow: selectedRow,
                        palette: palette,
                        onSelectDate: onSelectDate,
                      ),
              ),
            ),
          ),
          _ChartLegend(analysis: analysis, mode: mode),
          if (analysis.dailyRows.length == 1) ...[
            const SizedBox(height: 6),
            Text(
              '继续记录几天后将自动生成趋势',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11, color: palette.hint),
            ),
          ],
        ],
      ],
    );
  }
}

// ==================== 顶栏与翻页 ====================

class _ControlBar extends StatelessWidget {
  const _ControlBar({
    required this.mode,
    required this.range,
    required this.onModeChanged,
    required this.onRangeChanged,
  });

  final ElecChartMode mode;
  final ElecHistoryRange range;
  final ValueChanged<ElecChartMode> onModeChanged;
  final ValueChanged<ElecHistoryRange> onRangeChanged;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: _SegmentedPill<ElecChartMode>(
            value: mode,
            items: ElecChartMode.values,
            labelOf: (m) => m.label,
            onChanged: onModeChanged,
          ),
        ),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerRight,
          child: _SegmentedPill<ElecHistoryRange>(
            value: range,
            items: ElecHistoryRange.values,
            labelOf: (r) => r.label,
            onChanged: onRangeChanged,
          ),
        ),
      ],
    );
  }
}

class _SegmentedPill<T> extends StatefulWidget {
  const _SegmentedPill({
    required this.value,
    required this.items,
    required this.labelOf,
    required this.onChanged,
  });

  final T value;
  final List<T> items;
  final String Function(T) labelOf;
  final ValueChanged<T> onChanged;

  @override
  State<_SegmentedPill<T>> createState() => _SegmentedPillState<T>();
}

class _SegmentedPillState<T> extends State<_SegmentedPill<T>>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
    value: 1.0,
  );
  late final CurvedAnimation _curve = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
  );
  late double _beginPos;
  late double _endPos;

  int _selectedIndexOf(List<T> items, T value) {
    final index = items.indexOf(value);
    return index >= 0 ? index : 0;
  }

  double get _currentPos {
    if (!_controller.isAnimating) return _endPos;
    return _beginPos + (_endPos - _beginPos) * _curve.value;
  }

  @override
  void initState() {
    super.initState();
    final initial = _selectedIndexOf(widget.items, widget.value).toDouble();
    _beginPos = initial;
    _endPos = initial;
  }

  @override
  void didUpdateWidget(covariant _SegmentedPill<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = _selectedIndexOf(widget.items, widget.value).toDouble();
    if (widget.items.length != oldWidget.items.length) {
      _controller.stop();
      _beginPos = next;
      _endPos = next;
      _controller.value = 1.0;
    } else if (next != _endPos) {
      _beginPos = _currentPos;
      _endPos = next;
      _controller.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _curve.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final row = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final item in widget.items)
          _segment(item, item == widget.value, palette),
      ],
    );
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: palette.pageBg,
        borderRadius: BorderRadius.circular(8),
      ),
      // 始终只绘制单个实色滑块在各选项间平移动画，
      // 避免多按钮各自向 Colors.transparent 渐变产生发灰和高亮残影。
      child: AnimatedBuilder(
        animation: _curve,
        child: row,
        builder: (context, child) => _SlidingPillIndicator(
          position: _currentPos,
          color: palette.surface,
          radius: 6,
          child: child,
        ),
      ),
    );
  }

  Widget _segment(T item, bool selected, AppPalette palette) {
    return GestureDetector(
      onTap: () => widget.onChanged(item),
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Text(
          widget.labelOf(item),
          softWrap: false,
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            color: selected ? palette.titleText : palette.hint,
          ),
        ),
      ),
    );
  }
}

class _SlidingPillIndicator extends SingleChildRenderObjectWidget {
  const _SlidingPillIndicator({
    required this.position,
    required this.color,
    required this.radius,
    super.child,
  });

  final double position;
  final Color color;
  final double radius;

  @override
  _RenderSlidingPill createRenderObject(BuildContext context) =>
      _RenderSlidingPill(position, color, radius);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderSlidingPill renderObject,
  ) {
    renderObject
      ..position = position
      ..color = color
      ..radius = radius;
  }
}

class _RenderSlidingPill extends RenderProxyBox {
  _RenderSlidingPill(this._position, this._color, this._radius);

  double _position;
  Color _color;
  double _radius;

  set position(double value) {
    if (_position == value) return;
    _position = value;
    markNeedsPaint();
  }

  set color(Color value) {
    if (_color == value) return;
    _color = value;
    markNeedsPaint();
  }

  set radius(double value) {
    if (_radius == value) return;
    _radius = value;
    markNeedsPaint();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final row = child;
    if (row != null) {
      final rects = <Rect>[];
      row.visitChildren((grandChild) {
        if (grandChild is RenderBox) {
          final pd = grandChild.parentData;
          if (pd is BoxParentData) {
            rects.add((offset + pd.offset) & grandChild.size);
          }
        }
      });
      if (rects.isNotEmpty) {
        final clamped = _position.clamp(0.0, (rects.length - 1).toDouble());
        final low = clamped.floor();
        final high = clamped.ceil();
        final rect = low == high
            ? rects[low]
            : Rect.lerp(rects[low], rects[high], clamped - low)!;
        final paint = Paint()
          ..color = _color
          ..style = PaintingStyle.fill;
        context.canvas.drawRRect(
          RRect.fromRectAndRadius(rect, Radius.circular(_radius)),
          paint,
        );
      }
    }
    super.paint(context, offset);
  }
}

class _PeriodPager extends StatelessWidget {
  const _PeriodPager({
    required this.windowStart,
    required this.windowEnd,
    required this.hasEarlier,
    required this.hasNewer,
    required this.onPrev,
    required this.onNext,
  });

  final DateTime windowStart;
  final DateTime windowEnd;
  final bool hasEarlier;
  final bool hasNewer;
  final VoidCallback onPrev;
  final VoidCallback onNext;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final crossYear = windowStart.year != windowEnd.year;
    final rangeText = crossYear
        ? '${_formatYmd(windowStart)} ~ ${_formatYmd(windowEnd)}'
        : '${formatMonthDay(windowStart)} ~ ${formatMonthDay(windowEnd)}';

    return Row(
      children: [
        _PagerButton(
          icon: Icons.chevron_left,
          tooltip: '上一周期',
          enabled: hasEarlier,
          onTap: onPrev,
        ),
        Expanded(
          child: Text(
            rangeText,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              color: palette.labelText,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
        _PagerButton(
          icon: Icons.chevron_right,
          tooltip: '下一周期',
          enabled: hasNewer,
          onTap: onNext,
        ),
      ],
    );
  }
}

class _PagerButton extends StatelessWidget {
  const _PagerButton({
    required this.icon,
    required this.tooltip,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return IconButton(
      tooltip: tooltip,
      onPressed: enabled ? onTap : null,
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
      icon: Icon(
        icon,
        size: 18,
        color: enabled ? palette.labelText : palette.chevron,
      ),
    );
  }
}

// ==================== 交互层与跟随数据浮窗 ====================

class _ChartInteractionOverlay extends StatefulWidget {
  const _ChartInteractionOverlay({
    required this.mode,
    required this.crossesYear,
    required this.selectedRow,
    required this.leftReserved,
    required this.bottomReserved,
    required this.anchorFractionX,
    required this.anchorFractionY,
    required this.rowAtFractionX,
    required this.onSelectDate,
    required this.child,
  });

  final ElecChartMode mode;
  final bool crossesYear;
  final ElecDailyRow? selectedRow;
  final double leftReserved;
  final double bottomReserved;

  /// 选中点在绘图区内的归一化水平位置 [0, 1]。
  final double? anchorFractionX;

  /// 选中点在绘图区内的归一化垂直位置 [0, 1]（0 为底部，1 为顶部）。
  final double? anchorFractionY;

  /// 根据绘图区归一化水平位置 t ∈ [0, 1] 吸附到最近有记录的自然日。
  final ElecDailyRow? Function(double fractionX) rowAtFractionX;
  final ValueChanged<DateTime?> onSelectDate;
  final Widget child;

  @override
  State<_ChartInteractionOverlay> createState() =>
      _ChartInteractionOverlayState();
}

class _ChartInteractionOverlayState extends State<_ChartInteractionOverlay> {
  bool _toggleOffOnTap = false;
  bool _wasVisible = false;
  double? _lastBubbleLeft;
  double? _lastSlotTop;
  double? _lastSlotBottom;
  bool _lastPlaceAbove = true;
  double _lastAlignX = 0;

  @override
  void didUpdateWidget(covariant _ChartInteractionOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    _wasVisible =
        oldWidget.selectedRow != null &&
        oldWidget.anchorFractionX != null &&
        oldWidget.anchorFractionY != null;
  }

  ElecDailyRow? _hitByLocalDx(double localDx, double totalWidth) {
    final plotWidth = math.max(1.0, totalWidth - widget.leftReserved);
    final fractionX = ((localDx - widget.leftReserved) / plotWidth).clamp(
      0.0,
      1.0,
    );
    return widget.rowAtFractionX(fractionX);
  }

  void _handleTapDown(TapDownDetails details, double totalWidth) {
    final hit = _hitByLocalDx(details.localPosition.dx, totalWidth);
    if (hit == null) {
      _toggleOffOnTap = false;
      return;
    }
    if (widget.selectedRow != null && hit.date == widget.selectedRow!.date) {
      // 仅在确认是一次轻点（而非紧接着横滑）时才收起浮窗，避免拖拽起步闪烁。
      _toggleOffOnTap = true;
      return;
    }
    _toggleOffOnTap = false;
    HapticFeedback.selectionClick();
    widget.onSelectDate(hit.date);
  }

  void _handleTap() {
    if (!_toggleOffOnTap) return;
    _toggleOffOnTap = false;
    HapticFeedback.selectionClick();
    widget.onSelectDate(null);
  }

  void _handleDrag(double localDx, double totalWidth) {
    _toggleOffOnTap = false;
    final hit = _hitByLocalDx(localDx, totalWidth);
    if (hit == null) return;
    if (widget.selectedRow == null || hit.date != widget.selectedRow!.date) {
      HapticFeedback.selectionClick();
      widget.onSelectDate(hit.date);
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final totalWidth = constraints.maxWidth;
        final totalHeight = constraints.maxHeight;
        final plotWidth = math.max(1.0, totalWidth - widget.leftReserved);
        final plotHeight = math.max(1.0, totalHeight - widget.bottomReserved);

        final row = widget.selectedRow;
        final hasTooltip =
            row != null &&
            widget.anchorFractionX != null &&
            widget.anchorFractionY != null;

        final maxBubbleWidth = math.min(
          204.0,
          math.max(120.0, totalWidth - 8.0),
        );

        double bubbleLeft;
        double slotTop;
        double slotBottom;
        bool placeAbove;
        double alignX;
        if (hasTooltip) {
          final anchorX =
              widget.leftReserved +
              widget.anchorFractionX!.clamp(0.0, 1.0) * plotWidth;
          final pointY =
              (1.0 - widget.anchorFractionY!.clamp(0.0, 1.0)) * plotHeight;
          // 点在下半区（或单天居中）且上方空间充足时以点上方 10px 为底边精确锚定；
          // 否则避让至点下方 12px，避免压住数据点或被顶部裁切。
          placeAbove = pointY >= math.max(plotHeight * 0.48, 60.0);
          if (placeAbove) {
            slotTop = 0.0;
            slotBottom = (totalHeight - (pointY - 10)).clamp(
              0.0,
              math.max(0.0, totalHeight - 36),
            );
          } else {
            slotTop = (pointY + 12).clamp(0.0, math.max(0.0, totalHeight - 52));
            slotBottom = 0.0;
          }
          bubbleLeft = (anchorX - maxBubbleWidth / 2).clamp(
            4.0,
            math.max(4.0, totalWidth - maxBubbleWidth - 4.0),
          );
          alignX = maxBubbleWidth <= 0
              ? 0.0
              : (((anchorX - bubbleLeft) / maxBubbleWidth) * 2 - 1).clamp(
                  -1.0,
                  1.0,
                );
          _lastBubbleLeft = bubbleLeft;
          _lastSlotTop = slotTop;
          _lastSlotBottom = slotBottom;
          _lastPlaceAbove = placeAbove;
          _lastAlignX = alignX;
        } else {
          // 隐藏淡出期间保持上次坐标原地收起，不漂回画布中央。
          bubbleLeft = (_lastBubbleLeft ?? 4.0).clamp(
            4.0,
            math.max(4.0, totalWidth - maxBubbleWidth - 4.0),
          );
          slotTop = _lastSlotTop ?? 0.0;
          slotBottom = _lastSlotBottom ?? 0.0;
          placeAbove = _lastPlaceAbove;
          alignX = _lastAlignX;
        }

        // 首次从隐藏变为显示时直接原地弹出；在不同点之间切换时才做位置平滑跟随。
        final positionDuration = hasTooltip && _wasVisible
            ? _kTooltipMotionDuration
            : Duration.zero;
        final tooltipMedia = MediaQuery.of(context).copyWith(
          textScaler: MediaQuery.textScalerOf(context)
              .clamp(minScaleFactor: 1.0, maxScaleFactor: 1.35),
        );

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          // 按下瞬间即响应，且整个垂直区域全通；不注册纵向拖拽以免抢占页面滚动。
          onTapDown: (details) => _handleTapDown(details, totalWidth),
          onTap: _handleTap,
          onTapCancel: () => _toggleOffOnTap = false,
          onHorizontalDragStart: (details) =>
              _handleDrag(details.localPosition.dx, totalWidth),
          onHorizontalDragUpdate: (details) =>
              _handleDrag(details.localPosition.dx, totalWidth),
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(child: widget.child),
              AnimatedPositioned(
                duration: positionDuration,
                curve: Curves.easeOutCubic,
                left: bubbleLeft,
                top: slotTop,
                bottom: slotBottom,
                width: maxBubbleWidth,
                child: IgnorePointer(
                  child: MediaQuery(
                    data: tooltipMedia,
                    child: Align(
                      alignment: Alignment(alignX, placeAbove ? 1.0 : -1.0),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment(alignX, placeAbove ? 1.0 : -1.0),
                        child: ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: maxBubbleWidth),
                          child: AnimatedSwitcher(
                            duration: _kTooltipMotionDuration,
                            switchInCurve: Curves.easeOutCubic,
                            switchOutCurve: Curves.easeInCubic,
                            transitionBuilder: (child, animation) =>
                                FadeTransition(
                                  opacity: animation,
                                  child: ScaleTransition(
                                    scale: Tween<double>(
                                      begin: 0.94,
                                      end: 1.0,
                                    ).animate(animation),
                                    child: child,
                                  ),
                                ),
                            child: hasTooltip
                                ? _FloatingDataTooltip(
                                    key: const ValueKey('visible'),
                                    row: row,
                                    mode: widget.mode,
                                    crossesYear: widget.crossesYear,
                                  )
                                : const SizedBox.shrink(
                                    key: ValueKey('hidden'),
                                  ),
                          ),
                        ),
                      ),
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
}

class _FloatingDataTooltip extends StatelessWidget {
  const _FloatingDataTooltip({
    super.key,
    required this.row,
    required this.mode,
    required this.crossesYear,
  });

  final ElecDailyRow row;
  final ElecChartMode mode;
  final bool crossesYear;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final elec = ElecColors.of(palette);
    final isDark = palette.isDark;
    final datePrefix = crossesYear
        ? _formatYmd(row.date)
        : formatMonthDay(row.date);
    final weekday = formatWeekdayShort(row.date);
    final header = mode == ElecChartMode.balance
        ? '$datePrefix $weekday ${formatTimeHm(row.lastTime)}'
        : '$datePrefix $weekday';

    final String primaryText;
    final Color primaryColor;
    final String secondaryText;
    final Color secondaryColor;

    if (mode == ElecChartMode.balance) {
      primaryText = '剩余 ${formatKwh(row.endKwh)} 度';
      primaryColor = row.endKwh < 0
          ? elec.danger
          : row.endKwh < ElectricityController.lowKwhThreshold
          ? elec.warningText
          : palette.titleText;
      if (row.hasRecharge && row.consumedKwh > kElecDeltaEpsilon) {
        secondaryText =
            '充 +${formatKwh(row.rechargeKwh)} · 耗 ${formatKwh(row.consumedKwh)}';
        secondaryColor = palette.success;
      } else if (row.hasRecharge) {
        secondaryText = '充值 +${formatKwh(row.rechargeKwh)} 度';
        secondaryColor = palette.success;
      } else if (row.delta != null) {
        final spanNote = row.isMultiDaySpan ? '（跨${row.spanDays}天）' : '';
        secondaryText = '${formatSignedKwh(row.delta!)} 度$spanNote';
        secondaryColor = palette.labelText;
      } else {
        secondaryText = '首条记录';
        secondaryColor = palette.hint;
      }
    } else {
      final barUsage = row.dailyBarUsage;
      if (barUsage != null && row.isMultiDayUsageSpan) {
        primaryText = '${row.spanDays}天日均 ${formatKwh(barUsage)} 度';
        primaryColor = palette.accent;
        secondaryText = '合计 ${formatKwh(row.consumedKwh)} 度';
        secondaryColor = palette.labelText;
      } else if (barUsage != null) {
        primaryText = '耗电 ${formatKwh(row.consumedKwh)} 度';
        primaryColor = palette.titleText;
        if (row.hasRecharge) {
          secondaryText = '含充值 +${formatKwh(row.rechargeKwh)} 度';
          secondaryColor = palette.success;
        } else {
          secondaryText = '剩余 ${formatKwh(row.endKwh)} 度';
          secondaryColor = palette.hint;
        }
      } else if (row.hasRecharge) {
        primaryText = '含充值 +${formatKwh(row.rechargeKwh)} 度';
        primaryColor = palette.success;
        secondaryText = '剩余 ${formatKwh(row.endKwh)} 度';
        secondaryColor = palette.labelText;
      } else {
        primaryText = '暂无对比耗电';
        primaryColor = palette.hint;
        secondaryText = '剩余 ${formatKwh(row.endKwh)} 度';
        secondaryColor = palette.hint;
      }
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isDark
              ? palette.rowDivider
              : palette.accent.withValues(alpha: 0.18),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.36 : 0.08),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            header,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 10.5,
              color: palette.hint,
              height: 1.2,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 2),
          Wrap(
            spacing: 6,
            runSpacing: 1,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                primaryText,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: primaryColor,
                  height: 1.25,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              Text(
                secondaryText,
                style: TextStyle(
                  fontSize: 10.5,
                  color: secondaryColor,
                  height: 1.25,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ==================== 余额折线图 ====================

class _BalanceLineChart extends StatelessWidget {
  const _BalanceLineChart({
    required this.analysis,
    required this.selectedRow,
    required this.palette,
    required this.elec,
    required this.onSelectDate,
  });

  final ElecHistoryAnalysis analysis;
  final ElecDailyRow? selectedRow;
  final AppPalette palette;
  final ElecColors elec;
  final ValueChanged<DateTime?> onSelectDate;

  @override
  Widget build(BuildContext context) {
    final rows = analysis.dailyRows;
    final dayCount = analysis.chartDayCount;
    final crossesYear =
        analysis.chartStartDay.year != analysis.chartEndDay.year;

    int dayIndex(DateTime d) =>
        elecCalendarDaysBetween(analysis.chartStartDay, d);

    var dataMin = rows.first.endKwh;
    var dataMax = rows.first.endKwh;
    for (final row in rows) {
      if (row.endKwh < dataMin) dataMin = row.endKwh;
      if (row.endKwh > dataMax) dataMax = row.endKwh;
    }

    final yScale = computeNiceYAxis(dataMin, dataMax, targetTicks: 4);
    final leftReserved = _yAxisReservedSize(context, yScale.ticks);
    final bottomReserved = _xAxisReservedSize(context);
    final labelIndices = _pickEvenIndices(
      dayCount,
      maxLabels: _maxXAxisLabels(context, crossesYear: crossesYear),
    );

    const threshold = ElectricityController.lowKwhThreshold;
    final showThreshold = threshold > yScale.minY && threshold < yScale.maxY;

    final selectedX = selectedRow == null
        ? null
        : dayIndex(selectedRow!.date).toDouble();
    final ySpan = math.max(1e-6, yScale.maxY - yScale.minY);
    final anchorFractionX = selectedX == null
        ? null
        : ((selectedX + 0.5) / dayCount).clamp(0.0, 1.0);
    final anchorFractionY = selectedRow == null
        ? null
        : ((selectedRow!.endKwh - yScale.minY) / ySpan).clamp(0.0, 1.0);

    final lineBars = <LineChartBarData>[];
    for (final segment in analysis.lineSegments) {
      if (segment.points.length < 2) continue;
      final spots = [
        for (final row in segment.points)
          FlSpot(dayIndex(row.date).toDouble(), row.endKwh),
      ];
      switch (segment.kind) {
        case ElecSegmentKind.normal:
          lineBars.add(
            LineChartBarData(
              spots: spots,
              color: palette.accent,
              barWidth: 2,
              isCurved: false,
              dotData: const FlDotData(show: false),
              belowBarData: BarAreaData(
                show: true,
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    palette.accent.withValues(alpha: 0.16),
                    palette.accent.withValues(alpha: 0.0),
                  ],
                ),
              ),
            ),
          );
        case ElecSegmentKind.gap:
          lineBars.add(
            LineChartBarData(
              spots: spots,
              color: palette.hint.withValues(alpha: 0.55),
              barWidth: 1.5,
              dashArray: [3, 3],
              isCurved: false,
              dotData: const FlDotData(show: false),
              belowBarData: BarAreaData(show: false),
            ),
          );
        case ElecSegmentKind.recharge:
          lineBars.add(
            LineChartBarData(
              spots: spots,
              color: palette.success,
              barWidth: 1.8,
              dashArray: [4, 3],
              isCurved: false,
              dotData: const FlDotData(show: false),
              belowBarData: BarAreaData(show: false),
            ),
          );
      }
    }

    // 独立散点层：每个有记录的自然日仅画一次圆点，缺失日不画点，充值日标绿点，选中日放大高亮。
    lineBars.add(
      LineChartBarData(
        spots: [
          for (final row in rows)
            FlSpot(dayIndex(row.date).toDouble(), row.endKwh),
        ],
        color: Colors.transparent,
        barWidth: 0,
        belowBarData: BarAreaData(show: false),
        dotData: FlDotData(
          show: true,
          getDotPainter: (spot, percent, barData, index) {
            final row = rows[index];
            final isSelected =
                selectedRow != null && row.date == selectedRow!.date;
            final baseColor = row.hasRecharge
                ? palette.success
                : palette.accent;
            if (isSelected) {
              return FlDotCirclePainter(
                radius: 5.0,
                color: baseColor,
                strokeWidth: 2.2,
                strokeColor: palette.surface,
              );
            }
            if (rows.length == 1) {
              return FlDotCirclePainter(
                radius: 4.8,
                color: palette.surface,
                strokeWidth: 2.2,
                strokeColor: baseColor,
              );
            }
            return FlDotCirclePainter(
              radius: row.hasRecharge ? 3.2 : 2.4,
              color: row.hasRecharge ? palette.success : palette.surface,
              strokeWidth: 1.5,
              strokeColor: baseColor,
            );
          },
        ),
      ),
    );

    return _ChartInteractionOverlay(
      mode: ElecChartMode.balance,
      crossesYear: crossesYear,
      selectedRow: selectedRow,
      leftReserved: leftReserved,
      bottomReserved: bottomReserved,
      anchorFractionX: anchorFractionX,
      anchorFractionY: anchorFractionY,
      rowAtFractionX: (fractionX) {
        if (rows.length == 1) return rows.first;
        final targetX = -0.5 + fractionX * dayCount;
        return _nearestRowByX(rows, (r) => dayIndex(r.date), targetX);
      },
      onSelectDate: onSelectDate,
      child: LineChart(
        LineChartData(
          minX: -0.5,
          maxX: dayCount - 0.5,
          minY: yScale.minY,
          maxY: yScale.maxY,
          clipData: const FlClipData.all(),
          gridData: FlGridData(
            drawVerticalLine: false,
            horizontalInterval: yScale.interval,
            getDrawingHorizontalLine: (_) =>
                FlLine(color: palette.rowDivider, strokeWidth: 1),
          ),
          borderData: FlBorderData(show: false),
          titlesData: FlTitlesData(
            topTitles: const AxisTitles(),
            rightTitles: const AxisTitles(),
            leftTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: leftReserved,
                interval: yScale.interval,
                getTitlesWidget: (value, meta) {
                  if (!_matchesTick(value, yScale)) {
                    return const SizedBox.shrink();
                  }
                  return SideTitleWidget(
                    meta: meta,
                    child: Text(
                      formatKwh(value),
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        fontSize: 10,
                        color: palette.hint,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  );
                },
              ),
            ),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: bottomReserved,
                interval: 1,
                minIncluded: false,
                maxIncluded: false,
                getTitlesWidget: (value, meta) {
                  final idx = value.round();
                  if ((value - idx).abs() > 0.01 ||
                      !labelIndices.contains(idx)) {
                    return const SizedBox.shrink();
                  }
                  final day = elecAddCalendarDays(analysis.chartStartDay, idx);
                  return SideTitleWidget(
                    meta: meta,
                    child: Text(
                      crossesYear ? _formatShortYmd(day) : formatMonthDay(day),
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        fontSize: 10,
                        color: palette.hint,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          extraLinesData: ExtraLinesData(
            horizontalLines: [
              if (showThreshold)
                HorizontalLine(
                  y: threshold,
                  color: elec.warning,
                  strokeWidth: 1,
                  dashArray: [4, 4],
                  label: HorizontalLineLabel(
                    show: true,
                    alignment: Alignment.topRight,
                    padding: const EdgeInsets.only(right: 4, bottom: 2),
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w500,
                      color: elec.warningText,
                    ),
                    labelResolver: (_) => '10度警戒',
                  ),
                ),
            ],
            verticalLines: [
              if (selectedX != null)
                VerticalLine(
                  x: selectedX,
                  color: palette.accent.withValues(alpha: 0.35),
                  strokeWidth: 1,
                  dashArray: [3, 3],
                ),
            ],
          ),
          lineBarsData: lineBars,
          lineTouchData: const LineTouchData(enabled: false),
        ),
        duration: _kChartDataDuration,
        curve: Curves.easeOutCubic,
      ),
    );
  }
}

// ==================== 每日耗电柱状图 ====================

class _DailyUsageBarChart extends StatelessWidget {
  const _DailyUsageBarChart({
    required this.analysis,
    required this.selectedRow,
    required this.palette,
    required this.onSelectDate,
  });

  final ElecHistoryAnalysis analysis;
  final ElecDailyRow? selectedRow;
  final AppPalette palette;
  final ValueChanged<DateTime?> onSelectDate;

  @override
  Widget build(BuildContext context) {
    final rows = analysis.dailyRows;
    final dayCount = analysis.chartDayCount;
    // 窗口超过 35 天（如「全部」长历史）时按有记录日紧凑排布，避免柱宽过窄难以点击。
    final useCalendarSlots = dayCount <= 35;
    final slotCount = useCalendarSlots ? dayCount : rows.length;
    final crossesYear =
        analysis.chartStartDay.year != analysis.chartEndDay.year;

    final rowByCalendarIndex = <int, ElecDailyRow>{
      for (final row in rows)
        elecCalendarDaysBetween(analysis.chartStartDay, row.date): row,
    };

    ElecDailyRow? rowAtSlot(int slot) =>
        useCalendarSlots ? rowByCalendarIndex[slot] : rows[slot];

    DateTime dateAtSlot(int slot) => useCalendarSlots
        ? elecAddCalendarDays(analysis.chartStartDay, slot)
        : rows[slot].date;

    int slotOfRow(ElecDailyRow row) => useCalendarSlots
        ? elecCalendarDaysBetween(analysis.chartStartDay, row.date)
        : rows.indexOf(row);

    var maxBarVal = 0.0;
    for (final row in rows) {
      final u = row.dailyBarUsage;
      if (u != null && u > maxBarVal) maxBarVal = u;
    }
    final yScale = computeNiceYAxis(
      0,
      maxBarVal,
      targetTicks: 4,
      clampMinToZero: true,
    );
    final leftReserved = _yAxisReservedSize(context, yScale.ticks);
    final bottomReserved = _xAxisReservedSize(context);
    final labelIndices = _pickEvenIndices(
      slotCount,
      maxLabels: _maxXAxisLabels(context, crossesYear: crossesYear),
    );
    final rodWidth = slotCount <= 7
        ? 14.0
        : slotCount <= 14
        ? 9.0
        : slotCount <= 31
        ? 5.0
        : math.max(3.0, math.min(12.0, 160.0 / slotCount));

    final groups = <BarChartGroupData>[];
    for (var i = 0; i < slotCount; i++) {
      final row = rowAtSlot(i);
      final isSelected =
          row != null && selectedRow != null && row.date == selectedRow!.date;
      final usage = row?.dailyBarUsage;
      final isRechargeOnly = row != null && row.hasRecharge && usage == null;
      final isMultiDay =
          row != null && row.isMultiDayUsageSpan && usage != null;

      final double toY;
      final Color rodColor;
      final BorderSide borderSide;

      if (usage != null && usage > 0) {
        toY = usage;
        if (isMultiDay) {
          rodColor = palette.accent.withValues(alpha: isSelected ? 0.58 : 0.28);
          borderSide = BorderSide(
            color: palette.accent,
            width: isSelected ? 1.5 : 1,
          );
        } else {
          rodColor = isSelected
              ? palette.accent
              : palette.accent.withValues(alpha: 0.72);
          borderSide = BorderSide.none;
        }
      } else if (isRechargeOnly) {
        // 纯充值日给一截绿色低柱标记，提示该日存在充值且方便点击查看详情。
        toY = yScale.maxY * 0.07;
        rodColor = palette.success.withValues(alpha: isSelected ? 0.92 : 0.55);
        borderSide = BorderSide.none;
      } else {
        toY = 0;
        rodColor = Colors.transparent;
        borderSide = BorderSide.none;
      }

      groups.add(
        BarChartGroupData(
          x: i,
          barRods: [
            BarChartRodData(
              toY: toY,
              width: rodWidth,
              color: rodColor,
              borderSide: borderSide,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(3),
              ),
              backDrawRodData: BackgroundBarChartRodData(
                show: isSelected,
                toY: yScale.maxY,
                color: palette.accent.withValues(alpha: 0.1),
              ),
            ),
          ],
        ),
      );
    }

    final ySpan = math.max(1e-6, yScale.maxY - yScale.minY);
    final double? anchorFractionX;
    final double? anchorFractionY;
    if (selectedRow != null) {
      final slot = slotOfRow(selectedRow!);
      anchorFractionX = ((slot + 0.5) / slotCount).clamp(0.0, 1.0);
      final usage = selectedRow!.dailyBarUsage;
      final barTopVal = usage != null && usage > 0
          ? usage
          : selectedRow!.hasRecharge
          ? yScale.maxY * 0.07
          : 0.0;
      anchorFractionY = ((barTopVal - yScale.minY) / ySpan).clamp(0.0, 1.0);
    } else {
      anchorFractionX = null;
      anchorFractionY = null;
    }

    return _ChartInteractionOverlay(
      mode: ElecChartMode.dailyUsage,
      crossesYear: crossesYear,
      selectedRow: selectedRow,
      leftReserved: leftReserved,
      bottomReserved: bottomReserved,
      anchorFractionX: anchorFractionX,
      anchorFractionY: anchorFractionY,
      rowAtFractionX: (fractionX) {
        if (rows.length == 1) return rows.first;
        final targetSlot = fractionX * slotCount - 0.5;
        return _nearestRowByX(rows, slotOfRow, targetSlot);
      },
      onSelectDate: onSelectDate,
      child: BarChart(
        BarChartData(
          minY: yScale.minY,
          maxY: yScale.maxY,
          alignment: BarChartAlignment.spaceAround,
          barGroups: groups,
          gridData: FlGridData(
            drawVerticalLine: false,
            horizontalInterval: yScale.interval,
            getDrawingHorizontalLine: (_) =>
                FlLine(color: palette.rowDivider, strokeWidth: 1),
          ),
          borderData: FlBorderData(show: false),
          titlesData: FlTitlesData(
            topTitles: const AxisTitles(),
            rightTitles: const AxisTitles(),
            leftTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: leftReserved,
                interval: yScale.interval,
                getTitlesWidget: (value, meta) {
                  if (!_matchesTick(value, yScale)) {
                    return const SizedBox.shrink();
                  }
                  return SideTitleWidget(
                    meta: meta,
                    child: Text(
                      formatKwh(value),
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        fontSize: 10,
                        color: palette.hint,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  );
                },
              ),
            ),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: bottomReserved,
                getTitlesWidget: (value, meta) {
                  final idx = value.round();
                  if (idx < 0 ||
                      idx >= slotCount ||
                      !labelIndices.contains(idx)) {
                    return const SizedBox.shrink();
                  }
                  final day = dateAtSlot(idx);
                  return SideTitleWidget(
                    meta: meta,
                    child: Text(
                      crossesYear ? _formatShortYmd(day) : formatMonthDay(day),
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        fontSize: 10,
                        color: palette.hint,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
          barTouchData: BarTouchData(enabled: false),
        ),
        duration: _kChartDataDuration,
        curve: Curves.easeOutCubic,
      ),
    );
  }
}

// ==================== 图例与空态 ====================

class _ChartLegend extends StatelessWidget {
  const _ChartLegend({required this.analysis, required this.mode});

  final ElecHistoryAnalysis analysis;
  final ElecChartMode mode;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final items = <Widget>[];
    if (mode == ElecChartMode.balance) {
      final hasGap = analysis.lineSegments.any(
        (s) => s.kind == ElecSegmentKind.gap,
      );
      final hasRecharge =
          analysis.lineSegments.any(
            (s) => s.kind == ElecSegmentKind.recharge,
          ) ||
          analysis.dailyRows.any((r) => r.hasRecharge);
      if (hasGap) {
        items.add(
          _LegendChip(
            color: palette.hint.withValues(alpha: 0.65),
            dashed: true,
            label: '缺失跨段',
          ),
        );
      }
      if (hasRecharge) {
        items.add(
          _LegendChip(color: palette.success, dashed: true, label: '充值回升'),
        );
      }
    } else {
      final hasMultiDay = analysis.dailyRows.any(
        (r) => r.isMultiDayUsageSpan && r.dailyBarUsage != null,
      );
      final hasRechargeOnly = analysis.dailyRows.any(
        (r) => r.hasRecharge && r.dailyBarUsage == null,
      );
      if (hasMultiDay) {
        items.add(
          _LegendChip(
            color: palette.accent.withValues(alpha: 0.35),
            borderColor: palette.accent,
            label: '跨天日均',
          ),
        );
      }
      if (hasRechargeOnly) {
        items.add(_LegendChip(color: palette.success, label: '含充值'));
      }
    }
    if (items.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Wrap(spacing: 12, runSpacing: 4, children: items),
    );
  }
}

class _LegendChip extends StatelessWidget {
  const _LegendChip({
    required this.color,
    required this.label,
    this.dashed = false,
    this.borderColor,
  });

  final Color color;
  final String label;
  final bool dashed;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (dashed)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(width: 5, height: 2, color: color),
              const SizedBox(width: 2),
              Container(width: 5, height: 2, color: color),
            ],
          )
        else
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(2),
              border: borderColor == null
                  ? null
                  : Border.all(color: borderColor!, width: 1),
            ),
          ),
        const SizedBox(width: 4),
        Text(label, style: TextStyle(fontSize: 10, color: palette.hint)),
      ],
    );
  }
}

class _EmptyChartState extends StatelessWidget {
  const _EmptyChartState({
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: _kEmptyChartHeight),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                message,
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: palette.hint),
              ),
              if (actionLabel != null && onAction != null) ...[
                const SizedBox(height: 6),
                TextButton(onPressed: onAction, child: Text(actionLabel!)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// ==================== 辅助函数 ====================

ElecDailyRow? _nearestRowByX(
  List<ElecDailyRow> rows,
  int Function(ElecDailyRow row) xOf,
  double targetX,
) {
  if (rows.isEmpty) return null;
  ElecDailyRow best = rows.first;
  var bestDist = (xOf(best) - targetX).abs();
  for (var i = 1; i < rows.length; i++) {
    final dist = (xOf(rows[i]) - targetX).abs();
    if (dist < bestDist) {
      bestDist = dist;
      best = rows[i];
    }
  }
  return best;
}

bool _matchesTick(double value, ElecYAxisScale scale) {
  final tol = scale.interval * 0.02;
  for (final t in scale.ticks) {
    if ((value - t).abs() <= tol) return true;
  }
  return false;
}

double _yAxisReservedSize(BuildContext context, List<double> ticks) {
  var maxLen = 2;
  for (final t in ticks) {
    final len = formatKwh(t).length;
    if (len > maxLen) maxLen = len;
  }
  final scale = MediaQuery.textScalerOf(context).scale(10) / 10;
  final raw = (maxLen * 7.2 + 12) * scale.clamp(1.0, 1.5);
  return raw.clamp(38.0, 72.0);
}

double _xAxisReservedSize(BuildContext context) {
  final scaled = MediaQuery.textScalerOf(context).scale(10);
  return (scaled + 14).clamp(24.0, 38.0);
}

int _maxXAxisLabels(BuildContext context, {required bool crossesYear}) {
  final scaled = MediaQuery.textScalerOf(context).scale(10);
  if (scaled >= 16) return 3;
  return crossesYear ? 4 : 5;
}

Set<int> _pickEvenIndices(int count, {required int maxLabels}) {
  if (count <= 0) return const {};
  if (count <= maxLabels) return {for (var i = 0; i < count; i++) i};
  final target = math.max(2, maxLabels);
  final result = <int>{0, count - 1};
  for (var i = 1; i < target - 1; i++) {
    final idx = ((count - 1) * i / (target - 1)).round();
    result.add(idx);
  }
  return result;
}

String _formatYmd(DateTime d) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)}';
}

String _formatShortYmd(DateTime d) {
  String two(int n) => n.toString().padLeft(2, '0');
  final yy = (d.year % 100).toString().padLeft(2, '0');
  return '$yy-${two(d.month)}-${two(d.day)}';
}
