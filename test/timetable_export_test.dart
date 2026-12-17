import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nuist_sta_app/core/config/api_endpoints.dart';
import 'package:nuist_sta_app/core/privacy/privacy_consent.dart';
import 'package:nuist_sta_app/core/theme.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_controller.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_export_api.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_export_models.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_copy.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_export_page.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_models.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_page.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_schedule_event.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_store.dart';

final _c = TimetableController.instance;
final _start = DateTime(2026, 9, 7);
const _shareId = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

void _load({bool pending = false}) {
  _c.debugSetSnapshot(
    TimetableSnapshot(
      settings: TimetableSettings(
        termStartDate: pending ? null : _start,
        showExams: false,
      ),
      periods: TimetableController.defaultPeriods(),
      courses: [
        Course(
          id: 'internal-id',
          code: 'private-course-code',
          classId: 'private-class-id',
          name: '测试课程',
          source: CourseSource.jwxt,
          slots: const [
            CourseSlot(
              day: 1,
              startNode: 1,
              endNode: 2,
              weeks: '1101',
              note: '带计算器',
            ),
          ],
        ),
      ],
    ),
  );
}

List<Map<String, Object?>> _items(TimetableExportSnapshot snapshot) =>
    snapshot.payload['items'] as List<Map<String, Object?>>;

const _validSlot = CourseSlot(day: 1, startNode: 1, endNode: 2, weeks: '1');

void _loadCourses(List<Course> courses) {
  _c.debugSetSnapshot(
    TimetableSnapshot(
      settings: TimetableSettings(termStartDate: _start, showExams: false),
      periods: TimetableController.defaultPeriods(),
      courses: courses,
    ),
  );
}

class _FakeApi extends TimetableExportApi {
  final completion = Completer<TimetableWakeupShare>();
  int requests = 0;

  @override
  Future<TimetableWakeupShare> generate(
    TimetableExportSnapshot snapshot, {
    CancelToken? cancelToken,
  }) {
    requests++;
    return completion.future;
  }
}

