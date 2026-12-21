import 'package:flutter/material.dart';

import '../../core/navigation/app_navigation.dart';
import '../../core/colors.dart';
import 'timetable_course_detail_sheet.dart';
import 'timetable_schedule_event_detail_sheet.dart';
import 'timetable_schedule_home_row.dart';
import 'timetable_schedule_event_layout.dart';
import 'timetable_controller.dart';
import 'timetable_models.dart';
import 'timetable_theme.dart';
import 'timetable_week_layout.dart';
import 'timetable_course_color.dart';

const _weekdayCn = ['一', '二', '三', '四', '五', '六', '日'];

/// 标题行右侧箭头宽度（[_CardHeader] 与叠放的 [_RefreshButton] 共用同一数值）。
const double _chevronSize = 20;

/// 明天跨周（如今天周日）时附带周次：「明天（周一·第 7 周）」；否则「明天（周X）」。
String tomorrowLabel(DateTime tomorrow, DateTime? termStart) {
  final start = termStart;
  if (start == null) return tomorrowLabelForWeeks(tomorrow, null, null);
  final today = tomorrow.subtract(const Duration(days: 1));
  return tomorrowLabelForWeeks(
    tomorrow,
    teachingWeekOf(start, tomorrow),
    teachingWeekOf(start, today),
  );
}

/// 同 [tomorrowLabel]，周次由调用方给出（首页用 controller.actualWeek，未钳制）。
/// 明天真实周 ≥1 且与今天不同才带周次（如 08-30 周日 → 「明天（周一·第 1 周）」）。
String tomorrowLabelForWeeks(
  DateTime tomorrow,
  int? tomorrowWeek,
  int? todayWeek,
) {
  final wd = _weekdayCn[tomorrow.weekday - 1];
  final tw = tomorrowWeek;
  if (tw != null && tw >= 1 && tw != todayWeek) {
    return '明天（周$wd·第 $tw 周）';
  }
  return '明天（周$wd）';
}

/// 首页倒计时（§13.11）：< 60 分钟「N 分钟后上课」；≥ 60「X 小时 Y 分后上课」，
/// Y = 0 时「X 小时后上课」。
String formatClassCountdown(int minutes) {
  final m = minutes < 0 ? 0 : minutes;
  // 不足 1 分钟（向下取整为 0）不显示「0 分钟后上课」。
  if (m == 0) return '即将上课';
  if (m < 60) return '$m 分钟后上课';
  final h = m ~/ 60;
  final r = m % 60;
  return r == 0 ? '$h 小时后上课' : '$h 小时 $r 分后上课';
}

/// 首页「上课中」（spec-next item 4）：距下课 [minutes] 分钟，向下取整、至少 1；
/// ≥ 60 分钟「X 小时 Y 分钟」，Y = 0 时省略。
String formatClassRemaining(int minutes) {
  final m = minutes < 1 ? 1 : minutes;
  if (m < 60) return '上课中·还剩 $m 分钟';
  final h = m ~/ 60;
  final r = m % 60;
  return r == 0 ? '上课中·还剩 $h 小时' : '上课中·还剩 $h 小时 $r 分钟';
}

/// 兼容旧测试：默认上限；实际截断读 [TimetableSettings.homeMaxItems]。

const int kHomeMaxItems = kDefaultHomeMaxItems;

/// 首页「今日课表」卡片（spec §6），课表唯一入口。
class TimetableHomeCard extends StatefulWidget {
  const TimetableHomeCard({super.key, this.now});

  /// 测试用：替换「现在」；为空时取当前时间。
  @visibleForTesting
  final DateTime Function()? now;

  @override
  State<TimetableHomeCard> createState() => _TimetableHomeCardState();
}

class _TimetableHomeCardState extends State<TimetableHomeCard> {
  final _controller = TimetableController.instance;

  @override
  void initState() {
    super.initState();
    _controller.ensureStarted();
  }

  void _openTimetable() => AppNavigation.push(context, '/apps/timetable');

