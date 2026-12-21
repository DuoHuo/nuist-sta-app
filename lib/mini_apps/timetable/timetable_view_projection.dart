import 'timetable_date_edits.dart';
import 'timetable_models.dart';
import 'timetable_overrides.dart';
import 'timetable_remaining_weeks.dart';
import 'timetable_schedule_event.dart';
import 'timetable_timing.dart';
import 'timetable_week_layout.dart';

/// 周视图/日视图投影过程中的候选课程格。
class ProjectedCourseCandidate {
  const ProjectedCourseCandidate(
    this.course,
    this.slot,
    this.active, {
    this.swappedFrom,
    this.dateEdit,
  });

  final Course course;
  final CourseSlot slot;
  final bool active;
  final DateTime? swappedFrom;
  final CourseDateEdit? dateEdit;
}

/// 课表周视图列、日格投影（含整天调课、单日/多周修改、56 列 LRU 缓存）与
/// 今日/明日课程、实验/体育连堂压缩时刻计算。
class TimetableViewProjection {
  static const int _dayCellCacheCapacity = 56;
  Object? _dayCellSources;
  final _dayCells = <(int, int), List<GridCell>>{};

  /// 清空列格缓存（例如测试重置状态时调用）。
  void clearCache() {
    _dayCellSources = null;
    _dayCells.clear();
  }

  /// 查看周的周一日期。周次待同步时以 [today] 所在周周一作为第 1 周。
  DateTime weekStartDate(
    int week, {
    required DateTime? termStartDate,
    required DateTime today,
  }) {
    final start = termStartDate ?? today;
    final monday = mondayOfWeek(start);
    return DateTime(monday.year, monday.month, monday.day + (week - 1) * 7);
  }

  /// 第 [week] 周周一到周日对应的 7 个日期。
  List<DateTime> datesOfWeek(
    int week, {
    required DateTime? termStartDate,
    required DateTime today,
  }) {
    final start = weekStartDate(
      week,
      termStartDate: termStartDate,
      today: today,
    );
    return [for (var i = 0; i < 7; i++) start.add(Duration(days: i))];
  }

  /// 教务第 [week] 周星期 [day] 的日期（始终按周一开头：周一 + (day - 1)）。
  DateTime dateOfTeachingDay(
    int week,
    int day, {
    required DateTime? termStartDate,
    required DateTime today,
  }) => weekColumnDate(
    weekStartDate(week, termStartDate: termStartDate, today: today),
    day,
  );

  /// 显示页第 [week] 周第 [day] 列的日期：
  /// 周一开头时为周一 + (day - 1)；周日开头时周日列为周一 - 1（上一教学周周日）。
  DateTime dateOfColumn(
    int week,
    int day, {
    required DateTime? termStartDate,
    required DateTime today,
    bool weekStartsSunday = false,
  }) => weekColumnDate(
    weekStartDate(week, termStartDate: termStartDate, today: today),
    day,
    weekStartsSunday: weekStartsSunday,
  );

  /// 月份列：显示页第 [week] 周首列（默认 [firstVisibleDay] = 1）所在月份。
  int monthLabelOf(
    int week, {
    required DateTime? termStartDate,
    required DateTime today,
    int firstVisibleDay = 1,
    bool weekStartsSunday = false,
  }) => weekMonthLabel(
    dateOfColumn(
      week,
      firstVisibleDay,
      termStartDate: termStartDate,
      today: today,
      weekStartsSunday: weekStartsSunday,
    ),
  );

  /// [date] 所在教学周（不钳制）；周次待同步时以 [today] 所在周为第 1 周。
  int weekOfDate(
    DateTime date, {
    required DateTime? termStartDate,
    required DateTime today,
  }) => teachingWeekOf(
    termStartDate ?? mondayOfWeek(today),
    DateTime(date.year, date.month, date.day),
  );

  /// [date] 所在的真实教学周（不钳制，可为 0/负数或 > totalWeeks）；
  /// 无开学日时返回 null。
  int? actualWeek(DateTime date, {required DateTime? termStartDate}) {
    final start = termStartDate;
    if (start == null) return null;
    return teachingWeekOf(start, DateTime(date.year, date.month, date.day));
  }

