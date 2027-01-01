import 'package:flutter/material.dart';

import '../../core/colors.dart';
import '../../core/navigation/app_navigation.dart';
import '../../core/pull_to_refresh.dart';
import '../../core/radii.dart';
import '../../core/refresh/refresh_feedback.dart';
import 'electricity_analytics.dart';
import 'electricity_controller.dart';
import 'electricity_format.dart';
import 'electricity_history_chart.dart';
import 'electricity_models.dart';
import 'electricity_stats_section.dart';
import 'room_picker_panel.dart';

/// 电费详情页：状态头 → 更换宿舍（原地展开三级下拉）→ 历史图表 → 周期 KPI → 历史明细表。
class ElectricityPage extends StatefulWidget {
  const ElectricityPage({super.key, this.controller});

  /// 宿主或测试可注入独立状态，默认与首页电费卡片共用全局实例。
  final ElectricityController? controller;

  @override
  State<ElectricityPage> createState() => _ElectricityPageState();
}

class _ElectricityPageState extends State<ElectricityPage> {
  late ElectricityController _controller;

  bool _pickerOpen = false;
  ElecHistoryRange _range = ElecHistoryRange.days7;
  ElecChartMode _chartMode = ElecChartMode.balance;
  int _periodOffset = 0;
  DateTime? _selectedDate;

  /// 受控历史记录状态：由控制器监听驱动按需读取，切宿舍时立即清空旧数据避免短暂串房间。
  List<ElecReading> _readings = const <ElecReading>[];
  bool _historyLoaded = false;
  ElecReading? _historyFor;
  String? _historyRoomKey;
  int _historyRequestId = 0;

  @override
  void initState() {
    super.initState();
    _controller = widget.controller ?? ElectricityController.instance;
    _controller.addListener(_onControllerChanged);
    _attachController();
  }