  /// 登录：回来后只刷新绑定状态（UI）。绑定成功的同步由注册表统一分发。
  Future<void> _openLogin() async {
    await AppNavigation.push(context, '/portal-bind');
    if (!mounted) return;
    await _controller.refreshPortalBound();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<TodayViewSnapshot>(
      valueListenable: _controller.todayViewListenable,
      builder: (context, _, _) {
        final colors = TimetableTheme.colorsOf(context);
        final snapshot = _controller.todayViewSnapshot(now: widget.now?.call());
        if (AppNavigationScope.desktopOf(context)) {
          return ValueListenableBuilder(
            valueListenable: _controller.appearanceListenable,
            builder: (context, appearance, _) => _DesktopAgenda(
              snapshot: snapshot,
              controller: _controller,
              mondayFirst: appearance.weekStartsOnMonday,
              open: _openTimetable,
              login: _openLogin,
            ),
          );
        }
        final now = snapshot.computedAt;
        final week = snapshot.actualWeek;
        final weekday = _weekdayCn[now.weekday - 1];
        final items = snapshot.todayCourses;
        final today = snapshot.today;
        final entries = snapshot.todayEntries;
        final visible = snapshot.visibleTodayEntries;
        final tomorrow = snapshot.tomorrow;
        final ended = snapshot.todayEnded;
        final hasVisibleEvents = snapshot.hasVisibleEvents;
        final showTomorrowCard = snapshot.showTomorrowCard;

        final Widget header;
        final List<Widget> body;
        if (showTomorrowCard) {
          header = _CardHeader(
            key: const Key('home_card_header'),
            title: tomorrow.title ?? '明天',
            subtitle: items.isEmpty ? '今天没有课' : '今天的课已上完',
          );
          final tomorrowDate = DateTime(today.year, today.month, today.day + 1);
          final list = snapshot.visibleTomorrowEntries;
          body = [
            Column(
              key: const Key('home_tomorrow_section'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final entry in list)
                  _entryRow(entry, now, slotDate: tomorrowDate),
              ],
            ),
          ];
        } else {
          header = _CardHeader(
            key: const Key('home_card_header'),
            title: '今日课表',
            subtitle: week != null && week >= 1
                ? '周$weekday · 第 $week 周'
                : '周$weekday',
          );
          // 今天还有没结束的可见日程时照常列出（EV-1：学期外 / 没有课程的日子也显示）。
          final allDone = snapshot.allTodayDone;
          // HT12：没有课程但有可见日程的人，走「已上完 / 明天没课」分支。
          if (!snapshot.hasCourses && !hasVisibleEvents && allDone) {
            // 未绑定：「去登录」；已绑定不再有「立即同步」（同步只走自动同步和课表顶栏）。
            body = [
              _StatusLine(
                text: snapshot.portalBound ? '还没有课程，同步后自动显示' : '登录教务后自动显示今日课程',
                actionKey: const Key('home_card_login'),
                actionLabel: snapshot.portalBound ? null : '去登录',
                onAction: snapshot.portalBound ? null : _openLogin,
              ),
            ];
          } else if (tomorrow.kind == HomeTomorrowKind.termEnded && allDone) {
            body = [_StatusLine(text: tomorrow.message ?? '本学期已结束')];
          } else if (allDone) {
            body = [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _StatusLine(text: entries.isEmpty ? '今天没有课' : '已上完'),
                  // 明天没课 / 距开学 N 天：今天最后一项结束后才显示。
                  if (ended) ?_tomorrowNote(tomorrow),
                ],
              ),
            ];
          } else {
            body = [for (final entry in visible) _entryRow(entry, now)];
          }
        }