  /// [date] 所在的周视图显示页周次（不钳制）；周次待同步时以 [today] 所在周为第 1 周。
  int displayWeekOf(
    DateTime date, {
    required DateTime? termStartDate,
    required DateTime today,
    bool weekStartsSunday = false,
  }) => displayWeekForDate(
    termStartDate ?? mondayOfWeek(today),
    DateTime(date.year, date.month, date.day),
    weekStartsSunday: weekStartsSunday,
  );

  /// [date] 所在的真实周视图显示页周次（不钳制）；无开学日时返回 null。
  int? actualDisplayWeek(
    DateTime date, {
    required DateTime? termStartDate,
    bool weekStartsSunday = false,
  }) {
    final start = termStartDate;
    if (start == null) return null;
    return displayWeekForDate(
      start,
      DateTime(date.year, date.month, date.day),
      weekStartsSunday: weekStartsSunday,
    );
  }

  /// 按开学日推算的「本周」（教务教学周，周一开头）；无法推算时退回 1。
  int currentWeek({required DateTime? termStartDate, required DateTime today}) {
    final start = termStartDate;
    if (start == null) return 1;
    final week = teachingWeekOf(start, today);
    if (week < 1) return 1;
    return week;
  }

  /// 包含 [today] 的周视图当前页周次；无法推算或小于 1 时退回 1。
  int currentDisplayWeek({
    required DateTime? termStartDate,
    required DateTime today,
    bool weekStartsSunday = false,
  }) {
    final start = termStartDate;
    if (start == null) return 1;
    final week = displayWeekForDate(
      start,
      today,
      weekStartsSunday: weekStartsSunday,
    );
    if (week < 1) return 1;
    return week;
  }

  /// 显示页第 [week] 周要显示的星期（显示顺序）。
  /// 周日开头时周日（本教学周周一前一天）放第一列；
  /// 周末列关闭但对应真实日期有课或可见日程时自动显示。
  List<int> visibleDays(
    int week, {
    required TimetableSettings settings,
    required List<Course> courses,
    required List<DaySwap> daySwaps,
    required List<CourseDateEdit> dateEdits,
    required DateTime today,
    required List<ScheduleEvent> Function(DateTime date) scheduleEventsOn,
  }) {
    final satDate = dateOfColumn(
      week,
      6,
      termStartDate: settings.termStartDate,
      today: today,
      weekStartsSunday: settings.weekStartsSunday,
    );
    final sunDate = dateOfColumn(
      week,
      7,
      termStartDate: settings.termStartDate,
      today: today,
      weekStartsSunday: settings.weekStartsSunday,
    );
    return weekColumnDays(
      weekStartsSunday: settings.weekStartsSunday,
      showSaturday: settings.showSaturday,
      showSunday: settings.showSunday,
      saturdayHasClass:
          cellsForColumn(
            week,
            6,
            courses: courses,
            daySwaps: daySwaps,
            dateEdits: dateEdits,
            settings: settings,
            today: today,
          ).any((c) => c.activeThisWeek) ||
          scheduleEventsOn(satDate).isNotEmpty,
      sundayHasClass:
          cellsForColumn(
            week,
            7,
            courses: courses,
            daySwaps: daySwaps,
            dateEdits: dateEdits,
            settings: settings,
            today: today,
          ).any((c) => c.activeThisWeek) ||
          scheduleEventsOn(sunDate).isNotEmpty,
    );
  }

  /// 显示页第 [week] 周第 [day] 列的课程格：
  /// 周日开头时，周日列映射至上一教学周（[week] - 1）的周日。
  List<GridCell> cellsForColumn(
    int week,
    int day, {
    required List<Course> courses,
    required List<DaySwap> daySwaps,
    required List<CourseDateEdit> dateEdits,
    required TimetableSettings settings,
    required DateTime today,
  }) => cellsForDay(
    weekColumnTeachingWeek(
      week,
      day,
      weekStartsSunday: settings.weekStartsSunday,
    ),
    day,
    courses: courses,
    daySwaps: daySwaps,
    dateEdits: dateEdits,
    settings: settings,
    today: today,
  );