void main() {
  late Directory tmp;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('tt_export_');
    TimetableStore.debugDirectory = tmp;
    _c.debugReset();
    _load();
    PrivacyConsent.instance.value = PrivacyDecision.accepted;
  });
  tearDown(() {
    PrivacyConsent.instance.value = PrivacyDecision.undecided;
    _c.debugReset();
    TimetableStore.debugDirectory = null;
    tmp.deleteSync(recursive: true);
  });

  test('快照保留跳周、单次修改、整天调课，移除教务编号', () async {
    final cell = _c.cellsForDay(2, 1).single;
    await _c.editOccurrence(cell, location: '临时教室', note: '临时备注');
    await _c.addDaySwap(_start, _start.add(const Duration(days: 1)));
    final snapshot = TimetableExportSnapshot.fromController(_c);
    final items = _items(snapshot);
    expect(items.map((item) => item['date']), [
      '2026-09-08',
      '2026-09-14',
      '2026-09-28',
    ]);
    expect(items[1]['location'], '临时教室');
    expect(items[1]['note'], '临时备注');
    expect(snapshot.courseCount, 1);
    final encoded = jsonEncode(snapshot.payload);
    for (final private in [
      'internal-id',
      'private-course-code',
      'private-class-id',
      'classId',
      'source',
    ]) {
      expect(encoded, isNot(contains(private)));
    }
  });

  test('无固定时间的时段按 noFixedTime 跳过并保留课程名', () {
    _loadCourses([
      const Course(
        id: 'valid',
        name: '正常课程',
        source: CourseSource.jwxt,
        slots: [_validSlot],
      ),
      const Course(
        id: 'no-time',
        name: '无固定时间课程',
        source: CourseSource.jwxt,
        slots: [CourseSlot(day: 0, startNode: 1, endNode: 2, weeks: '1')],
      ),
    ]);
    final snapshot = TimetableExportSnapshot.fromController(_c);
    expect(snapshot.skippedSlots, 1);
    final item = snapshot.skippedItems.single;
    expect(item.courseName, '无固定时间课程');
    expect(item.reason, TimetableExportSkipReason.noFixedTime);
  });

  test('导出按每个时段的课程类型生成名称，保留其他时段的体育项目', () {
    _loadCourses([
      Course(
        id: 'pe',
        name: '体育（1）',
        buildingDisplay: '体育板块场地',
        projectName: '篮球',
        source: CourseSource.jwxt,
        slots: [
          _validSlot.copyWith(kind: CourseKind.standard),
          _validSlot.copyWith(day: 2, kind: CourseKind.pe),
          _validSlot.copyWith(day: 0, kind: CourseKind.lab),
        ],
      ),
    ]);
    final snapshot = TimetableExportSnapshot.fromController(_c);
    expect(_items(snapshot).map((item) => item['title']), ['体育（1）', '体育·篮球']);
    expect(snapshot.skippedItems.single.courseName, '体育（1）');
  });

  test('空周次按 emptyWeeks 跳过，缺少时间时优先 noFixedTime', () {
    _loadCourses([
      const Course(
        id: 'valid',
        name: '正常课程',
        source: CourseSource.jwxt,
        slots: [_validSlot],
      ),
      const Course(
        id: 'empty-weeks',
        name: '空周次课程',
        source: CourseSource.jwxt,
        slots: [CourseSlot(day: 2, startNode: 3, endNode: 4, weeks: '0000')],
      ),
      const Course(
        id: 'both',
        name: '两种原因课程',
        source: CourseSource.jwxt,
        slots: [CourseSlot(day: 1, startNode: 0, endNode: 0, weeks: '')],
      ),
    ]);
    final snapshot = TimetableExportSnapshot.fromController(_c);
    expect(snapshot.skippedSlots, 2);
    expect(snapshot.skippedItems.map((item) => item.courseName), [
      '空周次课程',
      '两种原因课程',
    ]);
    expect(snapshot.skippedItems.map((item) => item.reason), [
      TimetableExportSkipReason.emptyWeeks,
      TimetableExportSkipReason.noFixedTime,
    ]);
  });

  test('隐藏考试仍导出，夜间日程保留精确时间并扩展日期范围', () async {
    for (final kind in ScheduleKind.values) {
      await _c.addScheduleEvent(
        ScheduleEvent(
          id: '',
          kind: kind,
          source: ScheduleSource.manual,
          title: kind == ScheduleKind.exam ? '测试考试' : '测试日程',
          date: _start.add(const Duration(days: 140)),
          start: const TimeOfDayMinutes(21, 30),
          end: const TimeOfDayMinutes(22, 30),
          note: '测试备注',
        ),
      );
    }
    expect(_c.totalWeeks, 20);
    final snapshot = TimetableExportSnapshot.fromController(_c);
    expect(snapshot.examCount, 1);
    expect(snapshot.otherCount, 1);
    expect(snapshot.payload['maxWeeks'], 21);
    final events = _items(snapshot).where((item) => item['kind'] != 'course');
    expect(events.length, 2);
    for (final event in events) {
      expect(event['startTime'], '21:30');
      expect(event['endTime'], '22:30');
      expect(event['note'], '测试备注');
    }
  });

  test('删除课程不再导出，缺失开学日期明确报错', () async {
    await _c.deleteOccurrence(_c.cellsForDay(1, 1).single);
    expect(_items(TimetableExportSnapshot.fromController(_c)).length, 2);
    _load(pending: true);
    expect(
      () => TimetableExportSnapshot.fromController(_c),
      throwsA(isA<TimetableExportException>()),
    );
  });

  test('周日开头设置不影响 WakeUp 导出的真实周日上课日期', () {
    _c.debugSetSnapshot(
      TimetableSnapshot(
        periods: TimetableController.defaultPeriods(),
        settings: TimetableSettings(
          termStartDate: _start, // 2026-09-07
          termStartFromJwxt: true,
          weekStartsOnMonday: false,
        ),
        courses: const [
          Course(
            id: 'sun-course',
            name: '周日选修',
            source: CourseSource.jwxt,
            slots: [CourseSlot(day: 7, startNode: 1, endNode: 2, weeks: '100')],
          ),
        ],
      ),
    );
    final snapshot = TimetableExportSnapshot.fromController(_c);
    final item = _items(snapshot).single;
    expect(item['title'], '周日选修');
    expect(item['date'], '2026-09-13');
  });

  test('公网 API 只上传导出快照，处理成功和上游错误', () async {
    final dio = Dio();
    addTearDown(() => dio.close(force: true));
    var fail = false;
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          expect(options.uri.toString(), kTimetableWakeupEndpoint);
          expect(options.method, 'POST');
          expect(
            options.headers.keys.map((key) => key.toLowerCase()),
            isNot(contains('cookie')),
          );
          expect(
            options.headers.keys.map((key) => key.toLowerCase()),
            isNot(contains('authorization')),
          );
          if (fail) {
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.badResponse,
                response: Response(
                  requestOptions: options,
                  statusCode: 502,
                  data: {'message': 'WakeUp 暂不可用'},
                ),
              ),
            );
          } else {
            handler.resolve(
              Response(
                requestOptions: options,
                statusCode: 200,
                data: {
                  'code': 0,
                  'data': {
                    'shareId': _shareId,
                    'shareText': '分享口令为「$_shareId」',
                  },
                },
              ),
            );
          }
        },
      ),
    );
    final api = TimetableExportApi(dio: dio);
    final snapshot = TimetableExportSnapshot.fromController(_c);
    expect((await api.generate(snapshot)).shareText, '分享口令为「$_shareId」');
    fail = true;
    await expectLater(
      api.generate(snapshot),
      throwsA(
        isA<TimetableExportException>().having(
          (e) => e.message,
          'message',
          'WakeUp 暂不可用',
        ),
      ),
    );
  });

  testWidgets('未同意隐私政策前导出需先经过隐私同意门禁，同意后发送并复制口令', (tester) async {
    PrivacyConsent.instance.value = PrivacyDecision.undecided;
    final blockedApi = _FakeApi();
    addTearDown(blockedApi.close);
    await tester.pumpWidget(
      MaterialApp(
        theme: appLightTheme(),
        home: TimetableExportPage(controller: _c, api: blockedApi),
      ),
    );
    await tester.tap(find.text('生成 WakeUp 口令'));
    await tester.pumpAndSettle();
    expect(find.text('需要同意隐私政策'), findsOneWidget);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(blockedApi.requests, 0);
    expect(PrivacyConsent.instance.value, PrivacyDecision.undecided);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    PrivacyConsent.instance.value = PrivacyDecision.declined;
    final okApi = _FakeApi();
    addTearDown(okApi.close);
    await tester.pumpWidget(
      MaterialApp(
        theme: appLightTheme(),
        home: TimetableExportPage(controller: _c, api: okApi),
      ),
    );
    await tester.tap(find.text('生成 WakeUp 口令'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('同意并继续'));
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pump();
    expect(PrivacyConsent.instance.accepted, isTrue);
    expect(okApi.requests, 1);
  });

  testWidgets('生成期间禁用按钮，成功后自动复制口令且无未导出课时隐藏清单入口', (tester) async {
    final api = _FakeApi();
    addTearDown(api.close);
    String? clipboard;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: appDarkTheme(),
        home: TimetableExportPage(controller: _c, api: api),
      ),
    );
    await tester.tap(find.text('生成 WakeUp 口令'));
    await tester.pump();
    expect(find.text('正在生成…'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.byKey(const Key('timetable_export_generate')),
          )
          .onPressed,
      isNull,
    );
    expect(api.requests, 1);
    api.completion.complete(
      const TimetableWakeupShare(shareText: '分享口令为「$_shareId」'),
    );
    await tester.pumpAndSettle();
    expect(clipboard, '分享口令为「$_shareId」');
    expect(find.byKey(const Key('tt_export_skipped_link')), findsNothing);

    await tester.tap(find.text('复制口令'));
    await tester.pump();
    expect(clipboard, '分享口令为「$_shareId」');
  });

  testWidgets('顶部可直接进入导出页，有未导出课时口令下展示原因清单', (tester) async {
    await tester.pumpWidget(
      MaterialApp(theme: appLightTheme(), home: const TimetablePage()),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('导出到 WakeUp'));
    await tester.pumpAndSettle();
    expect(find.byType(TimetableExportPage), findsOneWidget);
    expect(find.text('生成 WakeUp 口令'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    _loadCourses([
      const Course(
        id: 'valid',
        name: '正常课程',
        source: CourseSource.jwxt,
        slots: [_validSlot],
      ),
      const Course(
        id: 'no-time',
        name: '无固定时间课程',
        source: CourseSource.jwxt,
        slots: [CourseSlot(day: 0, startNode: 1, endNode: 2, weeks: '1')],
      ),
      const Course(
        id: 'empty-weeks',
        name: '空周次课程',
        source: CourseSource.jwxt,
        slots: [CourseSlot(day: 2, startNode: 3, endNode: 4, weeks: '0000')],
      ),
    ]);
    final api = _FakeApi();
    addTearDown(api.close);
    api.completion.complete(
      const TimetableWakeupShare(shareText: '分享口令为「$_shareId」'),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: appLightTheme(),
        home: TimetableExportPage(controller: _c, api: api),
      ),
    );
    await tester.tap(find.text('生成 WakeUp 口令'));
    await tester.pumpAndSettle();
    expect(find.text(TimetableCopy.exportSkippedLinkLabel(2)), findsOneWidget);
    await tester.tap(find.byKey(const Key('tt_export_skipped_link')));
    await tester.pumpAndSettle();
    expect(find.text(TimetableCopy.exportSkippedSheetTitle), findsOneWidget);
    expect(find.text('无固定时间课程'), findsOneWidget);
    expect(find.text(TimetableCopy.exportSkipNoFixedTime), findsOneWidget);
    expect(find.text('空周次课程'), findsOneWidget);
    expect(find.text(TimetableCopy.exportSkipEmptyWeeks), findsOneWidget);
    expect(find.text(TimetableCopy.exportSkippedFooter), findsOneWidget);
    await tester.tap(find.byKey(const Key('tt_export_skipped_got_it')));
    await tester.pumpAndSettle();
    expect(find.text(TimetableCopy.exportSkippedSheetTitle), findsNothing);
  });
}
