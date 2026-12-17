import 'package:flutter_test/flutter_test.dart';

import 'package:nuist_sta_app/mini_apps/timetable/timetable_controller.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_date_edits.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_models.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_schedule_event.dart';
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
}