  /// 指定周、指定星期几的课程格（跨节已是完整 slot），带 56 列（8 周）LRU 缓存。
  List<GridCell> cellsForDay(
    int week,
    int day, {
    required List<Course> courses,
    required List<DaySwap> daySwaps,
    required List<CourseDateEdit> dateEdits,
    required TimetableSettings settings,
    required DateTime today,
  }) {
    final firstWeekStart = weekStartDate(
      1,
      termStartDate: settings.termStartDate,
      today: today,
    );
    final sources = (
      courses,
      daySwaps,
      dateEdits,
      settings.showNonCurrentWeek,
      firstWeekStart,
    );
    if (_dayCellSources != sources) {
      _dayCellSources = sources;
      _dayCells.clear();
    }
    final key = (week, day);
    final cached = _dayCells.remove(key);
    if (cached != null) {
      _dayCells[key] = cached;
      return cached;
    }
    final cells = List<GridCell>.unmodifiable(
      _buildCellsForDay(
        week,
        day,
        courses: courses,
        daySwaps: daySwaps,
        dateEdits: dateEdits,
        settings: settings,
        today: today,
      ),
    );
    if (_dayCells.length >= _dayCellCacheCapacity) {
      _dayCells.remove(_dayCells.keys.first);
    }
    _dayCells[key] = cells;
    return cells;
  }

  /// 预览指定日期在排除 [excludedEditId] 后的候选格（供详情页计算单日修改前值）。
  List<ProjectedCourseCandidate> previewDateEditCandidates(
    DateTime date, {
    required List<Course> courses,
    required List<DaySwap> daySwaps,
    required List<CourseDateEdit> dateEdits,
    required TimetableSettings settings,
    required DateTime today,
    String? excludedEditId,
  }) {
    final week = weekOfDate(
      date,
      termStartDate: settings.termStartDate,
      today: today,
    );
    return _applyDateEdits(
      date,
      date.weekday,
      _swapCandidates(
        week,
        date.weekday,
        date,
        courses: courses,
        daySwaps: daySwaps,
        settings: settings,
        today: today,
      ),
      courses: courses,
      daySwaps: daySwaps,
      dateEdits: dateEdits,
      settings: settings,
      today: today,
      excludedEditId: excludedEditId,
    );
  }

  /// 某天有课的格子：真实周 < 1 或超出位串（hasClassInWeek 为 false）即无课。
  /// 无开学日时按第 1 周（与 weekPending 展示一致）。
  Iterable<GridCell> activeCellsOn(
    DateTime date, {
    required List<Course> courses,
    required List<DaySwap> daySwaps,
    required List<CourseDateEdit> dateEdits,
    required TimetableSettings settings,
    required DateTime today,
  }) {
    final week = actualWeek(date, termStartDate: settings.termStartDate) ?? 1;
    if (week < 1) return const [];
    return cellsForDay(
      week,
      date.weekday,
      courses: courses,
      daySwaps: daySwaps,
      dateEdits: dateEdits,
      settings: settings,
      today: today,
    ).where((c) => c.activeThisWeek);
  }

  /// 今日/明日及原生导出使用的合并连堂并按实验/体育分段后的当日有课格。
  List<GridCell> timedCellsOn(
    DateTime date, {
    required List<Course> courses,
    required List<DaySwap> daySwaps,
    required List<CourseDateEdit> dateEdits,
    required TimetableSettings settings,
    required List<PeriodTime> periods,
    required DateTime today,
  }) {
    final cells = activeCellsOn(
      date,
      courses: courses,
      daySwaps: daySwaps,
      dateEdits: dateEdits,
      settings: settings,
      today: today,
    ).toList();
    final out = <GridCell>[];
    for (final course in courses) {
      final group = cells.where((c) => c.course.id == course.id).toList();
      final runs = mergeTimingSlots(course, [for (final c in group) c.slot]);
      for (final slot in runs) {
        final displayCourse = course.forSlot(slot);
        final first = group.firstWhere(
          (c) => c.slot.startNode == slot.startNode,
        );
        final segments = resolveTimingSegments(
          periods: periods,
          startNode: slot.startNode,
          endNode: slot.endNode,
          kind: timingKindOf(course: displayCourse, slot: slot),
        );
        final displaySlots = [
          if (segments.isEmpty) slot,
          for (final segment in segments)
            segment.startNode == slot.startNode &&
                    segment.endNode == slot.endNode
                ? slot
                : CourseSlot(
                    day: slot.day,
                    startNode: segment.startNode,
                    endNode: segment.endNode,
                    weeks: slot.weeks,
                    weeksLabel: slot.weeksLabel,
                    teacher: slot.teacher,
                    location: slot.location,
                    note: slot.note,
                    istk: slot.istk,
                    isLab: slot.isLab,
                    kind: slot.kind,
                    nameOverride: slot.nameOverride,
                    color: slot.color,
                    useDefaultColor: slot.useDefaultColor,
                  ),
        ];
        for (final displaySlot in displaySlots) {
          out.add(
            GridCell(
              course: displayCourse,
              slot: displaySlot,
              conflictCount: first.conflictCount,
              activeThisWeek: true,
              date: first.date,
              swappedFrom: first.swappedFrom,
              dateEdit: first.dateEdit,
            ),
          );
        }
      }
    }
    out.sort((a, b) => a.slot.startNode.compareTo(b.slot.startNode));
    return out;
  }

