import 'package:flutter/material.dart';

import '../../core/colors.dart';
import 'timetable_controller.dart';
import 'timetable_course_color.dart';
import 'timetable_course_detail_sheet.dart';
import 'timetable_models.dart';
import 'timetable_schedule_event_detail_sheet.dart';
import 'timetable_schedule_event_layout.dart';
import 'timetable_schedule_home_row.dart';
import 'timetable_theme.dart';

const _weekdayCn = ['一', '二', '三', '四', '五', '六', '日'];

/// 桌面端首页「今日课程」周内日程面板：按主课表的每周起始日排列 7 天，跨日后重新跟随今天。
class TimetableDesktopAgenda extends StatefulWidget {
  const TimetableDesktopAgenda({
    super.key,
    required this.mondayFirst,
    required this.snapshot,
    required this.controller,
    required this.open,
    required this.login,
  });

  final TodayViewSnapshot snapshot;
  final bool mondayFirst;
  final TimetableController controller;
  final VoidCallback open;
  final VoidCallback login;

  @override
  State<TimetableDesktopAgenda> createState() => _TimetableDesktopAgendaState();
}

class _TimetableDesktopAgendaState extends State<TimetableDesktopAgenda> {
  DateTime? _selected;

  @override
  void didUpdateWidget(TimetableDesktopAgenda oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.snapshot.today != widget.snapshot.today) _selected = null;
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final c = widget.controller;
    final snapshot = widget.snapshot;
    final today = snapshot.today;
    final offset = widget.mondayFirst ? today.weekday - 1 : today.weekday % 7;
    final days = List.generate(
      7,
      (i) => DateTime(today.year, today.month, today.day - offset + i),
    );
    final date = days.contains(_selected) ? _selected! : today;
    final entries = date == today
        ? snapshot.todayEntries
        : mergeHomeEntries(
            c,
            c.coursesOnDate(date, allowPendingWeek: true),
            c.scheduleEventsOn(date),
          );
    final next = date == today
        ? entries
              .where((e) => e.course?.status == TodayCourseStatus.upcoming)
              .firstOrNull
        : null;
    final empty = !snapshot.hasCourses && !snapshot.hasVisibleEvents;
    return Material(
      color: p.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: p.divider),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    date == today
                        ? '今日课程'
                        : '周${_weekdayCn[date.weekday - 1]}课程',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      color: p.titleText,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: widget.open,
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('查看课表'),
                      Icon(Icons.chevron_right, size: 16),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                for (final day in days)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: _dayButton(
                        day,
                        selected: day == date,
                        today: day == today,
                      ),
                    ),
                  ),
              ],
            ),
            Divider(height: 22, color: p.rowDivider),
            if (entries.isEmpty)
              _AgendaStatusLine(
                text: empty
                    ? (snapshot.portalBound ? '还没有课程，同步后自动显示' : '登录教务后自动显示今日课程')
                    : '当天没有课程或日程',
                actionLabel: empty && !snapshot.portalBound ? '去登录' : null,
                onAction: widget.login,
              ),
            for (final entry in entries)
              if (entry.course case final item?)
                _courseRow(item, date, next == entry)
              else
                InkWell(
                  onTap: () => showScheduleEventDetailSheet(
                    context,
                    event: entry.event!,
                    controller: c,
                  ),
                  child: ScheduleHomeRow(
                    controller: c,
                    event: entry.event!,
                    done:
                        date.isBefore(today) ||
                        (date == today && entry.isDone(snapshot.computedAt)),
                  ),
                ),
          ],
        ),
      ),
    );
  }

  Widget _dayButton(
    DateTime day, {
    required bool selected,
    required bool today,
  }) {
    final p = AppPalette.of(context);
    final color = selected
        ? Theme.of(context).colorScheme.onPrimary
        : today
        ? p.accent
        : p.titleText;
    final label = '周${_weekdayCn[day.weekday - 1]}';
    return Semantics(
      selected: selected,
      button: true,
      label: '${day.month}月${day.day}日 $label${today ? ' 今天' : ''}',
      excludeSemantics: true,
      onTap: () => setState(() => _selected = day),
      child: Material(
        color: selected
            ? p.accent
            : today
            ? p.accent.withValues(alpha: 0.09)
            : p.surface,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: () => setState(() => _selected = day),
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 7),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    today ? '今天' : label,
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                      fontSize: 12,
                      color: selected || today ? color : p.labelText,
                    ),
                  ),
                  Text(
                    '${day.day}',
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: color,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _courseRow(TodayCourseItem item, DateTime date, bool next) {
    final p = AppPalette.of(context);
    final c = widget.controller;
    final slot = item.slot;
    final clock = c.timeForSlot(item.course, slot, date: date);
    final done =
        date.isBefore(widget.snapshot.today) ||
        item.status == TodayCourseStatus.done;
    final active = item.status == TodayCourseStatus.ongoing;
    final status = done
        ? '已结束'
        : active
        ? '上课中'
        : next
        ? '下一节'
        : '待上课';
    final accent = coursePairFor(
      c,
      item.course,
      dark: Theme.of(context).brightness == Brightness.dark,
    ).fg;
    final caption = TextStyle(fontSize: 12, color: p.labelText);
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () {
        // 连堂和实验课可能拆段，详情编辑需回到原始课程格。
        final cell = c
            .cellsForDay(c.weekOfDate(date), date.weekday)
            .where(
              (cell) =>
                  cell.activeThisWeek &&
                  cell.course.id == item.course.id &&
                  cell.slot.startNode <= slot.startNode &&
                  cell.slot.endNode >= slot.startNode,
            )
            .firstOrNull;
        if (cell == null) {
          widget.open();
          return;
        }
        showCourseDetailSheet(context, cell: cell, controller: c);
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 9),
        child: Row(
          children: [
            SizedBox(
              width: MediaQuery.textScalerOf(context).scale(62),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    clock.start ?? '第${slot.startNode}节',
                    style: TextStyle(
                      color: p.titleText,
                      fontWeight: FontWeight.w600,
                      fontSize: 14,
                    ),
                  ),
                  Text(clock.end ?? '第${slot.endNode}节', style: caption),
                ],
              ),
            ),
            Expanded(
              child: Container(
                padding: const EdgeInsets.only(left: 12),
                decoration: BoxDecoration(
                  border: Border(left: BorderSide(color: accent, width: 4)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      courseDisplayName(course: item.course, slot: slot),
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: p.titleText,
                      ),
                    ),
                    if (slot.location.isNotEmpty)
                      Text(slot.location, style: caption),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            if (active || next)
              SchedulePill(text: status, color: next ? p.warning : p.accent)
            else
              Text(status, style: caption),
            const SizedBox(width: 10),
            Icon(Icons.chevron_right, size: 18, color: p.labelText),
          ],
        ),
      ),
    );
  }
}

class _AgendaStatusLine extends StatelessWidget {
  const _AgendaStatusLine({
    required this.text,
    this.actionLabel,
    this.onAction,
  });

  final String text;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    return Row(
      children: [
        Expanded(
          child: Text(
            text,
            style: TimetableTheme.bodyStyle(color: colors.hint),
          ),
        ),
        if (actionLabel != null && onAction != null)
          TextButton(
            onPressed: onAction,
            style: TextButton.styleFrom(
              foregroundColor: colors.accent,
              padding: EdgeInsets.zero,
              minimumSize: const Size(0, 32),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(actionLabel!),
          ),
      ],
    );
  }
}