  @override
  void didUpdateWidget(covariant ElectricityPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.controller ?? ElectricityController.instance;
    if (!identical(next, _controller)) {
      _controller.removeListener(_onControllerChanged);
      _controller = next;
      _controller.addListener(_onControllerChanged);
      _periodOffset = 0;
      _selectedDate = null;
      _readings = const <ElecReading>[];
      _historyLoaded = false;
      _historyFor = null;
      _historyRoomKey = null;
      _historyRequestId++;
      _attachController();
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  void _attachController() {
    final target = _controller;
    // 未绑定宿舍时直接把选择面板打开，省一次点击。
    target.ensureStarted().then((_) {
      if (!mounted || !identical(target, _controller)) return;
      if (target.room == null && !_pickerOpen) {
        setState(() => _pickerOpen = true);
      }
      _syncHistory();
    });
    _syncHistory();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    _syncHistory();
  }

  void _syncHistory({bool force = false}) {
    final room = _controller.room;
    final roomKey = room?.key;
    final latest = _controller.latest;

    if (room == null) {
      if (_readings.isNotEmpty || _historyLoaded || _historyRoomKey != null) {
        _historyRequestId++;
        setState(() {
          _readings = const <ElecReading>[];
          _historyLoaded = false;
          _historyFor = null;
          _historyRoomKey = null;
        });
      }
      return;
    }

    final roomChanged = _historyRoomKey != roomKey;
    final latestChanged = !identical(_historyFor, latest);
    if (!force && !roomChanged && !latestChanged && _historyLoaded) {
      return;
    }

    final requestId = ++_historyRequestId;
    _historyRoomKey = roomKey;
    _historyFor = latest;
    if (roomChanged) {
      // 换宿舍立即清空旧宿舍历史，防止异步读盘期间图表与明细短暂展示旧宿舍数据。
      _readings = const <ElecReading>[];
      _historyLoaded = false;
    }

    final target = _controller;
    target.history().then((rows) {
      if (!mounted ||
          !identical(target, _controller) ||
          requestId != _historyRequestId) {
        return;
      }
      setState(() {
        _readings = rows;
        _historyLoaded = true;
      });
    });
  }

  Future<void> _handleRefresh() async {
    await refreshWithFeedback(context, _controller.refresh);
    if (!mounted) return;
    _syncHistory();
  }

  Future<void> _saveRoom(ElecRoom room) async {
    await refreshWithFeedback(context, () => _controller.bindRoom(room));
    if (!mounted) return;
    setState(() {
      _pickerOpen = false;
      _periodOffset = 0;
      _selectedDate = null;
    });
    _syncHistory();
  }

  void _onRangeChanged(ElecHistoryRange next) {
    if (next == _range && _periodOffset == 0) return;
    setState(() {
      _range = next;
      _periodOffset = 0;
      _selectedDate = null;
    });
  }

  void _onModeChanged(ElecChartMode next) {
    if (next == _chartMode) return;
    setState(() => _chartMode = next);
  }

  void _onPrevPeriod() {
    setState(() {
      _periodOffset += 1;
      _selectedDate = null;
    });
  }

  void _onNextPeriod() {
    if (_periodOffset <= 0) return;
    setState(() {
      _periodOffset -= 1;
      _selectedDate = null;
    });
  }

  void _onSelectDate(DateTime? date) {
    final normalized = date == null
        ? null
        : DateTime(date.year, date.month, date.day);
    if (_selectedDate == normalized) return;
    setState(() => _selectedDate = normalized);
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Scaffold(
      backgroundColor: palette.pageBg,
      appBar: AppBar(title: const Text('宿舍电费')),
      body: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          final c = _controller;
          return PullToRefresh(
            enabled: c.portalBound && c.room != null,
            onRefresh: _handleRefresh,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(
                16,
                12,
                16,
                24 + MediaQuery.paddingOf(context).bottom,
              ),
              children: [
                _StatusHeader(controller: c, onRefresh: _handleRefresh),
                const SizedBox(height: 12),
                _Card(
                  radius: AppRadii.of(context).settingsGroup,
                  child: Column(
                    children: [
                      _ActionRow(
                        icon: Icons.home_outlined,
                        label: c.room == null ? '绑定宿舍' : '更换宿舍',
                        hint: '从区域、楼栋、房间列表中选择',
                        expanded: _pickerOpen,
                        onTap: () => setState(() => _pickerOpen = !_pickerOpen),
                      ),
                      _Expandable(
                        expanded: _pickerOpen,
                        child: Column(
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(left: 16),
                              child: Divider(
                                height: 1,
                                color: palette.rowDivider,
                              ),
                            ),
                            RoomPickerPanel(
                              // 换 key 让每次展开都重新拉列表、重新预选。
                              key: ValueKey(_pickerOpen),
                              initial: c.room,
                              onSave: _saveRoom,
                              onCancel: () =>
                                  setState(() => _pickerOpen = false),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                if (c.room != null) ...[
                  const SizedBox(height: 12),
                  if (!_historyLoaded)
                    const _Card(
                      child: SizedBox(
                        height: 168,
                        child: Center(
                          child: SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ),
                      ),
                    )
                  else
                    Builder(
                      builder: (context) {
                        final analysis = analyzeElectricityHistory(
                          _readings,
                          range: _range,
                          periodOffset: _periodOffset,
                        );
                        final effectiveSelected = analysis
                            .rowForDate(_selectedDate)
                            ?.date;
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _Card(
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  16,
                                  12,
                                  16,
                                  14,
                                ),
                                child: ElectricityHistoryChart(
                                  analysis: analysis,
                                  mode: _chartMode,
                                  onModeChanged: _onModeChanged,
                                  onRangeChanged: _onRangeChanged,
                                  onPrevPeriod: _onPrevPeriod,
                                  onNextPeriod: _onNextPeriod,
                                  selectedDate: effectiveSelected,
                                  onSelectDate: _onSelectDate,
                                ),
                              ),
                            ),
                            if (analysis.summary.totalHistoryCount > 0) ...[
                              const SizedBox(height: 12),
                              ElectricityStatsSection(
                                analysis: analysis,
                                selectedDate: effectiveSelected,
                                onSelectDate: _onSelectDate,
                              ),
                            ],
                          ],
                        );
                      },
                    ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

// ==================== 子组件 ====================

class _StatusHeader extends StatelessWidget {
  const _StatusHeader({required this.controller, required this.onRefresh});

  final ElectricityController controller;
  final Future<void> Function() onRefresh;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final elec = ElecColors.of(palette);
    final c = controller;
    final room = c.room;
    final latest = c.latest;
    final scheme = Theme.of(context).colorScheme;

    if (!c.portalBound) {
      return _IconHeader(
        icon: Icons.link_off,
        color: palette.hint,
        title: '未绑定统一门户',
        subtitle: '电费查询需要门户身份，请先到「我的 → 统一门户」完成绑定。',
        onTap: () => AppNavigation.push(context, '/portal-bind'),
      );
    }
    if (room == null) {
      return _IconHeader(
        icon: Icons.home_outlined,
        color: palette.hint,
        title: '未绑定宿舍',
        subtitle: '选择区域、楼栋和房间后，首页会常驻显示剩余电量。',
      );
    }

    final valueColor = c.isOverdue
        ? elec.danger
        : c.isLow
        ? elec.warningText
        : palette.titleText;
    return _Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 8, 16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: elec.warning.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(Icons.bolt, color: elec.warning, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Text(
                          latest == null ? '--' : formatKwh(latest.kwh),
                          style: TextStyle(
                            fontSize: 28,
                            fontWeight: FontWeight.w700,
                            color: valueColor,
                            height: 1.1,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '度',
                          style: TextStyle(
                            fontSize: 13,
                            color: palette.labelText,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    room.displayName,
                    style: TextStyle(fontSize: 13, color: palette.labelText),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    c.error != null
                        ? c.error!
                        : latest == null
                        ? '尚未查询'
                        : '更新于 ${formatFullTime(latest.time)}',
                    style: TextStyle(
                      fontSize: 11,
                      color: c.error != null ? scheme.error : palette.hint,
                      height: 1.4,
                    ),
                  ),
                  if (c.isOverdue) ...[
                    const SizedBox(height: 4),
                    Text(
                      '已欠费，请尽快充值',
                      style: TextStyle(fontSize: 11, color: elec.danger),
                    ),
                  ] else if (c.isLow) ...[
                    const SizedBox(height: 4),
                    Text(
                      '电量不足，请及时充值',
                      style: TextStyle(fontSize: 11, color: elec.warningText),
                    ),
                  ],
                ],
              ),
            ),
            SizedBox(
              width: 40,
              height: 40,
              // 子页面是用户手动刷新：只在手动刷新期间显示加载动画（作者意见）。
              child: c.manualRefreshing
                  ? const Center(
                      child: SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : IconButton(
                      icon: const Icon(Icons.refresh),
                      tooltip: '刷新电费',
                      color: palette.accent,
                      onPressed: onRefresh,
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _IconHeader extends StatelessWidget {
  const _IconHeader({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    this.onTap,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return _Card(
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: color, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: palette.titleText,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 12,
                        color: palette.hint,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
              if (onTap != null)
                Icon(Icons.chevron_right, color: palette.chevron),
            ],
          ),
        ),
      ),
    );
  }
}

class _ActionRow extends StatelessWidget {
  const _ActionRow({
    required this.icon,
    required this.label,
    required this.hint,
    required this.expanded,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String hint;
  final bool expanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              Icon(icon, size: 20, color: palette.labelText),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: palette.titleText,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      hint,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: palette.hint),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              AnimatedRotation(
                turns: expanded ? 0.25 : 0,
                duration: const Duration(milliseconds: 250),
                curve: Curves.easeOutCubic,
                child: Icon(Icons.chevron_right, color: palette.chevron),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 高度从 0 展开的同时淡入；收起时随高度一起裁掉。
class _Expandable extends StatefulWidget {
  const _Expandable({required this.expanded, required this.child});

  final bool expanded;
  final Widget child;

  @override
  State<_Expandable> createState() => _ExpandableState();
}

class _ExpandableState extends State<_Expandable>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 320),
  );
  late final CurvedAnimation _fade = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOut,
  );

  @override
  void initState() {
    super.initState();
    if (widget.expanded) _controller.forward(from: 0);
  }

  @override
  void didUpdateWidget(covariant _Expandable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.expanded && !oldWidget.expanded) {
      _controller.forward(from: 0);
    } else if (!widget.expanded && oldWidget.expanded) {
      _controller.reset();
    }
  }

  @override
  void dispose() {
    _fade.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedSize(
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: widget.expanded
          ? FadeTransition(opacity: _fade, child: widget.child)
          : const SizedBox(width: double.infinity),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child, this.radius});

  final Widget child;
  final double? radius;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppPalette.of(context).surface,
      borderRadius: BorderRadius.circular(radius ?? AppRadii.of(context).card),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}