  /// 指定日期的课程（用于明天预告）。
  List<TodayCourseItem> coursesOnDate(
    DateTime date, {
    required List<Course> courses,
    required List<DaySwap> daySwaps,
    required List<CourseDateEdit> dateEdits,
    required TimetableSettings settings,
    required List<PeriodTime> periods,
    required DateTime today,
    bool allowPendingWeek = false,
  }) {
    if (settings.termStartDate == null && !allowPendingWeek) return const [];
    final cells = timedCellsOn(
      date,
      courses: courses,
      daySwaps: daySwaps,
      dateEdits: dateEdits,
      settings: settings,
      periods: periods,
      today: today,
    );
    return [
      for (final cell in cells)
        TodayCourseItem(
          course: cell.course,
          slot: cell.slot,
          status: TodayCourseStatus.upcoming,
        ),
    ];
  }

  /// 明天第一节课。
  TodayCourseItem? firstCourseTomorrow({
    DateTime? now,
    required List<Course> courses,
    required List<DaySwap> daySwaps,
    required List<CourseDateEdit> dateEdits,
    required TimetableSettings settings,
    required List<PeriodTime> periods,
    required DateTime today,
    int totalWeeks = 20,
  }) {
    final reference = now ?? DateTime.now();
    final tomorrow = DateTime(
      reference.year,
      reference.month,
      reference.day + 1,
    );
    final week = actualWeek(tomorrow, termStartDate: settings.termStartDate);
    if (week == null || week < 1 || week > totalWeeks) return null;
    return coursesOnDate(
      tomorrow,
      courses: courses,
      daySwaps: daySwaps,
      dateEdits: dateEdits,
      settings: settings,
      periods: periods,
      today: today,
    ).firstOrNull;
  }

  /// 今日课程（按节次排序，含状态与进度）。
  List<TodayCourseItem> todayCourses({
    DateTime? now,
    required List<Course> courses,
    required List<DaySwap> daySwaps,
    required List<CourseDateEdit> dateEdits,
    required TimetableSettings settings,
    required List<PeriodTime> periods,
    required DateTime today,
  }) {
    final n = now ?? DateTime.now();
    final cells = timedCellsOn(
      n,
      courses: courses,
      daySwaps: daySwaps,
      dateEdits: dateEdits,
      settings: settings,
      periods: periods,
      today: today,
    );
    final items = <TodayCourseItem>[];
    for (final cell in cells) {
      final time = timeForSlot(
        cell.course,
        cell.slot,
        periods: periods,
        courses: courses,
        daySwaps: daySwaps,
        dateEdits: dateEdits,
        settings: settings,
        today: today,
        date: n,
      );
      final start = _timeOf(n, time.start);
      final end = _timeOf(n, time.end);
      if (start == null || end == null) {
        items.add(
          TodayCourseItem(
            course: cell.course,
            slot: cell.slot,
            status: TodayCourseStatus.upcoming,
          ),
        );
        continue;
      }
      if (n.isBefore(start)) {
        items.add(
          TodayCourseItem(
            course: cell.course,
            slot: cell.slot,
            status: TodayCourseStatus.upcoming,
            minutesUntilStart: start.difference(n).inMinutes,
          ),
        );
      } else if (n.isBefore(end) || n.isAtSameMomentAs(end)) {
        final total = end.difference(start).inMinutes;
        final done = n.difference(start).inMinutes;
        items.add(
          TodayCourseItem(
            course: cell.course,
            slot: cell.slot,
            status: TodayCourseStatus.ongoing,
            progress: total <= 0 ? 1 : (done / total).clamp(0.0, 1.0),
          ),
        );
      } else {
        items.add(
          TodayCourseItem(
            course: cell.course,
            slot: cell.slot,
            status: TodayCourseStatus.done,
          ),
        );
      }
    }
    return items;
  }