        return Material(
          color: colors.surface,
          borderRadius: BorderRadius.circular(TimetableTheme.cardRadius),
          child: InkWell(
            key: const Key('home_card_tap'),
            onTap: _openTimetable,
            splashFactory: NoSplash.splashFactory,
            overlayColor: const WidgetStatePropertyAll(Colors.transparent),
            borderRadius: BorderRadius.circular(TimetableTheme.cardRadius),
            child: Stack(
              children: [
                Padding(
                  // 设计师 10/20：顶仍 12；底内边距 12→8；标题到第一项见下方 SizedBox。
                  padding: const EdgeInsets.fromLTRB(
                    TimetableTheme.cardPaddingH,
                    TimetableTheme.cardPaddingV,
                    TimetableTheme.cardPaddingH,
                    8,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      header,
                      // 「刚刚同步 / x 分钟前同步」已按作者意见删除。
                      const SizedBox(height: 6),
                      ...body,
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// 展示课程或日程，点击统一由外层卡片处理。
  Widget _entryRow(HomeEntry entry, DateTime now, {DateTime? slotDate}) {
    final course = entry.course;
    if (course != null) {
      return _CourseRow(item: course, now: now, slotDate: slotDate ?? now);
    }
    return ScheduleHomeRow(
      controller: _controller,
      event: entry.event!,
      done: entry.isDone(now),
    );
  }

  /// 明天没有课程列表时的一行说明（明天没课 / 距开学 N 天）；其余情况不显示。
  /// 明天有课时整张卡切换为明天的课（见 build）。
  Widget? _tomorrowNote(HomeTomorrowInfo info) {
    final String? text;
    switch (info.kind) {
      case HomeTomorrowKind.noClass:
        text = info.message ?? '明天没课';
      case HomeTomorrowKind.beforeTerm:
        text = info.message;
      case HomeTomorrowKind.courses:
      case HomeTomorrowKind.disabled:
      case HomeTomorrowKind.unknown:
      case HomeTomorrowKind.termEnded:
        text = null;
    }
    if (text == null || text.isEmpty) return null;
    final label = text;
    return Builder(
      builder: (context) => Padding(
        key: const Key('home_tomorrow_note'),
        padding: const EdgeInsets.only(top: 4),
        child: Text(
          label,
          style: TimetableTheme.microStyle(
            color: TimetableTheme.colorsOf(context).labelText,
          ),
        ),
      ),
    );
  }
}

/// 按主课表的每周起始日排列日期，跨日后重新跟随今天。
class _DesktopAgenda extends StatefulWidget {
  const _DesktopAgenda({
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
  State<_DesktopAgenda> createState() => _DesktopAgendaState();
}

class _DesktopAgendaState extends State<_DesktopAgenda> {
  DateTime? _selected;

  @override
  void didUpdateWidget(_DesktopAgenda oldWidget) {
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
        borderRadius: BorderRadius.circular(13),
        side: BorderSide(color: p.divider),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 14),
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
                      fontSize: 16,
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
              _StatusLine(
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
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Column(
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12,
                    color: selected || today ? color : p.labelText,
                  ),
                ),
                Text(
                  '${day.day}',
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
                  border: Border(left: BorderSide(color: accent, width: 3)),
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
              SchedulePill(text: status, color: p.accent)
            else
              Text(status, style: caption),
          ],
        ),
      ),
    );
  }
}

/// 卡片标题行（今天 / 明天共用，保证样式一致）：图标 + 标题 + 副标题 + 箭头。
///
/// 刷新按钮不在这一行里，由外层卡片 Stack 叠在右侧预留的 48dp 宽区域内
/// （[_chevronSize] 左侧），见 [TimetableHomeCard] 的 build。
class _CardHeader extends StatelessWidget {
  const _CardHeader({super.key, required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    return Row(
      children: [
        Icon(Icons.calendar_today_outlined, size: 18, color: colors.accent),
        const SizedBox(width: 6),
        // 标题始终完整显示；副标题放不下时整体换到标题下一行（不挤占标题）。
        Expanded(
          child: Wrap(
            spacing: 8,
            runSpacing: 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                title,
                key: const Key('home_card_title'),
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: colors.titleText,
                ),
              ),
              Text(
                subtitle,
                key: const Key('home_card_subtitle'),
                style: TimetableTheme.microStyle(color: colors.hint),
              ),
            ],
          ),
        ),
        // 给叠放的刷新按钮留位，文字不会钻到按钮下面。
        const SizedBox(width: TimetableTheme.iconTapSize),
        Icon(Icons.chevron_right, color: colors.chevron, size: _chevronSize),
      ],
    );
  }
}

class _StatusLine extends StatelessWidget {
  const _StatusLine({
    required this.text,
    this.actionLabel,
    this.onAction,
    this.actionKey,
  });

  final String text;
  final Key? actionKey;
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
            key: actionKey,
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

class _CourseRow extends StatelessWidget {
  const _CourseRow({
    required this.item,
    required this.now,
    required this.slotDate,
  });

  final TodayCourseItem item;
  final DateTime now;
  final DateTime slotDate;

  /// "08:00" → 当天该时刻；格式不对返回 null。
  DateTime? _at(String? hhmm) {
    final parts = (hhmm ?? '').split(':');
    if (parts.length != 2) return null;
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h == null || m == null) return null;
    return DateTime(now.year, now.month, now.day, h, m);
  }

  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    // 3dp 竖条：与周课表同课 [coursePairFor] 底色（cell fill），全 App 一套底+字配对。
    final ctl = TimetableController.instance;
    final pair = coursePairFor(ctl, item.course, dark: colors.isDark);
    final color = pair.bg;
    final done = item.status == TodayCourseStatus.done;
    final fg = done ? colors.hint : colors.titleText;
    final isLab =
        courseKindOf(course: item.course, slot: item.slot) == CourseKind.lab;
    final start = item.slot.startNode;
    final end = item.slot.endNode;
    final nodeHint = '第$start${start == end ? '' : '–$end'}节';
    // 与周格 CourseCell / 小组件同一入口，保证实验课压缩小课间后各面一致。
    final bounds = ctl.timeForSlot(item.course, item.slot, date: slotDate);
    final from = bounds.start;
    final to = bounds.end;
    // item 13 第二行：「08:00–09:40 · 第1–2节」（没有作息时间时只显示节次）。
    final timeLine = from != null && to != null
        ? '$from–$to · $nodeHint'
        : nodeHint;
    final endAt = _at(to);
    final remaining = endAt == null
        ? null
        : endAt.difference(now).inSeconds ~/ 60;
    final subStyle = TimetableTheme.microStyle(
      color: done ? colors.hint : colors.labelText,
    );

    return Padding(
      // spec-next-1020b：项内上下 8、项间距 2（bottom 含间距）。
      padding: const EdgeInsets.fromLTRB(0, 8, 0, 2),
      // 色条随内容高度伸缩（单遍 Stack 布局，避免 IntrinsicHeight 双遍测量）：
      // 左侧 3dp 色条（上下各缩进 2dp）+ 8dp 间距 = 11dp，右侧内容随换行增高。
      child: Stack(
        children: [
          Positioned(
            left: 0,
            top: 2,
            bottom: 2,
            width: 3,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: done ? colors.divider : color,
                borderRadius: BorderRadius.circular(1.5),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 11),
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minWidth: double.infinity,
                minHeight: 40,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  // 长课名换行显示，不截断；实验课轻标「实验」提示压缩课间规则。
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          courseDisplayName(
                            course: item.course,
                            slot: item.slot,
                          ),
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            height: 1.2,
                            color: fg,
                          ),
                        ),
                      ),
                      if (isLab) ...[
                        const SizedBox(width: 6),
                        SchedulePill(
                          key: const Key('home_course_lab_pill'),
                          text: '实验',
                          color: done
                              ? colors.hint
                              : TimetableTheme.readableCellText(
                                  colors.surface,
                                  pair.fg,
                                ),
                        ),
                      ],
                    ],
                  ),
                  // item 2：课名与第二行间距 2。
                  const SizedBox(height: 2),
                  // item 13：时间 · 节次 / 地点 / 老师各一行，长文本换行、不截断；
                  // 地点、老师为空时不占行。
                  Text(
                    timeLine,
                    key: const Key('home_course_time'),
                    style: subStyle,
                  ),
                  if (item.slot.location.isNotEmpty)
                    Text(
                      item.slot.location,
                      key: const Key('home_course_location'),
                      style: subStyle,
                    ),
                  if (item.slot.teacher.isNotEmpty)
                    Text(
                      item.slot.teacher,
                      key: const Key('home_course_teacher'),
                      style: subStyle,
                    ),
                  if (item.status == TodayCourseStatus.ongoing) ...[
                    const SizedBox(height: 2),
                    // item 4：「上课中·还剩 N 分钟」+ 2dp 主色进度条（已过去的比例）。
                    Text(
                      remaining == null
                          ? '上课中'
                          : formatClassRemaining(remaining),
                      key: const Key('home_course_remaining'),
                      style: TimetableTheme.microStyle(color: colors.accent),
                    ),
                    const SizedBox(height: 3),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(1),
                      child: LinearProgressIndicator(
                        key: const Key('home_course_progress'),
                        value: (item.progress ?? 0).clamp(0.0, 1.0),
                        minHeight: 2,
                        backgroundColor: colors.divider,
                        color: colors.accent,
                      ),
                    ),
                  ],
                  if (item.status == TodayCourseStatus.upcoming &&
                      item.minutesUntilStart != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        formatClassCountdown(item.minutesUntilStart!),
                        key: const Key('home_course_countdown'),
                        style: TimetableTheme.microStyle(color: colors.accent),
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
