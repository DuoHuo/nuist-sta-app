import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:nuist_sta_app/mini_apps/timetable/timetable_controller.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_date_edits.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_import_models.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_models.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_overrides.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_schedule_event.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_store.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_view_projection.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_week_layout.dart';

void main() {
  final periods = TimetableController.defaultPeriods();
  final termStart = DateTime(2026, 9, 7); // 2026-09-07 is Monday (Week 1)

  Course makeCourse({
    required String id,
    required String name,
    required List<CourseSlot> slots,
    bool isManual = false,
    bool hidden = false,
  }) => Course(
    id: id,
    name: name,
    slots: slots,
    source: isManual ? CourseSource.manual : CourseSource.jwxt,
    hidden: hidden,
  );

  group('TimetableViewProjection', () {
    test('weekStartDate, datesOfWeek, dateOfColumn and monthLabelOf', () {
      final projection = TimetableViewProjection();
      final settings = TimetableSettings(termStartDate: termStart);

      expect(
        projection.weekStartDate(
          1,
          termStartDate: settings.termStartDate,
          today: termStart,
        ),
        DateTime(2026, 9, 7),
      );
      expect(
        projection.weekStartDate(
          2,
          termStartDate: settings.termStartDate,
          today: termStart,
        ),
        DateTime(2026, 9, 14),
      );
      expect(
        projection.dateOfColumn(
          4,
          4,
          termStartDate: settings.termStartDate,
          today: termStart,
        ),
        DateTime(2026, 10, 1),
      );
      expect(
        projection.monthLabelOf(
          4,
          termStartDate: settings.termStartDate,
          today: termStart,
        ),
        9,
      );
      expect(
        projection
            .datesOfWeek(
              1,
              termStartDate: settings.termStartDate,
              today: termStart,
            )
            .length,
        7,
      );
    });

    test(
      'weekStartsSunday shifts Sunday column to previous day and teaching week',
      () {
        final projection = TimetableViewProjection();
        final sundaySettings = TimetableSettings(
          termStartDate: termStart, // 2026-09-07 Mon
          showSaturday: false,
          showSunday: false,
          weekStartsOnMonday: false,
        );
        final courses = [
          makeCourse(
            id: 'sun-w1',
            name: '第1周周日课',
            slots: const [
              CourseSlot(day: 7, startNode: 1, endNode: 2, weeks: '100'),
            ],
          ),
        ];

        // 第 1 周周日列为开学前一天 2026-09-06（教学周 0）：无常规课程，不自动显示周日列
        expect(
          projection.dateOfColumn(
            1,
            7,
            termStartDate: termStart,
            today: termStart,
            weekStartsSunday: true,
          ),
          DateTime(2026, 9, 6),
        );
        expect(
          projection.dateOfTeachingDay(
            1,
            7,
            termStartDate: termStart,
            today: termStart,
          ),
          DateTime(2026, 9, 13),
        );
        expect(
          projection.cellsForColumn(
            1,
            7,
            courses: courses,
            daySwaps: const [],
            dateEdits: const [],
            settings: sundaySettings,
            today: termStart,
          ),
          isEmpty,
        );
        expect(
          projection.visibleDays(
            1,
            settings: sundaySettings,
            courses: courses,
            daySwaps: const [],
            dateEdits: const [],
            today: termStart,
            scheduleEventsOn: (_) => const [],
          ),
          [1, 2, 3, 4, 5],
        );

        // 第 2 周周日列为 2026-09-13（教务第 1 周周日）：展示 sun-w1 并自动显露周日列
        expect(
          projection.dateOfColumn(
            2,
            7,
            termStartDate: termStart,
            today: termStart,
            weekStartsSunday: true,
          ),
          DateTime(2026, 9, 13),
        );
        final w2SunCells = projection.cellsForColumn(
          2,
          7,
          courses: courses,
          daySwaps: const [],
          dateEdits: const [],
          settings: sundaySettings,
          today: termStart,
        );
        expect(w2SunCells.single.course.id, 'sun-w1');
        expect(w2SunCells.single.date, DateTime(2026, 9, 13));
        expect(
          projection.visibleDays(
            2,
            settings: sundaySettings,
            courses: courses,
            daySwaps: const [],
            dateEdits: const [],
            today: termStart,
            scheduleEventsOn: (_) => const [],
          ),
          [7, 1, 2, 3, 4, 5],
        );

        // 周日 2026-09-13：教务教学周为 1，显示页周次为 2
        expect(
          projection.currentWeek(
            termStartDate: termStart,
            today: DateTime(2026, 9, 13),
          ),
          1,
        );
        expect(
          projection.currentDisplayWeek(
            termStartDate: termStart,
            today: DateTime(2026, 9, 13),
            weekStartsSunday: true,
          ),
          2,
        );
      },
    );

    test(
      'cellsForDay caches up to 21 columns and invalidates on input change',
      () {
        final projection = TimetableViewProjection();
        final settings = TimetableSettings(termStartDate: termStart);
        final courses = [
          makeCourse(
            id: 'c1',
            name: '高数',
            slots: const [
              CourseSlot(day: 1, startNode: 1, endNode: 2, weeks: '111'),
            ],
          ),
        ];

        final first = projection.cellsForDay(
          1,
          1,
          courses: courses,
          daySwaps: const [],
          dateEdits: const [],
          settings: settings,
          today: termStart,
        );
        final second = projection.cellsForDay(
          1,
          1,
          courses: courses,
          daySwaps: const [],
          dateEdits: const [],
          settings: settings,
          today: termStart,
        );
        expect(identical(first, second), isTrue);

        // Different list reference invalidates cache.
        final third = projection.cellsForDay(
          1,
          1,
          courses: [...courses],
          daySwaps: const [],
          dateEdits: const [],
          settings: settings,
          today: termStart,
        );
        expect(identical(first, third), isFalse);
        expect(third.length, 1);

        // clearCache drops cached identity.
        projection.clearCache();
        final fourth = projection.cellsForDay(
          1,
          1,
          courses: courses,
          daySwaps: const [],
          dateEdits: const [],
          settings: settings,
          today: termStart,
        );
        expect(identical(first, fourth), isFalse);
      },
    );

    test(
      'manualSplitAwayRefs hides split-away gray ghost only in moved week',
      () {
        const orig = SlotRef(day: 1, startNode: 1, endNode: 2);
        final course = makeCourse(
          id: 'm1',
          name: '手动课',
          isManual: true,
          slots: const [
            CourseSlot(day: 1, startNode: 1, endNode: 2, weeks: '001'),
            CourseSlot(
              day: 3,
              startNode: 3,
              endNode: 4,
              weeks: '100',
              splitFrom: orig,
            ),
          ],
        );
        expect(TimetableViewProjection.manualSplitAwayRefs(course, 1), {orig});
        expect(TimetableViewProjection.manualSplitAwayRefs(course, 2), isEmpty);
      },
    );

    test('cellsForDay applies daySwaps and dateEdits with conflict counts', () {
      final projection = TimetableViewProjection();
      final settings = TimetableSettings(termStartDate: termStart);
      final courses = [
        makeCourse(
          id: 'c1',
          name: 'A课',
          slots: const [
            CourseSlot(day: 1, startNode: 1, endNode: 2, weeks: '111'),
          ],
        ),
        makeCourse(
          id: 'c2',
          name: 'B课',
          slots: const [
            CourseSlot(day: 3, startNode: 1, endNode: 2, weeks: '111'),
          ],
        ),
      ];
      final swaps = [
        DaySwap(
          id: 's1',
          dateA: DateTime(2026, 9, 7), // Mon W1
          dateB: DateTime(2026, 9, 9), // Wed W1
          createdAt: '2026-09-01',
        ),
      ];

      final monCells = projection.cellsForDay(
        1,
        1,
        courses: courses,
        daySwaps: swaps,
        dateEdits: const [],
        settings: settings,
        today: termStart,
      );
      expect(monCells.length, 1);
      expect(monCells.first.course.name, 'B课');
      expect(monCells.first.swappedFrom, DateTime(2026, 9, 9));

      // Move B课 on Mon W1 (after swap) to node 3..4 via dateEdit
      final edits = [
        CourseDateEdit(
          id: 'e1',
          courseId: 'c2',
          date: DateTime(2026, 9, 7),
          origStart: 1,
          origEnd: 2,
          toStart: 3,
          toEnd: 4,
          location: '明德楼',
          createdAt: '2026-09-01',
        ),
      ];
      final editedCells = projection.cellsForDay(
        1,
        1,
        courses: courses,
        daySwaps: swaps,
        dateEdits: edits,
        settings: settings,
        today: termStart,
      );
      expect(editedCells.single.slot.startNode, 3);
      expect(editedCells.single.slot.location, '明德楼');
    });

    test(
      'visibleDays auto-shows weekend when class or schedule event exists',
      () {
        final projection = TimetableViewProjection();
        final settings = TimetableSettings(
          termStartDate: termStart,
          showSaturday: false,
          showSunday: false,
        );
        final courses = [
          makeCourse(
            id: 'c1',
            name: '周六课',
            slots: const [
              CourseSlot(day: 6, startNode: 1, endNode: 2, weeks: '1'),
            ],
          ),
        ];
        final days = projection.visibleDays(
          1,
          settings: settings,
          courses: courses,
          daySwaps: const [],
          dateEdits: const [],
          today: termStart,
          scheduleEventsOn: (date) => date == DateTime(2026, 9, 13)
              ? [
                  ScheduleEvent(
                    id: 'ev1',
                    kind: ScheduleKind.other,
                    source: ScheduleSource.manual,
                    title: '会议',
                    date: DateTime(2026, 9, 13),
                    start: const TimeOfDayMinutes(10, 0),
                    end: const TimeOfDayMinutes(11, 0),
                  ),
                ]
              : const [],
        );
        expect(days, [1, 2, 3, 4, 5, 6, 7]);
      },
    );

    test('todayCourses computes upcoming, ongoing, and done statuses', () {
      final projection = TimetableViewProjection();
      final settings = TimetableSettings(termStartDate: termStart);
      final courses = [
        makeCourse(
          id: 'c1',
          name: '早课',
          slots: const [
            CourseSlot(day: 1, startNode: 1, endNode: 2, weeks: '1'),
            CourseSlot(day: 1, startNode: 3, endNode: 4, weeks: '1'),
            CourseSlot(day: 1, startNode: 5, endNode: 6, weeks: '1'),
          ],
        ),
      ];
      // Period 1-2: 08:00-09:40, Period 3-4: 10:10-11:50, Period 5-6: 13:45-15:25
      final now = DateTime(2026, 9, 7, 11, 0);
      final items = projection.todayCourses(
        now: now,
        courses: courses,
        daySwaps: const [],
        dateEdits: const [],
        settings: settings,
        periods: periods,
        today: termStart,
      );
      expect(items.length, 3);
      expect(items[0].status, TodayCourseStatus.done);
      expect(items[1].status, TodayCourseStatus.ongoing);
      expect(items[1].progress, closeTo(50 / 100, 0.01));
      expect(items[2].status, TodayCourseStatus.upcoming);
      expect(items[2].minutesUntilStart, 165);
    });

    test(
      'homeTomorrow handles beforeTerm, termEnded, noClass, and courses',
      () {
        final projection = TimetableViewProjection();
        final settings = TimetableSettings(
          termStartDate: termStart,
          showTomorrowOnHome: true,
        );
        final courses = [
          makeCourse(
            id: 'c1',
            name: '周二课',
            slots: const [
              CourseSlot(day: 2, startNode: 1, endNode: 2, weeks: '1'),
            ],
          ),
        ];

        final before = projection.homeTomorrow(
          now: DateTime(2026, 9, 5, 10, 0),
          clockToday: DateTime(2026, 9, 5),
          courses: courses,
          daySwaps: const [],
          dateEdits: const [],
          settings: settings,
          periods: periods,
        );
        expect(before.kind, HomeTomorrowKind.beforeTerm);
        expect(before.daysUntilTerm, 2);

        final withClass = projection.homeTomorrow(
          now: DateTime(2026, 9, 7, 20, 0),
          clockToday: termStart,
          courses: courses,
          daySwaps: const [],
          dateEdits: const [],
          settings: settings,
          periods: periods,
        );
        expect(withClass.kind, HomeTomorrowKind.courses);
        expect(withClass.courses.single.course.name, '周二课');

        final ended = projection.homeTomorrow(
          now: DateTime(2027, 3, 1, 10, 0),
          clockToday: DateTime(2027, 3, 1),
          courses: courses,
          daySwaps: const [],
          dateEdits: const [],
          settings: settings,
          periods: periods,
        );
        expect(ended.kind, HomeTomorrowKind.termEnded);
      },
    );
  });

  group('TodayViewSnapshot 失效边界与细粒度切片隔离', () {
    final c = TimetableController.instance;
    late Directory tmp;
    late DateTime currentNow;
    late Duration currentTzOffset;
    late DateTime Function() origClock;
    late Duration Function()? origTzProvider;
    late Future<bool> Function() origBindingCheck;
    late Future<TimetableSnapshot> Function(
      String term, {
      TimetableSettings? baseSettings,
    })
    origFetchSnapshot;

    TimetableSnapshot baseSnapshot({
      List<Course>? courses,
      List<PeriodTime>? customPeriods,
      TimetableSettings? settings,
    }) => TimetableSnapshot(
      courses:
          courses ??
          [
            makeCourse(
              id: 'jwxt_math',
              name: '高等数学',
              slots: const [
                CourseSlot(
                  day: 1,
                  startNode: 1,
                  endNode: 2,
                  weeks: '1111111111111111',
                  location: '教一-101',
                ),
              ],
            ),
          ],
      periods: customPeriods ?? TimetableController.defaultPeriods(),
      settings:
          settings ??
          TimetableSettings(
            termCode: '2026-2027-1',
            termStartDate: termStart,
            termStartFromJwxt: true,
          ),
    );

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('tt_today_snapshot_');
      origClock = TimetableController.clock;
      origTzProvider = TimetableController.timeZoneOffsetProvider;
      origBindingCheck = TimetableController.bindingCheck;
      origFetchSnapshot = TimetableController.fetchSnapshot;
      currentNow = DateTime(2026, 9, 7, 7, 30); // 第 1 周周一 07:30
      currentTzOffset = const Duration(hours: 8);
      TimetableStore.debugDirectory = tmp;
      TimetableController.clock = () => currentNow;
      TimetableController.timeZoneOffsetProvider = () => currentTzOffset;
      TimetableController.bindingCheck = () async => true;
      c.debugReset();
      await TimetableStore.saveSnapshot(baseSnapshot());
      await c.ensureStarted();
    });

    tearDown(() async {
      c.debugReset();
      TimetableController.clock = origClock;
      TimetableController.timeZoneOffsetProvider = origTzProvider;
      TimetableController.bindingCheck = origBindingCheck;
      TimetableController.fetchSnapshot = origFetchSnapshot;
      TimetableStore.debugDirectory = null;
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    test('无关状态变动不触发 todayViewListenable 且零重算', () async {
      var todayHits = 0;
      var syncHits = 0;
      var appearanceHits = 0;
      var hostHits = 0;
      void onToday() => todayHits++;
      void onSync() => syncHits++;
      void onAppearance() => appearanceHits++;
      void onHost() => hostHits++;

      c.todayViewListenable.addListener(onToday);
      c.syncStateListenable.addListener(onSync);
      c.appearanceListenable.addListener(onAppearance);
      c.hostStateListenable.addListener(onHost);
      addTearDown(() {
        c.todayViewListenable.removeListener(onToday);
        c.syncStateListenable.removeListener(onSync);
        c.appearanceListenable.removeListener(onAppearance);
        c.hostStateListenable.removeListener(onHost);
      });

      final initial = c.todayViewListenable.value;
      expect(initial.todayCourses.map((e) => e.course.name), ['高等数学']);
      final baseCompute = c.debugTodaySnapshotComputeCount;
      expect(baseCompute, 1);

      // 1. 切换浏览周次：仅触发 viewingWeekListenable，首页快照不重算。
      c.setViewingWeek(4);
      expect(todayHits, 0);
      expect(c.debugTodaySnapshotComputeCount, baseCompute);

      // 2. 纯网格外观设置变动：仅触发 appearanceListenable，首页快照不重算。
      await c.updateSettings(
        c.settingsForEditing.copyWith(
          showGridLines: false,
          periodHeight: 72,
          showLocation: false,
          headerTextSize: 13.0,
        ),
      );
      expect(appearanceHits, greaterThan(0));
      expect(todayHits, 0);
      expect(c.debugTodaySnapshotComputeCount, baseCompute);

      // 3. 小组件展示开关变动：首页快照不重算。
      await c.updateSettings(
        c.settingsForEditing.copyWith(widgetShowTeacher: false),
      );
      expect(todayHits, 0);
      expect(c.debugTodaySnapshotComputeCount, baseCompute);

      // 4. 仅切换课表页浏览的课表（不切换主课表）：hostState 通知，首页快照不重算。
      final imported = await c.importWakeupSchedule(
        WakeupImportResult(
          defaultName: '好友课表',
          snapshot: baseSnapshot(
            courses: [
              makeCourse(
                id: 'friend_1',
                name: '好友课程',
                slots: const [
                  CourseSlot(day: 1, startNode: 1, endNode: 2, weeks: '1111'),
                ],
              ),
            ],
          ),
          courseCount: 1,
          slotCount: 1,
        ),
        name: '好友课表',
      );
      await c.switchViewingSchedule(imported.id);
      expect(hostHits, greaterThan(0));
      expect(todayHits, 0);
      expect(c.debugTodaySnapshotComputeCount, baseCompute);

      // 5. 同步状态波动（失败，未改动课程数据）：syncState 通知，首页快照不重算。
      TimetableController.fetchSnapshot = (_, {baseSettings}) async =>
          throw StateError('模拟网络波动');
      await c.syncFromJwxt();
      expect(syncHits, greaterThan(0));
      expect(todayHits, 0);
      expect(c.debugTodaySnapshotComputeCount, baseCompute);
      expect(identical(c.todayViewListenable.value, initial), isTrue);
    });

    test('跨日、时区、学期/周次、课程、调课覆盖、隐藏、多课表、日程考试、同步与自定义节次均触发失效', () async {
      var todayHits = 0;
      var scheduleViewHits = 0;
      void onToday() => todayHits++;
      void onScheduleView() => scheduleViewHits++;

      c.todayViewListenable.addListener(onToday);
      c.scheduleViewListenable.addListener(onScheduleView);
      addTearDown(() {
        c.todayViewListenable.removeListener(onToday);
        c.scheduleViewListenable.removeListener(onScheduleView);
      });

      expect(
        c.todayViewListenable.value.todayCourses.map((e) => e.course.name),
        ['高等数学'],
      );

      int expectInvalidated(String reason) {
        expect(todayHits, greaterThan(0), reason: reason);
        final hits = todayHits;
        todayHits = 0;
        return hits;
      }

      // 1. 课程增删改（手动课程）。
      final added = await c.addManualCourse(
        makeCourse(
          id: 'manual_1',
          name: '大学物理',
          isManual: true,
          slots: const [
            CourseSlot(day: 1, startNode: 3, endNode: 4, weeks: '1111'),
          ],
        ),
      );
      expectInvalidated('新增手动课应触发 TodayViewSnapshot 失效');
      expect(
        c.todayViewListenable.value.todayCourses.map((e) => e.course.name),
        contains('大学物理'),
      );

      await c.updateManualCourse(added.copyWith(name: '大学物理(改)'));
      expectInvalidated('修改手动课应触发失效');
      expect(
        c.todayViewListenable.value.todayCourses.map((e) => e.course.name),
        contains('大学物理(改)'),
      );

      await c.deleteManualCourse(added.id);
      expectInvalidated('删除手动课应触发失效');
      expect(
        c.todayViewListenable.value.todayCourses.map((e) => e.course.name),
        ['高等数学'],
      );

      // 2. 单日覆盖（CourseDateEdit）。
      final mondayCell = c.cellsForDay(1, 1).first;
      final dateEdit = await c.editOccurrence(mondayCell, location: '新教室-202');
      expect(dateEdit, isNotNull);
      expectInvalidated('单日覆盖应触发失效');
      expect(
        c.todayViewListenable.value.todayCourses.single.slot.location,
        '新教室-202',
      );

      // 3. 调课覆盖（SlotOverride）与整天调课（DaySwap）。
      await c.moveSlot(
        c.jwxtCourses.single,
        0,
        toDay: 2,
        toStartPeriod: 3,
        week: 1,
        scope: MoveScope.thisWeek,
      );
      expectInvalidated('槽位调课覆盖应触发失效');
      expect(c.todayViewListenable.value.todayCourses, isEmpty);

      final swap = await c.addDaySwap(
        DateTime(2026, 9, 7),
        DateTime(2026, 9, 8),
      );
      expect(swap, isNotNull);
      expectInvalidated('整天调课应触发失效');
      expect(
        c.todayViewListenable.value.todayCourses.map((e) => e.course.name),
        ['高等数学'],
      );

      // 撤销调课与单日覆盖同样触发失效，并恢复干净的周一课表。
      expect(await c.removeDaySwap(swap!.id), isTrue);
      expectInvalidated('撤销整天调课应触发失效');
      expect(await c.restoreOverride(c.jwxtCourses.single, 0), isTrue);
      expectInvalidated('撤销槽位调课应触发失效');
      expect(await c.restoreDateEdit(dateEdit!.id), isTrue);
      expectInvalidated('撤销单日覆盖应触发失效');

      // 4. 日程事件与考试变化。
      final exam = await c.addScheduleEvent(
        ScheduleEvent(
          id: 'ev_exam_1',
          kind: ScheduleKind.exam,
          source: ScheduleSource.manual,
          title: '高数期中考试',
          date: DateTime(2026, 9, 7),
          start: const TimeOfDayMinutes(14, 0),
          end: const TimeOfDayMinutes(16, 0),
        ),
      );
      expectInvalidated('新增考试日程应触发失效');
      expect(c.todayViewListenable.value.todayEvents.map((e) => e.title), [
        '高数期中考试',
      ]);

      await c.updateSettings(c.settingsForEditing.copyWith(showExams: false));
      expectInvalidated('关闭显示考试应触发失效');
      expect(c.todayViewListenable.value.todayEvents, isEmpty);

      await c.updateSettings(c.settingsForEditing.copyWith(showExams: true));
      expectInvalidated('开启显示考试应触发失效');
      await c.deleteScheduleEvent(exam.id);
      expectInvalidated('删除日程应触发失效');

      // 5. 学期/周次变化与自定义节次时间变化与隐藏课程。
      await c.updateSettings(
        c.settingsForEditing.copyWith(termStartDate: DateTime(2026, 8, 31)),
      );
      expectInvalidated('开学日变化应触发失效');
      expect(c.todayViewListenable.value.actualWeek, 2);

      final customPeriods = [
        const PeriodTime(node: 1, start: '07:00', end: '07:20'),
        const PeriodTime(node: 2, start: '07:25', end: '07:45'),
        ...TimetableController.defaultPeriods().skip(2),
      ];
      c.debugSetSnapshot(baseSnapshot(customPeriods: customPeriods));
      expectInvalidated('自定义节次时间变化应触发失效');
      expect(
        c.todayViewListenable.value.todayCourses.single.status,
        TodayCourseStatus.ongoing,
      );

      c.debugSetSnapshot(
        baseSnapshot(
          courses: [
            makeCourse(
              id: 'jwxt_math',
              name: '高等数学',
              hidden: true,
              slots: const [
                CourseSlot(
                  day: 1,
                  startNode: 1,
                  endNode: 2,
                  weeks: '1111111111111111',
                ),
              ],
            ),
          ],
        ),
      );
      expectInvalidated('隐藏课程应触发失效');
      expect(c.todayViewListenable.value.todayCourses, isEmpty);

      // 6. 同步完成。
      TimetableController.fetchSnapshot = (_, {baseSettings}) async =>
          baseSnapshot(
            courses: [
              makeCourse(
                id: 'jwxt_discrete',
                name: '离散数学',
                slots: const [
                  CourseSlot(
                    day: 1,
                    startNode: 1,
                    endNode: 2,
                    weeks: '1111111111111111',
                  ),
                ],
              ),
            ],
          );
      await c.syncFromJwxt();
      expectInvalidated('同步完成带来新课程应触发失效');
      expect(
        c.todayViewListenable.value.todayCourses.map((e) => e.course.name),
        ['离散数学'],
      );

      // 7. 多课表主课表切换。
      final imported = await c.importWakeupSchedule(
        WakeupImportResult(
          defaultName: '第二课表',
          snapshot: baseSnapshot(
            courses: [
              makeCourse(
                id: 'imp_1',
                name: '线性代数',
                slots: const [
                  CourseSlot(day: 1, startNode: 1, endNode: 2, weeks: '1111'),
                ],
              ),
            ],
          ),
          courseCount: 1,
          slotCount: 1,
        ),
        name: '第二课表',
      );
      todayHits = 0;
      await c.setPrimarySchedule(imported.id);
      expectInvalidated('切换主课表应触发失效');
      expect(
        c.todayViewListenable.value.todayCourses.map((e) => e.course.name),
        ['线性代数'],
      );

      // 8. 跨自然日、时区变化与分钟推进。
      scheduleViewHits = 0;
      currentNow = DateTime(2026, 9, 8, 7, 30); // 同周周二
      await c.onAppResumed();
      expectInvalidated('跨自然日应触发失效');
      expect(c.todayViewListenable.value.today, DateTime(2026, 9, 8));
      expect(
        scheduleViewHits,
        greaterThan(0),
        reason: '同周跨日也应唤醒 scheduleViewListenable 更新顶栏日期与今日高亮列',
      );

      currentTzOffset = const Duration(hours: 9);
      await c.onAppResumed();
      expectInvalidated('系统时区偏移变化应触发失效');
      expect(
        c.todayViewListenable.value.timeZoneOffset,
        const Duration(hours: 9),
      );

      // 同分钟不重算；推进 1 分钟触发重算。
      expect(c.refreshTodayViewIfNeeded(), isFalse);
      expect(todayHits, 0);
      currentNow = DateTime(2026, 9, 8, 7, 31);
      expect(c.refreshTodayViewIfNeeded(), isTrue);
      expectInvalidated('跨分钟刷新应触发失效');
    });

    test('todayViewSnapshot 同分钟命中缓存，跨分钟与跨日直接读取立即刷新', () {
      currentNow = DateTime(2026, 9, 7, 7, 50, 5);
      c.debugSetSnapshot(baseSnapshot());

      final snapAt750 = c.todayViewSnapshot();
      expect(snapAt750.todayCourses.single.status, TodayCourseStatus.upcoming);

      // 同分钟内重复读取命中 _todaySnapshotKey 缓存、零重算。
      currentNow = DateTime(2026, 9, 7, 7, 50, 45);
      final snapSameMinute = c.todayViewSnapshot();
      expect(identical(snapSameMinute, snapAt750), isTrue);

      // 跨分钟且未显式触发 refreshTodayViewIfNeeded：直接读取立刻刷新状态。
      currentNow = DateTime(2026, 9, 7, 8, 5, 0);
      final snapOngoing = c.todayViewSnapshot();
      expect(identical(snapOngoing, snapAt750), isFalse);
      expect(snapOngoing.todayCourses.single.status, TodayCourseStatus.ongoing);

      // 跨自然日：直接读取立刻切换到新日期快照。
      currentNow = DateTime(2026, 9, 8, 8, 0, 0);
      final snapNextDay = c.todayViewSnapshot();
      expect(snapNextDay.today, DateTime(2026, 9, 8));
      expect(snapNextDay.todayCourses, isEmpty);
    });
  });
}