  /// 首页「明天」区域数据（用 actualWeek，不钳制；已套用调课）。
  HomeTomorrowInfo homeTomorrow({
    DateTime? now,
    required DateTime clockToday,
    required List<Course> courses,
    required List<DaySwap> daySwaps,
    required List<CourseDateEdit> dateEdits,
    required TimetableSettings settings,
    required List<PeriodTime> periods,
    int totalWeeks = 20,
  }) {
    final n = now ?? clockToday;
    final today = DateTime(n.year, n.month, n.day);
    final tomorrow = DateTime(today.year, today.month, today.day + 1);
    final start = settings.termStartDate;
    if (start == null) {
      return const HomeTomorrowInfo(kind: HomeTomorrowKind.unknown);
    }
    final todayWeek = actualWeek(today, termStartDate: start)!;
    final tomorrowWeek = actualWeek(tomorrow, termStartDate: start)!;
    final todayItems = todayCourses(
      now: n,
      courses: courses,
      daySwaps: daySwaps,
      dateEdits: dateEdits,
      settings: settings,
      periods: periods,
      today: today,
    );
    final finished = todayItems.every(
      (i) => i.status == TodayCourseStatus.done,
    );
    if (todayWeek > totalWeeks) {
      return HomeTomorrowInfo(
        kind: HomeTomorrowKind.termEnded,
        message: '本学期已结束',
        tomorrowWeek: tomorrowWeek,
        todayFinished: finished,
      );
    }
    if (tomorrowWeek < 1) {
      final termDay = DateTime(start.year, start.month, start.day);
      final days = DateTime.utc(
        termDay.year,
        termDay.month,
        termDay.day,
      ).difference(DateTime.utc(today.year, today.month, today.day)).inDays;
      return HomeTomorrowInfo(
        kind: HomeTomorrowKind.beforeTerm,
        message: '距开学 $days 天',
        daysUntilTerm: days,
        tomorrowWeek: tomorrowWeek,
        todayFinished: finished,
      );
    }
    if (!settings.showTomorrowOnHome) {
      return HomeTomorrowInfo(
        kind: HomeTomorrowKind.disabled,
        tomorrowWeek: tomorrowWeek,
        todayFinished: finished,
      );
    }
    final items = coursesOnDate(
      tomorrow,
      courses: courses,
      daySwaps: daySwaps,
      dateEdits: dateEdits,
      settings: settings,
      periods: periods,
      today: today,
    );
    final title = homeTomorrowTitle(tomorrow, tomorrowWeek, todayWeek);
    if (items.isEmpty) {
      return HomeTomorrowInfo(
        kind: HomeTomorrowKind.noClass,
        title: title,
        message: '明天没课',
        tomorrowWeek: tomorrowWeek,
        todayFinished: finished,
      );
    }
    return HomeTomorrowInfo(
      kind: HomeTomorrowKind.courses,
      title: title,
      courses: items,
      tomorrowWeek: tomorrowWeek,
      todayFinished: finished,
    );
  }

  String? periodStart(List<PeriodTime> periods, int node) {
    for (final p in periods) {
      if (p.node == node) return p.start;
    }
    return null;
  }

  String? periodEnd(List<PeriodTime> periods, int node) {
    for (final p in periods) {
      if (p.node == node) return p.end;
    }
    return null;
  }

  PeriodTime? periodAt(List<PeriodTime> periods, int node) {
    for (final p in periods) {
      if (p.node == node) return p;
    }
    return null;
  }

  /// 时段在给定课程类型下的实际起止（实验/体育会取消小课间）。
  ({String? start, String? end}) effectiveSlotTime(
    List<PeriodTime> periods,
    int startNode,
    int endNode, {
    CourseTimingKind kind = CourseTimingKind.standard,
  }) => effectiveSlotBounds(
    periods: periods,
    startNode: startNode,
    endNode: endNode,
    kind: kind,
  );

