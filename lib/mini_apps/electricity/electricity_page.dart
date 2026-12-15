import 'package:flutter/material.dart';

import '../../core/refresh/refresh_feedback.dart';
import '../../core/navigation/app_navigation.dart';
import '../../core/colors.dart';
import 'electricity_controller.dart';
import 'electricity_format.dart';
import 'electricity_history_chart.dart';
import 'electricity_models.dart';
import 'room_picker_panel.dart';

/// 电费详情页：状态头 → 更换宿舍（原地展开三级下拉）→ 历史电量折线图。
class ElectricityPage extends StatefulWidget {
  const ElectricityPage({super.key});

  @override
  State<ElectricityPage> createState() => _ElectricityPageState();
}

class _ElectricityPageState extends State<ElectricityPage> {
  final _controller = ElectricityController.instance;

  bool _pickerOpen = false;
  int _rangeDays = 7;

  /// 历史记录按需读文件；最近一条记录变了（刷新或换宿舍）就重读。
  Future<List<ElecReading>>? _history;
  ElecReading? _historyFor;

  @override
  void initState() {
    super.initState();
    // 未绑定宿舍时直接把选择面板打开，省一次点击。
    _controller.ensureStarted().then((_) {
      if (mounted && _controller.room == null) {
        setState(() => _pickerOpen = true);
      }
    });
  }

  Future<List<ElecReading>> _loadHistory() {
    // 以最近一条记录为版本号：它变了说明有新数据落盘。
    if (_history == null || !identical(_historyFor, _controller.latest)) {
      _historyFor = _controller.latest;
      _history = _controller.history();
    }
    return _history!;
  }

  Future<void> _saveRoom(ElecRoom room) async {
    await refreshWithFeedback(context, () => _controller.bindRoom(room));
    if (!mounted) return;
    setState(() => _pickerOpen = false);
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
          return ListView(
            padding: EdgeInsets.fromLTRB(
              16,
              12,
              16,
              24 + MediaQuery.paddingOf(context).bottom,
            ),
            children: [
              _StatusHeader(controller: c),
              const SizedBox(height: 12),
              _Card(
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
                            onCancel: () => setState(() => _pickerOpen = false),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (c.room != null) ...[
                const SizedBox(height: 12),
                _Card(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              '历史电量',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: palette.titleText,
                              ),
                            ),
                            const Spacer(),
                            _RangeSelector(
                              value: _rangeDays,
                              onChanged: (d) => setState(() => _rangeDays = d),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        FutureBuilder<List<ElecReading>>(
                          future: _loadHistory(),
                          builder: (context, snapshot) =>
                              ElectricityHistoryChart(
                                readings: snapshot.data ?? const [],
                                days: _rangeDays,
                              ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

// ==================== 子组件 ====================

class _StatusHeader extends StatelessWidget {
  const _StatusHeader({required this.controller});

  final ElectricityController controller;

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
        ? elec.warning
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
                  Row(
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
                      style: TextStyle(fontSize: 11, color: elec.warning),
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
                      color: palette.accent,
                      onPressed: () => refreshWithFeedback(context, c.refresh),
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
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: SizedBox(
          height: 56,
          child: Row(
            children: [
              Icon(icon, size: 20, color: palette.labelText),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: palette.titleText,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    hint,
                    style: TextStyle(fontSize: 11, color: palette.hint),
                  ),
                ],
              ),
              const Spacer(),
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

class _RangeSelector extends StatelessWidget {
  const _RangeSelector({required this.value, required this.onChanged});

  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: palette.pageBg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final d in const [7, 30]) _segment(d, palette),
        ],
      ),
    );
  }

  Widget _segment(int days, AppPalette palette) {
    final selected = days == value;
    return GestureDetector(
      onTap: () => onChanged(days),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          // 选中的那一格是浮在 pageBg 槽里的小“卡片”，用 surface。
          color: selected ? palette.surface : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          '近 $days 天',
          style: TextStyle(
            fontSize: 11,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            color: selected ? palette.titleText : palette.hint,
          ),
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppPalette.of(context).surface,
        borderRadius: BorderRadius.circular(12),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}