  /// 课程各显示面共用的实际时刻入口；逐条记录先按当日连堂合并再取本记录的边界。
  ({String? start, String? end}) timeForSlot(
    Course course,
    CourseSlot slot, {
    required List<PeriodTime> periods,
    required List<Course> courses,
    required List<DaySwap> daySwaps,
    required List<CourseDateEdit> dateEdits,
    required TimetableSettings settings,
    required DateTime today,
    DateTime? date,
  }) {
    final kind = timingKindOf(course: course, slot: slot);
    if (kind == CourseTimingKind.standard) {
      return effectiveSlotTime(
        periods,
        slot.startNode,
        slot.endNode,
        kind: kind,
      );
    }
    final week = currentWeek(
      termStartDate: settings.termStartDate,
      today: today,
    );
    final day =
        date ??
        dateOfTeachingDay(
          week,
          slot.day,
          termStartDate: settings.termStartDate,
          today: today,
        );
    final peers =
        cellsForDay(
              actualWeek(day, termStartDate: settings.termStartDate) ?? week,
              day.weekday,
              courses: courses,
              daySwaps: daySwaps,
              dateEdits: dateEdits,
              settings: settings,
              today: today,
            )
            .where((c) => c.activeThisWeek && c.course.id == course.id)
            .map((c) => c.slot)
            .toList();
    final run = mergeTimingSlots(course, peers)
        .where(
          (s) => s.startNode <= slot.startNode && s.endNode >= slot.endNode,
        )
        .firstOrNull;
    if (run == null) {
      return effectiveSlotTime(
        periods,
        slot.startNode,
        slot.endNode,
        kind: kind,
      );
    }
    final segments = resolveTimingSegments(
      periods: periods,
      startNode: run.startNode,
      endNode: run.endNode,
      kind: kind,
    );
    String? shifted(int node, bool start) {
      final segment = segments
          .where((s) => s.startNode <= node && s.endNode >= node)
          .firstOrNull;
      final raw = start ? periodStart(periods, node) : periodEnd(periods, node);
      final value = TimeOfDayMinutes.tryParse(raw);
      if (segment == null || value == null) return raw;
      final adjustedEnd = TimeOfDayMinutes.tryParse(
        effectiveSlotTime(periods, segment.startNode, node, kind: kind).end,
      );
      final standardEnd = TimeOfDayMinutes.tryParse(periodEnd(periods, node));
      if (adjustedEnd == null || standardEnd == null) return raw;
      final minutes =
          value.totalMinutes +
          adjustedEnd.totalMinutes -
          standardEnd.totalMinutes;
      return '${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}';
    }

    return (
      start: shifted(slot.startNode, true),
      end: shifted(slot.endNode, false),
    );
  }

  /// 手动课第 [week] 周被拖走的原时段位置：本周有课、带 [CourseSlot.splitFrom] 的
  /// 时段沿 splitFrom 往上（经过课内仍存在的时段，防环）收集到的位置。
  /// [cellsForDay] 在这些位置不画本周的非本周灰格；其他周不受影响。
  static Set<SlotRef> manualSplitAwayRefs(Course course, int week) {
    final out = <SlotRef>{};
    for (final s in course.slots) {
      if (!s.hasClassInWeek(week)) continue;
      var ref = s.splitFrom;
      while (ref != null && out.add(ref)) {
        SlotRef? next;
        for (final p in course.slots) {
          if (ref.matches(p)) {
            next = p.splitFrom;
            break;
          }
        }
        ref = next;
      }
    }
    return out;
  }

  List<GridCell> _buildCellsForDay(
    int week,
    int day, {
    required List<Course> courses,
    required List<DaySwap> daySwaps,
    required List<CourseDateEdit> dateEdits,
    required TimetableSettings settings,
    required DateTime today,
  }) {
    final date = dateOfTeachingDay(
      week,
      day,
      termStartDate: settings.termStartDate,
      today: today,
    );
    final candidates = (daySwaps.isEmpty && dateEdits.isEmpty)
        ? _baseCandidates(week, day, courses: courses, settings: settings)
        : _applyDateEdits(
            date,
            day,
            _swapCandidates(
              week,
              day,
              date,
              courses: courses,
              daySwaps: daySwaps,
              settings: settings,
              today: today,
            ),
            courses: courses,
            daySwaps: daySwaps,
            dateEdits: dateEdits,
            settings: settings,
            today: today,
          );

    final result = <GridCell>[];
    for (var i = 0; i < candidates.length; i++) {
      final item = candidates[i];
      var conflicts = 0;
      for (var j = 0; j < candidates.length; j++) {
        if (i == j) continue;
        final other = candidates[j];
        if (!_overlap(item.slot, other.slot)) continue;
        if (item.active || other.active) conflicts++;
      }
      result.add(
        GridCell(
          course: item.course,
          slot: item.slot,
          conflictCount: conflicts,
          activeThisWeek: item.active,
          date: date,
          dateEdit: item.dateEdit,
          swappedFrom: item.swappedFrom,
        ),
      );
    }

    result.sort((a, b) {
      final byStart = a.slot.startNode.compareTo(b.slot.startNode);
      if (byStart != 0) return byStart;
      return a.course.name.compareTo(b.course.name);
    });
    return result;
  }

  List<ProjectedCourseCandidate> _baseCandidates(
    int week,
    int day, {
    required List<Course> courses,
    required TimetableSettings settings,
  }) {
    final candidates = <ProjectedCourseCandidate>[];
    for (final course in courses) {
      if (course.hidden) continue;
      final splitAway = settings.showNonCurrentWeek && course.isManual
          ? manualSplitAwayRefs(course, week)
          : const <SlotRef>{};
      for (final slot in course.slots) {
        if (!slot.hasFixedTime || slot.day != day) continue;
        final active = slot.hasClassInWeek(week);
        if (!active && !settings.showNonCurrentWeek) continue;
        if (!active && !slotHasRemainingWeeks(slot, week)) continue;
        if (!active && splitAway.contains(slot.ref)) continue;
        candidates.add(
          ProjectedCourseCandidate(course.forSlot(slot), slot, active),
        );
      }
    }
    return candidates;
  }

  List<ProjectedCourseCandidate> _swapCandidates(
    int week,
    int day,
    DateTime date, {
    required List<Course> courses,
    required List<DaySwap> daySwaps,
    required TimetableSettings settings,
    required DateTime today,
  }) {
    final base = _baseCandidates(
      week,
      day,
      courses: courses,
      settings: settings,
    );
    final partner = swapPartnerIn(daySwaps, date);
    if (partner == null) return base;
    final pw = weekOfDate(
      partner,
      termStartDate: settings.termStartDate,
      today: today,
    );
    return [
      for (final c in base)
        if (!c.active) c,
      if (pw >= 1)
        for (final c in _baseCandidates(
          pw,
          partner.weekday,
          courses: courses,
          settings: settings,
        ))
          if (c.active)
            ProjectedCourseCandidate(
              c.course,
              _redaySlot(c.course.id, c.slot, day),
              true,
              swappedFrom: partner,
            ),
    ];
  }

  List<ProjectedCourseCandidate> _applyDateEdits(
    DateTime date,
    int day,
    List<ProjectedCourseCandidate> cands, {
    required List<Course> courses,
    required List<DaySwap> daySwaps,
    required List<CourseDateEdit> dateEdits,
    required TimetableSettings settings,
    required DateTime today,
    String? excludedEditId,
  }) {
    final week = weekOfDate(
      date,
      termStartDate: settings.termStartDate,
      today: today,
    );
    final edits = excludedEditId == null
        ? dateEdits
        : dateEdits.where((edit) => edit.id != excludedEditId);
    final here = [
      for (final e in edits)
        if (e.scope == DateEditScope.oneDay && isSameDate(e.date, date)) e,
    ];
    final weekScoped = [
      for (final e in edits)
        if (e.isWeeksScoped) e,
    ];
    final weekdayDels = [
      for (final e in edits)
        if (e.isWeekdayMatch && e.isDelete) e,
    ];
    final incoming = [
      for (final e in edits)
        if (!e.isDelete &&
            e.scope == DateEditScope.oneDay &&
            e.movesToOtherDate &&
            isSameDate(e.toDate!, date))
          e,
    ];
    if (here.isEmpty &&
        weekScoped.isEmpty &&
        weekdayDels.isEmpty &&
        incoming.isEmpty) {
      return cands;
    }
    final out = <ProjectedCourseCandidate>[];
    for (final c in cands) {
      if (!c.active) {
        out.add(c);
        continue;
      }
      var killed = false;
      for (final e in weekdayDels) {
        if (e.matchesWeekdaySlot(
          courseId: c.course.id,
          courseName: c.course.name,
          weekday: day,
          teacher: c.slot.teacher,
          location: c.slot.location,
        )) {
          killed = true;
          break;
        }
      }
      if (killed) continue;

      CourseDateEdit? rec;
      for (final e in here) {
        if (e.matches(c.course.id, date, c.slot.startNode, c.slot.endNode)) {
          rec = e;
        }
      }
      if (rec == null) {
        for (final e in weekScoped) {
          if (e.matchesWeek(
            c.course.id,
            week,
            day,
            c.slot.startNode,
            c.slot.endNode,
          )) {
            rec = e;
          }
        }
      }
      if (rec == null) {
        out.add(c);
      } else if (!rec.isDelete && !rec.movesToOtherDate) {
        out.add(applyDateEdit(c, rec, day));
      }
    }
    for (final rec in incoming) {
      final src = activeCandidateFor(
        rec,
        courses: courses,
        daySwaps: daySwaps,
        settings: settings,
        today: today,
      );
      if (src != null) out.add(applyDateEdit(src, rec, day));
    }
    return out;
  }

  /// 单日修改记录指向的那次课（记录日期那天、整天调课后、单日修改前）；没有 → null。
  ProjectedCourseCandidate? activeCandidateFor(
    CourseDateEdit rec, {
    required List<Course> courses,
    required List<DaySwap> daySwaps,
    required TimetableSettings settings,
    required DateTime today,
  }) {
    final w = weekOfDate(
      rec.date,
      termStartDate: settings.termStartDate,
      today: today,
    );
    if (w < 1) return null;
    for (final c in _swapCandidates(
      w,
      rec.date.weekday,
      rec.date,
      courses: courses,
      daySwaps: daySwaps,
      settings: settings,
      today: today,
    )) {
      if (c.active &&
          rec.matches(
            c.course.id,
            rec.date,
            c.slot.startNode,
            c.slot.endNode,
          )) {
        return c;
      }
    }
    return null;
  }

  /// 将单日/多周修改记录套用到候选格上，生成第 [day] 列的展示候选格。
  ProjectedCourseCandidate applyDateEdit(
    ProjectedCourseCandidate c,
    CourseDateEdit rec,
    int day,
  ) {
    final s = c.slot;
    final slot = CourseSlot(
      day: day,
      startNode: rec.toStart ?? s.startNode,
      endNode: rec.toEnd ?? s.endNode,
      weeks: s.weeks,
      weeksLabel: s.weeksLabel,
      teacher: rec.teacher ?? s.teacher,
      location: rec.location ?? s.location,
      note: rec.note ?? s.note,
      isLab: s.isLab,
      kind: rec.courseKind ?? s.kind,
      nameOverride: rec.name ?? s.nameOverride,
      color: rec.useDefaultColor ? null : rec.color ?? s.color,
      useDefaultColor:
          rec.useDefaultColor || (rec.color == null && s.useDefaultColor),
      splitFrom: s.splitFrom,
    );
    tagSlotOrigin(
      slot,
      slotOriginOf(s) ??
          SlotOrigin(courseId: c.course.id, original: s, moved: false),
    );
    return ProjectedCourseCandidate(
      c.course.forSlot(slot),
      slot,
      true,
      swappedFrom: c.swappedFrom,
      dateEdit: rec,
    );
  }

  static CourseSlot _redaySlot(String courseId, CourseSlot s, int day) {
    if (s.day == day) return s;
    final n = CourseSlot(
      day: day,
      startNode: s.startNode,
      endNode: s.endNode,
      weeks: s.weeks,
      weeksLabel: s.weeksLabel,
      teacher: s.teacher,
      location: s.location,
      note: s.note,
      isLab: s.isLab,
      kind: s.kind,
      nameOverride: s.nameOverride,
      color: s.color,
      useDefaultColor: s.useDefaultColor,
      splitFrom: s.splitFrom,
    );
    tagSlotOrigin(
      n,
      slotOriginOf(s) ??
          SlotOrigin(courseId: courseId, original: s, moved: false),
    );
    return n;
  }

  static bool _overlap(CourseSlot a, CourseSlot b) =>
      a.startNode <= b.endNode && b.startNode <= a.endNode;

  static DateTime? _timeOf(DateTime day, String? hhmm) {
    if (hhmm == null) return null;
    final parts = hhmm.split(':');
    if (parts.length < 2) return null;
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h == null || m == null) return null;
    return DateTime(day.year, day.month, day.day, h, m);
  }
}
