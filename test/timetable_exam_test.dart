import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:nuist_sta_app/core/auth/portal_http.dart';
import 'package:nuist_sta_app/core/refresh/silent_refresh.dart';
import 'package:nuist_sta_app/core/theme.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_api.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_controller.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_exam_merge.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_exam_parser.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_exam_settings_page.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_exams_card.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_exams_page.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_models.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_multi_models.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_schedule_event.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_schedule_store.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_store.dart';

Map<String, dynamic> _fixture(String name) =>
    jsonDecode(File('test/fixtures/timetable/$name').readAsStringSync())
        as Map<String, dynamic>;

List<ScheduleEvent> _parse(String name) =>
    ExamParser.parse(_fixture(name)).exams;

final _c = TimetableController.instance;

ScheduleEvent _manual(String id, {ScheduleKind kind = ScheduleKind.exam}) =>
    ScheduleEvent(
      id: id,
      kind: kind,
      source: ScheduleSource.manual,
      title: '测试手动$id',
      date: DateTime(2027, 1, 4),
      start: const TimeOfDayMinutes(9, 0),
      end: const TimeOfDayMinutes(10, 0),
    );

ScheduleEvent _mergeExam(
  String id,
  String title, {
  DateTime? date,
  int sh = 9,
  int sm = 0,
  int eh = 11,
  int em = 0,
  ScheduleSource source = ScheduleSource.manual,
  String location = '',
  String note = '',
  String? courseCode,
}) => ScheduleEvent(
  id: id,
  kind: ScheduleKind.exam,
  source: source,
  title: title,
  date: date ?? DateTime(2026, 10, 20),
  start: TimeOfDayMinutes(sh, sm),
  end: TimeOfDayMinutes(eh, em),
  location: location,
  note: note,
  courseCode: courseCode,
);

void main() {
  group('ExamParser（纯函数）', () {
    test('EX01 EX35 EX36 exam_mock / empty 解析完整、未排跳过且脱敏不落敏感字段', () {
      final r = ExamParser.parse(_fixture('exam_mock.json'));
      expect(r.exams, hasLength(2));
      expect(r.skippedCourseCodes, isEmpty);

      final a = r.exams[0];
      expect(a.kind, ScheduleKind.exam);
      expect(a.source, ScheduleSource.jwxt);
      expect(a.title, '示例课程甲');
      expect(a.courseCode, '00000001');
      expect(a.date, DateTime(2027, 1, 5));
      expect(a.start, const TimeOfDayMinutes(9, 0));
      expect(a.end, const TimeOfDayMinutes(11, 0));
      expect(a.location, '示例楼A101');
      // 教务 BZ 不再同步到 ScheduleEvent.note，保留本地 note 供用户自填。
      expect(a.note, '');
      expect(a.jwxtKey, '00000001|2027-01-05|09:00');
      expect(a.id, 'jwxt-exam:00000001|2027-01-05|09:00');

      final metaA = r.details[a.jwxtKey!];
      expect(metaA, isNotNull);
      expect(metaA!.buildingName, '示例楼');
      expect(metaA.roomName, '示例楼A101');
      expect(metaA.seatNumber, '12');

      final b = r.exams[1];
      expect(b.title, '示例课程乙');
      expect(b.location, '示例楼B202');
      expect(b.note, '');
      expect(r.exams.map((e) => e.courseCode), isNot(contains('00000003')));

      final json = jsonEncode({
        'exams': [for (final e in r.exams) e.toJson()],
        'details': {
          for (final entry in r.details.entries)
            entry.key: entry.value.toJson(),
        },
      });
      for (final s in [
        '202512340001',
        '张老师',
        '李老师',
        'synthetic-',
        'XH',
        'ZJJSXM',
        'KSDM',
      ]) {
        expect(json, isNot(contains(s)), reason: s);
      }

      final empty = ExamParser.parse(_fixture('exam_mock_empty.json'));
      expect(empty.exams, isEmpty);
      expect(empty.skippedCourseCodes, isEmpty);
    });

    test('EX34 EX37 缺失字段保留有效行、location 回退 JXLMC、非法响应整批抛错', () {
      final r = ExamParser.parse(_fixture('exam_mock_missing_fields.json'));
      final e = r.exams.single;
      expect(e.courseCode, '00000006');
      expect(e.title, '示例课程庚（无教室无座位，应保留）');
      expect(e.date, DateTime(2027, 1, 7));
      expect(e.location, '');
      expect(e.note, '');
      expect(r.skippedCourseCodes, containsAll(['00000005', '']));
      expect(r.skippedCourseCodes, isNot(contains('00000006')));

      final rows =
          ((_fixture('exam_mock.json')['datas'] as Map)['cxxsksap']
                  as Map)['rows']
              as List;
      final first = Map<String, Object?>.from(rows[0] as Map);
      final noRoom = ExamParser.parseRow({...first, 'JASMC': ''});
      expect(noRoom, isA<ExamRowOk>());
      expect((noRoom as ExamRowOk).exam.location, '示例楼');
      final none = ExamParser.parseRow({...first, 'JASMC': '', 'JXLMC': ''});
      expect((none as ExamRowOk).exam.location, '');

      expect(
        () => ExamParser.parse({...(_fixture('exam_mock.json')), 'code': '1'}),
        throwsA(isA<ExamResponseError>()),
      );
      expect(() => ExamParser.parse(null), throwsA(isA<ExamResponseError>()));
      expect(
        () => ExamParser.parse({'code': '0', 'datas': {}}),
        throwsA(isA<ExamResponseError>()),
      );
    });

    test('日期/时间格式校验、异常与未排分类及同一 examKey 去重', () {
      expect(ExamParser.parseExamDate('2027-01-05'), DateTime(2027, 1, 5));
      for (final bad in ['2027/01/05', '2027-1-5', '2027-02-30', '20270105']) {
        expect(ExamParser.parseExamDate(bad), isNull, reason: bad);
      }
      Map<String, Object?> row(Map<String, Object?> o) => {
        'KCH': '00000009',
        'KCM': '示例课程',
        'KSRQ': '2027-01-08',
        'KSKSSJ': '09:00',
        'KSJSSJ': '11:00',
        'SFAPSJ': '1',
        ...o,
      };
      expect(ExamParser.parseRow(row({})), isA<ExamRowOk>());
      expect(
        ExamParser.parseRow(row({'KSKSSJ': '9:00'})),
        isA<ExamRowMalformed>(),
      );
      expect(
        ExamParser.parseRow(row({'KSJSSJ': '08:00'})),
        isA<ExamRowMalformed>(),
      );
      expect(ExamParser.parseRow(row({'KCH': ''})), isA<ExamRowMalformed>());
      expect(
        ExamParser.parseRow(row({'SFAPSJ': '0'})),
        isA<ExamRowUnscheduled>(),
      );
      expect(ExamParser.parseRow(row({'KSRQ': ''})), isA<ExamRowUnscheduled>());
      final ok =
          ExamParser.parseRow(row({'JXLMC': '示例楼', 'KCM': ''})) as ExamRowOk;
      expect(ok.exam.location, '示例楼');
      expect(ok.exam.title, '00000009');

      final dedup = ExamParser.parseRows([
        row({}),
        row({'JASMC': '另一间'}),
      ]);
      expect(dedup.exams, hasLength(1));
      expect(dedup.exams.single.location, '');
    });

    test('教务备注不再同步 BZ，并清理旧缓存中的审核生成文案与座位号', () {
      expect(ExamParser.cleanRemark(''), '');
      expect(ExamParser.cleanRemark('带笔'), '带笔');
      expect(ExamParser.cleanRemark('考试审核通过生成考试安排'), '');
      expect(ExamParser.cleanRemark('考试申请审核通过生成'), '');
      expect(
        ExamParser.cleanRemark('  考试审核通过生成考试安排\r\n考试申请审核通过生成\r\n请携带学生证\n带笔'),
        '请携带学生证\n带笔',
      );
      expect(ExamParser.cleanRemark('请确认考试审核通过生成的通知'), '请确认考试审核通过生成的通知');

      final legacyCached = ScheduleEvent(
        id: 'jwxt-exam:00000009|2027-01-08|09:00',
        kind: ScheduleKind.exam,
        source: ScheduleSource.jwxt,
        title: '示例课程',
        date: DateTime(2027, 1, 8),
        start: const TimeOfDayMinutes(9, 0),
        end: const TimeOfDayMinutes(11, 0),
        note: '座位号 12\n考试申请审核通过生成',
        courseCode: '00000009',
      );
      expect(ExamParser.cleanImportedExam(legacyCached).note, isEmpty);

      final manualExam = legacyCached.copyWith(
        source: ScheduleSource.manual,
        note: '考试申请审核通过生成',
      );
      expect(ExamParser.cleanImportedExam(manualExam).note, '考试申请审核通过生成');

      final result = ExamParser.parseRow({
        'KCH': '00000009',
        'KCM': '示例课程',
        'KSRQ': '2027-01-08',
        'KSKSSJ': '09:00',
        'KSJSSJ': '11:00',
        'SFAPSJ': '1',
        'XXXQMC': '校本部',
        'JXLMC': '明德楼',
        'JASMC': '明德楼S301',
        'ZWH': '12',
        'KSMC': '(本)2026-2027-1学期 期末集中考试',
        'BZ': '请携带学生证',
      }) as ExamRowOk;
      expect(result.exam.note, isEmpty);
      expect(result.exam.location, '明德楼S301');
      expect(result.meta.campusName, '校本部');
      expect(result.meta.buildingName, '明德楼');
      expect(result.meta.roomName, '明德楼S301');
      expect(result.meta.seatNumber, '12');
      expect(result.meta.examBatchName, '期末集中考试');
    });

    test('cleanBatchName 清理各类学期前缀', () {
      expect(ExamParser.cleanBatchName('(本)2026-2027-1学期 期末考试'), '期末考试');
      expect(ExamParser.cleanBatchName('（本）2026-2027-1学期 随堂考试'), '随堂考试');
      expect(ExamParser.cleanBatchName('2026-2027-1学期 补考'), '补考');
      expect(ExamParser.cleanBatchName('期末集中考试'), '期末集中考试');
      expect(ExamParser.cleanBatchName('  '), '');
    });

    test('parseUnscheduled 解析 cxyxkwapkwdkc.do、按 KCH 去重且不落敏感字段', () {
      final parsed = ExamParser.parseUnscheduled({
        'code': '0',
        'datas': {
          'cxyxkwapkwdkc': {
            'rows': [
              {
                'KCH': 'CS101',
                'KCM': '操作系统',
                'ZJJSXM': '周老师',
                'XH': '202512340001',
                'XSBH': '202512340001',
              },
              {'KCH': 'CS101', 'KCM': '操作系统重复行', 'ZJJSXM': '钱老师'},
              {'KCH': '', 'KCM': '缺课程号应跳过'},
              {'KCH': 'CS102', 'KCM': '编译原理', 'ZJJSXM': ''},
            ],
          },
        },
      });
      expect(parsed, hasLength(2));
      expect(parsed[0].courseCode, 'CS101');
      expect(parsed[0].courseName, '操作系统');
      expect(parsed[0].teacher, '周老师');
      expect(parsed[1].courseCode, 'CS102');
      expect(parsed[1].courseName, '编译原理');
      expect(parsed[1].teacher, '');

      final serialized = jsonEncode([for (final c in parsed) c.toJson()]);
      expect(serialized, isNot(contains('202512340001')));
      expect(serialized, isNot(contains('XH')));
      expect(serialized, isNot(contains('XSBH')));

      expect(
        () => ExamParser.parseUnscheduled({'code': '1', 'datas': {}}),
        throwsA(isA<ExamResponseError>()),
      );
      expect(
        () => ExamParser.parseUnscheduled({'code': '0', 'datas': {}}),
        throwsA(isA<ExamResponseError>()),
      );
    });
  });

  group('TimetableApi.fetchExams', () {
    tearDown(() => TimetableApi.debugPost = null);

    test('请求 studentWdksapApp cxxsksap.do，表单 requestParamStr 带学期', () async {
      Uri? url;
      Map<String, String>? form;
      TimetableApi.debugPost = (u, f) async {
        url = u;
        form = f;
        return _fixture('exam_mock.json');
      };
      final exams = await TimetableApi.fetchExams('2026-2027-1');
      expect(exams, hasLength(2));
      expect(
        url!.path,
        endsWith('/jwapp/sys/studentWdksapApp/WdksapController/cxxsksap.do'),
      );
      expect(form!.keys, ['requestParamStr']);
      final p = jsonDecode(form!['requestParamStr']!) as Map<String, dynamic>;
      expect(p['XNXQDM'], '2026-2027-1');
      expect(p['*order'], '-KSRQ,-KSSJMS');
    });

    test('非 JSON → 抛错', () async {
      TimetableApi.debugPost = (u, f) async => null;
      await expectLater(
        TimetableApi.fetchExams('2026-2027-1'),
        throwsA(isA<ExamResponseError>()),
      );
    });

    test('fetchUnscheduledExams 请求 cxyxkwapkwdkc.do 并携带 XNXQDM', () async {
      Uri? url;
      Map<String, String>? form;
      TimetableApi.debugPost = (u, f) async {
        url = u;
        form = f;
        return {
          'code': '0',
          'datas': {
            'cxyxkwapkwdkc': {
              'rows': [
                {'KCH': 'CS201', 'KCM': '软件工程', 'ZJJSXM': '吴老师'},
              ],
            },
          },
        };
      };
      final courses = await TimetableApi.fetchUnscheduledExams('2026-2027-1');
      expect(courses, hasLength(1));
      expect(courses.single.courseCode, 'CS201');
      expect(courses.single.courseName, '软件工程');
      expect(
        url!.path,
        endsWith('/jwapp/sys/studentWdksapApp/modules/wdksap/cxyxkwapkwdkc.do'),
      );
      expect(form, {'XNXQDM': '2026-2027-1'});
    });
  });

  group('同步集成（TimetableController）', () {
    late Directory tmp;
    final now = DateTime(2026, 12, 1, 8);
    final origFetchExams = TimetableController.fetchExams;
    final origFetchSnapshot = TimetableController.fetchSnapshot;
    final origClock = TimetableController.clock;
    final origSyncClock = TimetableController.syncClock;
    final origBinding = TimetableController.bindingCheck;
    var examCalls = 0;
    Future<List<ScheduleEvent>?> Function(String term) exams = (_) async =>
        const [];

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('tt_exam_fetch');
      TimetableStore.debugDirectory = tmp;
      examCalls = 0;
      TimetableController.clock = () => DateTime(2026, 12, 1);
      TimetableController.syncClock = () => now;
      TimetableController.bindingCheck = () async => true;
      TimetableController.fetchSnapshot = (term, {baseSettings}) async =>
          TimetableSnapshot(
            courses: const [
              Course(
                id: 'j1',
                name: '示例课程甲',
                source: CourseSource.jwxt,
                slots: [
                  CourseSlot(
                    day: 1,
                    startNode: 1,
                    endNode: 2,
                    weeks: '1111111111111111',
                  ),
                ],
              ),
            ],
            periods: TimetableController.defaultPeriods(),
            settings: (baseSettings ?? const TimetableSettings()).copyWith(
              termCode: '2026-2027-1',
            ),
          );
      TimetableController.fetchExams = (term) {
        examCalls++;
        return exams(term);
      };
      _c.debugReset();
      await _c.ensureStarted();
    });

    tearDown(() async {
      TimetableController.fetchExams = origFetchExams;
      TimetableController.fetchSnapshot = origFetchSnapshot;
      TimetableController.clock = origClock;
      TimetableController.syncClock = origSyncClock;
      TimetableController.bindingCheck = origBinding;
      TimetableStore.debugDirectory = null;
      _c.debugReset();
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    List<ScheduleEvent> jwxtExams() => [
      for (final e in _c.scheduleEvents)
        if (e.isFromJwxt) e,
    ];

    test('EX01 课表成功后拉考试并入库；学号、教师等不进 schedule_events.json', () async {
      exams = (_) async => _parse('exam_mock.json');
      await _c.syncFromJwxt();
      expect(examCalls, 1);
      expect(_c.statusIsSuccess, isTrue);
      expect(jwxtExams().map((e) => e.courseCode), ['00000001', '00000002']);
      final raw = File('${tmp.path}/${ScheduleStore.scheduleEventsFile}')
          .readAsStringSync();
      expect(raw, contains('示例课程甲'));
      for (final s in ['202512340001', '张老师', 'synthetic-', 'ZJJSXM']) {
        expect(raw, isNot(contains(s)), reason: s);
      }
    });

    test('EX08 关闭课表考试显示仍同步入库，考试卡片与列表查询保留数据', () async {
      await _c.updateSettings(_c.settingsForEditing.copyWith(showExams: false));
      exams = (_) async => _parse('exam_mock.json');
      await _c.syncFromJwxt();
      expect(_c.settings.showExams, isFalse);
      expect(examCalls, 1);
      expect(jwxtExams(), hasLength(2));
      expect(
        (await ScheduleStore.readEvents()).where((e) => e.isFromJwxt),
        hasLength(2),
      );
      final storedIds = jwxtExams().map((e) => e.id).toSet();
      expect(upcomingExams(_c, today: now).map((e) => e.id).toSet(), storedIds);
      expect(
        pastExams(_c, today: DateTime(2027, 2)).map((e) => e.id).toSet(),
        storedIds,
      );
      final examDate = jwxtExams().first.date;
      expect(_c.scheduleEventsOn(examDate), isEmpty);
      await _c.updateSettings(_c.settings.copyWith(showExams: true));
      expect(_c.scheduleEventsOn(examDate), hasLength(2));
      expect(examCalls, 1, reason: '切换显示无需重新拉取考试');
    });

    test('EX33 exam_mock_empty.json：清掉教务考试，手动日程保留', () async {
      exams = (_) async => _parse('exam_mock.json');
      await _c.syncFromJwxt();
      await _c.addScheduleEvent(_manual('m1'));
      await _c.addScheduleEvent(_manual('m2', kind: ScheduleKind.other));
      final manualBefore = [
        for (final e in _c.scheduleEvents)
          if (!e.isFromJwxt) jsonEncode(e.toJson()),
      ];
      exams = (_) async => _parse('exam_mock_empty.json');
      await _c.syncFromJwxt();
      expect(_c.statusIsSuccess, isTrue);
      expect(jwxtExams(), isEmpty);
      expect([
        for (final e in _c.scheduleEvents)
          if (!e.isFromJwxt) jsonEncode(e.toJson()),
      ], manualBefore);
      expect(_c.scheduleEvents.map((e) => e.id), containsAll(['m1', 'm2']));
    });

    test('EX34 exam_mock_missing_fields.json：只入库第 4 行（整批成功）', () async {
      exams = (_) async => _parse('exam_mock_missing_fields.json');
      await _c.syncFromJwxt();
      expect(_c.statusIsSuccess, isTrue);
      expect(jwxtExams().single.courseCode, '00000006');
    });

    test('EX14 EX15 EX19 覆盖记录：考试不变时保留，教务改了时间后清除', () async {
      exams = (_) async => _parse('exam_mock.json');
      await _c.syncFromJwxt();
      final a = jwxtExams().firstWhere((e) => e.courseCode == '00000001');
      await _c.updateScheduleEvent(a.copyWith(location: '测试楼自改'));
      final key = a.jwxtKey!;
      expect(_c.isJwxtOverridden(examKey: key), isTrue);

      await _c.syncFromJwxt();
      expect(_c.isJwxtOverridden(examKey: key), isTrue);
      expect(
        _c.scheduleEvents.firstWhere((e) => e.id == a.id).location,
        '测试楼自改',
      );
      expect((await ScheduleStore.readExamOverrides()).keys, contains(key));

      final changed = _fixture('exam_mock.json');
      final rows =
          ((changed['datas'] as Map)['cxxsksap'] as Map)['rows'] as List;
      (rows[0] as Map)['KSKSSJ'] = '09:30';
      exams = (_) async => ExamParser.parse(changed).exams;
      await _c.syncFromJwxt();
      expect(_c.isJwxtOverridden(examKey: key), isFalse);
      expect((await ScheduleStore.readExamOverrides()), isEmpty);
      final moved = jwxtExams().firstWhere((e) => e.courseCode == '00000001');
      expect(moved.start, const TimeOfDayMinutes(9, 30));
      expect(moved.id, isNot(a.id));
      expect(_c.scheduleEvents.any((e) => e.id == a.id), isFalse);
      expect(moved.location, '示例楼A101');
    });

    test('只替换了课表拉取的测试不发真实考试请求（默认钩子返回 null，已有考试保留）', () async {
      exams = (_) async => _parse('exam_mock.json');
      await _c.syncFromJwxt();
      TimetableController.fetchExams = origFetchExams;
      await _c.syncFromJwxt();
      expect(_c.statusIsSuccess, isTrue);
      expect(jwxtExams(), hasLength(2));
    });

    test('EX30 课表请求完成后才发考试请求；课表失败不拉考试', () async {
      final order = <String>[];
      final okSnapshot = TimetableController.fetchSnapshot;
      TimetableController.fetchSnapshot = (term, {baseSettings}) async {
        final s = await okSnapshot(term, baseSettings: baseSettings);
        order.add('kb-done');
        return s;
      };
      exams = (_) async {
        order.add('exam');
        return _parse('exam_mock.json');
      };
      await _c.syncFromJwxt();
      expect(order, ['kb-done', 'exam']);

      TimetableController.fetchSnapshot = (term, {baseSettings}) async =>
          throw const JwxtHttpError('kb', 500);
      await _c.syncFromJwxt();
      expect(_c.statusIsSuccess, isFalse);
      expect(examCalls, 1);
    });

    test('EX11 EX31 考试拉取失败（离线/500/timeout/code≠0/跳登录页）：课表照常更新，旧考试保留', () async {
      exams = (_) async => _parse('exam_mock.json');
      await _c.syncFromJwxt();
      final before = jwxtExams().map((e) => e.id).toList();
      final failures = <String, Object>{
        'offline': const SocketException('offline'),
        '500': const JwxtHttpError('cxxsksap.do', 500),
        'timeout': TimeoutException('t'),
        'code≠0': const ExamResponseError('code=1'),
        '跳登录页': const JwxtSessionExpiredError('重新登录后教务仍要求登录'),
      };
      var step = 1;
      for (final entry in failures.entries) {
        final later = now.add(Duration(hours: step++));
        TimetableController.syncClock = () => later;
        exams = (_) async => throw entry.value;
        await _c.syncFromJwxt();
        expect(_c.statusIsSuccess, isTrue, reason: entry.key);
        expect(_c.syncFailure, TimetableSyncFailure.none, reason: entry.key);
        expect(_c.snapshot.lastError, isNull, reason: entry.key);
        expect(_c.lastSyncSuccessAt, later, reason: entry.key);
        expect(
          await ScheduleStore.readLastSyncSuccess(),
          later,
          reason: entry.key,
        );
        expect(jwxtExams().map((e) => e.id), before, reason: entry.key);
        expect(
          (await ScheduleStore.readEvents()).where((e) => e.isFromJwxt),
          hasLength(2),
          reason: entry.key,
        );
      }
    });

    test('EX32 考试失败后：<90 分钟自动不拉；≥90 分钟自动或手动重新拉', () async {
      var t = now;
      TimetableController.syncClock = () => t;
      exams = (_) async => throw const JwxtHttpError('cxxsksap.do', 500);
      expect(await _c.onAppStart(), isTrue);
      expect(examCalls, 1);
      expect(_c.statusIsSuccess, isTrue);

      exams = (_) async => _parse('exam_mock.json');
      t = t.add(const Duration(minutes: 89));
      expect(await _c.onAppStart(), isFalse);
      expect(examCalls, 1);

      t = t.add(const Duration(minutes: 1));
      expect(await _c.onAppStart(), isTrue);
      expect(examCalls, 2);
      expect(jwxtExams(), hasLength(2));

      t = t.add(const Duration(minutes: 1));
      expect((await _c.manualSync()).jwxt, isNotNull);
      expect(examCalls, 3);
    });

    test('EX12 AS09 一次同步只发 1 个考试请求；失败不重试', () async {
      exams = (_) async => _parse('exam_mock.json');
      expect(await _c.onAppStart(), isTrue);
      expect(examCalls, 1);
      exams = (_) async => throw TimeoutException('t');
      final result = await _c.manualSync();
      expect(result.batch.parts['课表'], RefreshStatus.success);
      expect(result.batch.parts['考试安排'], RefreshStatus.failure);
      expect(result.batch.parts['PU'], RefreshStatus.skipped);
      expect(examCalls, 2, reason: 'one request per sync, no retry loop');
      await pumpEventQueue();
      expect(examCalls, 2);
    });

    test('EX18 删除的教务考试同步后仍不显示', () async {
      exams = (_) async => _parse('exam_mock.json');
      await _c.syncFromJwxt();
      final a = jwxtExams().firstWhere((e) => e.courseCode == '00000001');
      expect(await _c.deleteScheduleEvent(a.id), isTrue);
      expect(_c.scheduleEvents.any((e) => e.id == a.id), isFalse);
      await _c.syncFromJwxt();
      expect(_c.scheduleEvents.any((e) => e.id == a.id), isFalse);
      expect(_c.isJwxtOverridden(examKey: a.jwxtKey), isTrue);
      _c.debugReset();
      await _c.ensureStarted();
      expect(_c.scheduleEvents.any((e) => e.id == a.id), isFalse);
    });

    test('EX21 同步失败（课表或考试）时考试覆盖记录保留并继续生效', () async {
      exams = (_) async => _parse('exam_mock.json');
      await _c.syncFromJwxt();
      final a = jwxtExams().firstWhere((e) => e.courseCode == '00000001');
      await _c.updateScheduleEvent(a.copyWith(location: '测试楼自改'));
      final key = a.jwxtKey!;

      final okSnapshot = TimetableController.fetchSnapshot;
      TimetableController.fetchSnapshot = (term, {baseSettings}) async =>
          throw const SocketException('offline');
      await _c.syncFromJwxt();
      expect(_c.statusIsSuccess, isFalse);
      expect(_c.isJwxtOverridden(examKey: key), isTrue);
      expect(
        _c.scheduleEvents.firstWhere((e) => e.id == a.id).location,
        '测试楼自改',
      );

      TimetableController.fetchSnapshot = okSnapshot;
      exams = (_) async => throw TimeoutException('t');
      await _c.syncFromJwxt();
      expect(_c.statusIsSuccess, isTrue);
      expect((await ScheduleStore.readExamOverrides()).keys, [key]);
      expect(
        _c.scheduleEvents.firstWhere((e) => e.id == a.id).location,
        '测试楼自改',
      );
    });

    test('EX25 EX27 解绑：教务考试与教务课、学期信息一起清除；手动考试与「其他」保留并显示', () async {
      final okSnapshot = TimetableController.fetchSnapshot;
      TimetableController.fetchSnapshot = (term, {baseSettings}) async {
        final s = await okSnapshot(term, baseSettings: baseSettings);
        return s.copyWith(
          settings: s.settings.copyWith(
            termStartDate: DateTime(2026, 8, 31),
            termStartFromJwxt: true,
          ),
        );
      };
      exams = (_) async => _parse('exam_mock.json');
      await _c.syncFromJwxt();
      final day = DateTime(2027, 1, 4);
      await _c.addScheduleEvent(_manual('m1'));
      await _c.addScheduleEvent(_manual('m2', kind: ScheduleKind.other));
      expect(_c.jwxtCourses, isNotEmpty);
      expect(_c.settings.termStartDate, isNotNull);

      await _c.handleLogout();
      expect(_c.jwxtCourses, isEmpty);
      expect(_c.settings.termStartDate, isNull);
      expect(jwxtExams(), isEmpty);
      expect(_c.scheduleEventsOn(DateTime(2027, 1, 5)), isEmpty);
      expect(
        (await ScheduleStore.readEvents()).where((e) => e.isFromJwxt),
        isEmpty,
      );
      expect(_c.scheduleEventsOn(day).map((e) => e.id).toSet(), {'m1', 'm2'});
      await _c.updateSettings(_c.settings.copyWith(showExams: false));
      expect(_c.scheduleEventsOn(day).map((e) => e.id), ['m2']);
    });

    test('EX16 手动考试与教务考试完全相同：不去重，两条都在', () async {
      exams = (_) async => _parse('exam_mock.json');
      await _c.syncFromJwxt();
      final a = jwxtExams().firstWhere((e) => e.courseCode == '00000001');
      await _c.addScheduleEvent(
        a.copyWith(id: 'dup', source: ScheduleSource.manual),
      );
      final sameDay = _c.scheduleEventsOn(a.date);
      expect(sameDay.where((e) => e.title == a.title), hasLength(2));
      expect(sameDay.map((e) => e.id), containsAll([a.id, 'dup']));
    });

    test('EX38 同步后存储文件与日志都不含学号、教师名、XH、XSBH', () async {
      final logs = <String>[];
      final events = <Map<String, Object?>>[];
      final origLogger = portalLogger;
      final origEventLogger = portalEventLogger;
      final origDebugPrint = debugPrint;
      portalLogger = logs.add;
      portalEventLogger = (event, fields) =>
          events.add({'event': event, 'attrs': fields});
      debugPrint = (String? m, {int? wrapWidth}) => logs.add('$m');
      addTearDown(() {
        portalLogger = origLogger;
        portalEventLogger = origEventLogger;
        debugPrint = origDebugPrint;
        TimetableApi.debugPost = null;
      });
      final mock = _fixture('exam_mock.json');
      final rows = ((mock['datas'] as Map)['cxxsksap'] as Map)['rows'] as List;
      rows.add({...(rows[0] as Map), 'KCH': '00000009', 'KSRQ': '2027/01/09'});
      TimetableApi.debugPost = (u, f) async => mock;
      TimetableController.fetchExams = (term) {
        examCalls++;
        return TimetableApi.fetchExams(term);
      };
      await _c.syncFromJwxt();
      expect(jwxtExams(), hasLength(2));
      final skipped = events.singleWhere(
        (event) => event['event'] == 'exams.records_skipped',
      );
      expect((skipped['attrs'] as Map)['skipped_count'], 1);
      expect(logs.join('\n'), isNot(contains('00000009')));

      final stored = [
        for (final f in tmp.listSync(recursive: true).whereType<File>())
          f.readAsStringSync(),
      ].join('\n');
      final logText = '${logs.join('\n')}\n${jsonEncode(events)}';
      expect(logText, isNot(contains('00000009')));
      for (final s in [
        '202512340001',
        '张老师',
        '李老师',
        '王老师',
        'XH',
        'XSBH',
        'ZJJSXM',
      ]) {
        expect(stored, isNot(contains(s)), reason: 'storage: $s');
        expect(logText, isNot(contains(s)), reason: 'log: $s');
      }
    });
  });

  group('normalizeExamTitle & mergeExams', () {
    test('normalizeExamTitle 去空白与全半角括号归一，不影响 normalizeCourseName', () {
      expect(normalizeExamTitle('  高等数学 (上)  '), '高等数学（上）');
      expect(normalizeExamTitle('高等　数学'), '高等数学');
      expect(normalizeExamTitle('大学 英语（1）'), '大学英语（1）');
      expect(normalizeExamTitle('大学\t英语\n（1）'), '大学英语（1）');
      expect(normalizeExamTitle('测试课程(1)'), normalizeExamTitle('测试课程（1）'));
      expect(normalizeCourseName(' 大学 英语(1) '), '大学 英语（1）');
    });

    test('mergeExams 同日时间重叠合并：教务优先且已有字段不被覆盖；双手动保留先出并补空', () {
      final jwxt = _mergeExam(
        'jwxt-1',
        '高等数学（上）',
        source: ScheduleSource.jwxt,
        courseCode: '00000001',
      );
      final manual = _mergeExam(
        'manual-1',
        '高等数学 (上)',
        sh: 9,
        sm: 30,
        eh: 10,
        em: 30,
        location: '测试楼 A101',
        note: '座位号 12',
      );
      final merged = mergeExams([jwxt, manual]).single;
      expect(merged.id, 'jwxt-1');
      expect(merged.source, ScheduleSource.jwxt);
      expect(merged.title, '高等数学（上）');
      expect(merged.courseCode, '00000001');
      expect(merged.location, '测试楼 A101');
      expect(merged.note, '座位号 12');
      expect(merged.start, const TimeOfDayMinutes(9, 0));
      expect(merged.end, const TimeOfDayMinutes(11, 0));

      final filledJwxt = _mergeExam(
        'jwxt-2',
        '测试课程甲',
        source: ScheduleSource.jwxt,
        location: '教务楼 B202',
        note: '教务备注',
        courseCode: '00000001',
      );
      final kept = mergeExams([
        filledJwxt,
        _mergeExam('manual-2', '测试课程甲', location: '测试楼 A101', note: '座位号 12'),
      ]).single;
      expect(kept.location, '教务楼 B202');
      expect(kept.note, '教务备注');
      expect(kept.courseCode, '00000001');

      final bothManual = mergeExams([
        _mergeExam('m1', '测试课程甲'),
        _mergeExam(
          'm2',
          '测试 课程甲',
          sh: 9,
          sm: 30,
          eh: 10,
          location: '测试楼 A101',
          note: '座位号 12',
        ),
      ]).single;
      expect(bothManual.id, 'm1');
      expect(bothManual.source, ScheduleSource.manual);
      expect(bothManual.location, '测试楼 A101');
      expect(bothManual.note, '座位号 12');
    });

    test('mergeExams 不合并场景（端点相接/课名不同/日期不同/单条原样）', () {
      expect(
        mergeExams([
          _mergeExam('a', '测试课程甲', eh: 11, em: 0),
          _mergeExam('b', '测试课程甲', sh: 11, sm: 0, eh: 13, em: 0),
        ]).map((e) => e.id),
        ['a', 'b'],
      );
      expect(
        mergeExams([
          _mergeExam('a', '测试课程甲'),
          _mergeExam('b', '测试课程乙', sh: 10, eh: 12),
        ]).map((e) => e.id),
        ['a', 'b'],
      );
      expect(
        mergeExams([
          _mergeExam('a', '测试课程甲'),
          _mergeExam('b', '测试课程甲', date: DateTime(2026, 10, 21)),
        ]).map((e) => e.id),
        ['a', 'b'],
      );
      expect(mergeExams([_mergeExam('m', '测试课程甲')]).single.id, 'm');
      expect(
        mergeExams([
          _mergeExam(
            'j',
            '测试课程乙',
            source: ScheduleSource.jwxt,
            courseCode: '00000002',
          ),
        ]).single.id,
        'j',
      );
    });

    test('showExams=false 时仍返回去重后的考试（教务优先）', () async {
      final tmp = await Directory.systemTemp.createTemp('tt_exam_merge');
      final origClock = TimetableController.clock;
      final origBinding = TimetableController.bindingCheck;
      final origFetch = TimetableController.fetchSnapshot;
      addTearDown(() async {
        TimetableController.clock = origClock;
        TimetableController.bindingCheck = origBinding;
        TimetableController.fetchSnapshot = origFetch;
        TimetableStore.debugDirectory = null;
        _c.debugReset();
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });
      TimetableStore.debugDirectory = tmp;
      _c.debugReset();
      TimetableController.bindingCheck = () async => true;
      TimetableController.fetchSnapshot = (term, {baseSettings}) async =>
          throw const SocketException('offline (test)');
      final today = DateTime(2026, 10, 12);
      final day = DateTime(2026, 10, 20);
      TimetableController.clock = () => today;

      _c.debugSetSnapshot(
        TimetableSnapshot(
          courses: const [],
          periods: TimetableController.defaultPeriods(),
          settings: TimetableSettings(
            termStartDate: DateTime(2026, 8, 31),
            showExams: false,
          ),
        ),
      );
      final upcomingJwxt = _mergeExam(
        'jwxt-up',
        '测试课程甲',
        source: ScheduleSource.jwxt,
        courseCode: '00000001',
      );
      final pastJwxt = _mergeExam(
        'jwxt-past',
        '测试课程乙',
        date: DateTime(2026, 10, 11),
        source: ScheduleSource.jwxt,
        courseCode: '00000002',
      );
      await _c.replaceJwxtExams([upcomingJwxt, pastJwxt]);
      await _c.addScheduleEvent(
        _mergeExam(
          'manual-up',
          '测试课程甲',
          sh: 9,
          sm: 30,
          eh: 10,
          location: '测试楼 A101',
          note: '座位号 12',
        ),
      );
      await _c.addScheduleEvent(
        _mergeExam(
          'manual-past',
          '测试课程乙',
          date: DateTime(2026, 10, 11),
          sh: 10,
          eh: 12,
          location: '测试楼 B202',
        ),
      );

      final upcoming = upcomingExams(_c, today: today);
      expect(upcoming, hasLength(1));
      expect(upcoming.single.id, 'jwxt-up');
      expect(upcoming.single.location, '测试楼 A101');
      expect(upcoming.single.note, '座位号 12');

      final past = pastExams(_c, today: today);
      expect(past, hasLength(1));
      expect(past.single.id, 'jwxt-past');
      expect(past.single.location, '测试楼 B202');

      expect(_c.scheduleEventsOn(day), isEmpty);
      expect(_c.scheduleEvents.where((e) => e.isExam), hasLength(4));
    });
  });

  group('jwxt exam overrides & EX28', () {
    late Directory tmp;
    final termStart = DateTime(2026, 8, 31);
    final monday = DateTime(2026, 9, 7);
    List<Course> nextFetch = const [];
    List<ScheduleEvent>? nextExams;
    final origFetchExams = TimetableController.fetchExams;
    final origFetchSnapshot = TimetableController.fetchSnapshot;
    final origClock = TimetableController.clock;
    final origSyncClock = TimetableController.syncClock;
    final origBinding = TimetableController.bindingCheck;

    Course jwxtCourse(
      String id,
      String name, {
      int day = 1,
      String weeks = '1111111111111111',
    }) => Course(
      id: id,
      name: name,
      source: CourseSource.jwxt,
      slots: [
        CourseSlot(
          day: day,
          startNode: 1,
          endNode: 2,
          weeks: weeks,
          teacher: '张老师',
          location: '教一-101',
        ),
      ],
    );

    ScheduleEvent examItem(
      String id,
      String code, {
      DateTime? date,
      int startH = 9,
      int endH = 11,
    }) => ScheduleEvent(
      id: id,
      kind: ScheduleKind.exam,
      source: ScheduleSource.jwxt,
      title: '高等数学考试',
      date: date ?? monday,
      start: TimeOfDayMinutes(startH, 0),
      end: TimeOfDayMinutes(endH, 0),
      location: '教二-201',
      courseCode: code,
    );

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('tt_exam_override');
      TimetableStore.debugDirectory = tmp;
      TimetableController.clock = () => monday;
      TimetableController.bindingCheck = () async => true;
      TimetableController.fetchSnapshot = (term, {baseSettings}) async =>
          TimetableSnapshot(
            courses: nextFetch,
            periods: TimetableController.defaultPeriods(),
            settings: const TimetableSettings(termCode: '2026-2027-1')
                .copyWith(termStartDate: termStart, termStartFromJwxt: true),
          );
      nextExams = null;
      TimetableController.fetchExams = (term) async => nextExams;
      _c.debugReset();
    });

    tearDown(() async {
      TimetableStore.debugDirectory = null;
      TimetableController.clock = origClock;
      TimetableController.syncClock = origSyncClock;
      TimetableController.fetchSnapshot = origFetchSnapshot;
      TimetableController.fetchExams = origFetchExams;
      TimetableController.bindingCheck = origBinding;
      _c.debugReset();
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    test(
      'EX20 edit override survives sync; dropped when key disappears',
      () async {
        await _c.ensureStarted();
        await _c.replaceJwxtExams([
          examItem('e1', 'MATH01'),
          examItem('e2', 'PHY01'),
        ]);
        final key1 = _c.jwxtExamKeyOf('e1')!;
        expect(
          key1,
          ScheduleEvent.examKeyOf(
            'MATH01',
            monday,
            const TimeOfDayMinutes(9, 0),
          ),
        );
        final moved = examItem('e1', 'MATH01').copyWith(
          date: DateTime(2026, 9, 8),
          start: const TimeOfDayMinutes(14, 0),
          end: const TimeOfDayMinutes(16, 0),
          location: '体育馆',
        );
        expect(await _c.updateScheduleEvent(moved), isTrue);
        expect(_c.isJwxtOverridden(examKey: key1), isTrue);
        expect(_c.jwxtExamKeyOf('e1'), key1, reason: 'original key stays');
        await _c.deleteScheduleEvent('e2');
        final key2 = _c.jwxtExamKeyOf('e2')!;

        await _c.replaceJwxtExams([
          examItem('e1-new', 'MATH01'),
          examItem('e3', 'CHEM01', startH: 14, endH: 16),
        ]);
        final e1 = _c.scheduleEvents.firstWhere((e) => e.id == 'e1-new');
        expect(e1.date, DateTime(2026, 9, 8));
        expect(e1.start, const TimeOfDayMinutes(14, 0));
        expect(e1.location, '体育馆');
        expect(_c.isJwxtOverridden(examKey: key1), isTrue);
        expect(_c.isJwxtOverridden(examKey: key2), isFalse);
        expect((await ScheduleStore.readExamOverrides()).keys, [key1]);

        _c.debugReset();
        await _c.ensureStarted();
        expect(_c.isJwxtOverridden(examKey: key1), isTrue);
        expect(await _c.restoreJwxtExam(key1), isTrue);
        final restored = _c.scheduleEvents.firstWhere((e) => e.id == 'e1-new');
        expect(restored.date, monday);
        expect(await _c.restoreJwxtExam(key1), isFalse);

        await _c.replaceJwxtExams(const []);
        expect(_c.scheduleEvents, isEmpty);
      },
    );

    test('EX13 replaceJwxtExams leaves manual events untouched', () async {
      await _c.ensureStarted();
      final manualExam = ScheduleEvent(
        id: 'm1',
        kind: ScheduleKind.exam,
        source: ScheduleSource.manual,
        title: '自加小测',
        date: monday,
        start: const TimeOfDayMinutes(8, 0),
        end: const TimeOfDayMinutes(9, 0),
      );
      await _c.addScheduleEvent(manualExam);
      await _c.addScheduleEvent(
        ScheduleEvent(
          id: 'o1',
          kind: ScheduleKind.other,
          source: ScheduleSource.manual,
          title: '社团活动',
          date: monday,
          start: const TimeOfDayMinutes(20, 0),
          end: const TimeOfDayMinutes(21, 0),
        ),
      );
      await _c.replaceJwxtExams([examItem('e1', 'MATH01')]);
      await _c.replaceJwxtExams([examItem('e2', 'PHY01')]);
      expect(_c.scheduleEvents.map((e) => e.id).toSet(), {'m1', 'o1', 'e2'});
      final m1 = _c.scheduleEvents.firstWhere((e) => e.id == 'm1');
      expect(m1.title, '自加小测');
      expect(m1.source, ScheduleSource.manual);
    });

    test('EX28 rebind + successful sync: matching overrides apply again, stale ones are dropped', () async {
      Course shown(String id) => _c.courses.firstWhere((x) => x.id == id);
      ScheduleEvent eventById(String id) =>
          _c.scheduleEvents.firstWhere((e) => e.id == id);

      nextFetch = [
        jwxtCourse('j1', '高等数学'),
        jwxtCourse('j2', '大学物理', day: 2),
        jwxtCourse('j3', '线性代数', day: 3),
      ];
      nextExams = [
        examItem('e1', 'MATH01'),
        examItem('e2', 'PHY01', startH: 14, endH: 16),
        examItem('e3', 'CHEM01', date: DateTime(2026, 9, 8)),
      ];
      await _c.ensureStarted();
      await _c.syncFromJwxt();
      expect(_c.syncStatus, TimetableSyncStatus.success);
      expect(_c.scheduleEvents.where((e) => e.isFromJwxt), hasLength(3));
      final k1 = _c.jwxtExamKeyOf('e1')!;
      final k2 = _c.jwxtExamKeyOf('e2')!;
      final k3 = _c.jwxtExamKeyOf('e3')!;
      await _c.editJwxtCourse('j1', name: 'A');
      await _c.editJwxtCourse('j2', name: 'B');
      await _c.deleteJwxtCourse('j3');
      await _c.updateScheduleEvent(eventById('e1').copyWith(location: '体育馆'));
      await _c.updateScheduleEvent(eventById('e2').copyWith(location: '操场'));
      await _c.deleteScheduleEvent('e3');

      await _c.handleLogout();
      expect((await ScheduleStore.readCourseEdits()).keys.toSet(), {
        'j1',
        'j2',
        'j3',
      });
      expect((await ScheduleStore.readExamOverrides()).keys.toSet(), {
        k1,
        k2,
        k3,
      });
      expect(_c.courses, isEmpty);
      expect(_c.scheduleEvents.where((e) => e.isFromJwxt), isEmpty);

      nextFetch = [
        jwxtCourse('j1', '高等数学'),
        jwxtCourse('j2', '大学物理', day: 2, weeks: '1111111100000000'),
      ];
      nextExams = [
        examItem('e1', 'MATH01'),
        examItem('e2b', 'PHY01', startH: 15, endH: 17),
      ];
      await _c.syncFromJwxt();
      expect(_c.syncStatus, TimetableSyncStatus.success);
      expect(shown('j1').name, 'A');
      expect(_c.courseEditOf('j2'), isNull);
      expect(shown('j2').name, '大学物理');
      expect(_c.courseEditOf('j3'), isNull);
      expect((await ScheduleStore.readCourseEdits()).keys, ['j1']);
      expect((await ScheduleStore.readExamOverrides()).keys, [k1]);
      expect(eventById('e1').location, '体育馆');
      expect(eventById('e2b').location, '教二-201');
      expect(eventById('e2b').start, const TimeOfDayMinutes(15, 0));
      expect(_c.scheduleEvents.any((e) => e.id == 'e3'), isFalse);
    });
  });

  group('考试元信息、暂未安排考务与本地已考标注', () {
    late Directory tmp;
    final origFetchSnapshot = TimetableController.fetchSnapshot;
    final origFetchExams = TimetableController.fetchExams;
    final origFetchExamsWithMeta = TimetableController.fetchExamsWithMeta;
    final origFetchUnscheduled = TimetableController.fetchUnscheduledExams;
    final origClock = TimetableController.clock;
    final origSyncClock = TimetableController.syncClock;
    final origBinding = TimetableController.bindingCheck;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('tt_exam_meta');
      TimetableStore.debugDirectory = tmp;
      _c.debugReset();
      TimetableController.clock = () => DateTime(2026, 12, 1);
      TimetableController.syncClock = () => DateTime(2026, 12, 1, 8);
      TimetableController.bindingCheck = () async => true;
    });

    tearDown(() async {
      TimetableController.fetchSnapshot = origFetchSnapshot;
      TimetableController.fetchExams = origFetchExams;
      TimetableController.fetchExamsWithMeta = origFetchExamsWithMeta;
      TimetableController.fetchUnscheduledExams = origFetchUnscheduled;
      TimetableController.clock = origClock;
      TimetableController.syncClock = origSyncClock;
      TimetableController.bindingCheck = origBinding;
      TimetableStore.debugDirectory = null;
      _c.debugReset();
      if (tmp.existsSync()) await tmp.delete(recursive: true);
    });

    test('同步落盘 exam_meta.json；未排接口失败降级保留缓存；标注已考与解绑/切学期清理', () async {
      var term = '2026-2027-1';
      var unscheduledShouldFail = false;
      final parsed = ExamParser.parseRow({
        'KCH': 'MATH101',
        'KCM': '高等数学',
        'KSRQ': '2026-12-03',
        'KSKSSJ': '09:00',
        'KSJSSJ': '11:00',
        'SFAPSJ': '1',
        'XXXQMC': '校本部',
        'JXLMC': '明德楼',
        'JASMC': '明德楼S301',
        'ZWH': '18',
        'KSMC': '(本)2026-2027-1学期 期末集中考试',
        'BZ': '考试申请审核通过生成',
      }) as ExamRowOk;

      TimetableController.fetchSnapshot = (t, {baseSettings}) async =>
          TimetableSnapshot(
            courses: const [
              Course(
                id: 'c1',
                name: '高等数学',
                source: CourseSource.jwxt,
                code: 'MATH101',
                slots: [
                  CourseSlot(
                    day: 1,
                    startNode: 1,
                    endNode: 2,
                    weeks: '1111111111111111',
                  ),
                ],
              ),
            ],
            settings: TimetableSettings(
              termCode: term,
              termStartDate: DateTime(2026, 8, 31),
              termStartFromJwxt: true,
            ),
            syncedAt: DateTime(2026, 12, 1, 8),
          );
      TimetableController.fetchExamsWithMeta = (_) async => ExamFetchResult(
        exams: [parsed.exam],
        details: {parsed.exam.jwxtKey!: parsed.meta},
      );
      TimetableController.fetchUnscheduledExams = (_) async {
        if (unscheduledShouldFail) throw const ExamResponseError('offline');
        return const [
          UnscheduledExamCourse(
            courseCode: 'CS301',
            courseName: '操作系统',
            teacher: '周老师',
          ),
          UnscheduledExamCourse(
            courseCode: 'CS302',
            courseName: '计算机网络',
            teacher: '吴老师',
          ),
        ];
      };

      await _c.ensureStarted();
      await _c.syncFromJwxt();
      expect(_c.syncStatus, TimetableSyncStatus.success);
      expect(_c.examDisplayMetaOf(parsed.exam)?.campusName, '校本部');
      expect(_c.examDisplayMetaOf(parsed.exam)?.seatNumber, '18');
      expect(_c.examDisplayMetaOf(parsed.exam)?.examBatchName, '期末集中考试');
      expect(_c.unscheduledExamCourses.map((c) => c.courseCode), [
        'CS301',
        'CS302',
      ]);

      // 未排考务接口失败：不影响已排考试同步，并保留本地未排缓存。
      unscheduledShouldFail = true;
      await _c.syncFromJwxt();
      expect(_c.syncStatus, TimetableSyncStatus.success);
      expect(_c.unscheduledExamCourses.map((c) => c.courseCode), [
        'CS301',
        'CS302',
      ]);

      // 标注为已考试后移入 markedDoneUnscheduledExams，重载后仍保留。
      await _c.markUnscheduledExamDone('CS301');
      expect(_c.unscheduledExamCourses.map((c) => c.courseCode), ['CS302']);
      expect(_c.markedDoneUnscheduledExams.map((c) => c.courseCode), ['CS301']);

      _c.debugReset();
      await _c.ensureStarted();
      expect(_c.unscheduledExamCourses.map((c) => c.courseCode), ['CS302']);
      expect(_c.markedDoneUnscheduledExams.map((c) => c.courseCode), ['CS301']);

      // 取消标注后回到未排考务列表。
      await _c.unmarkUnscheduledExamDone('CS301');
      expect(_c.unscheduledExamCourses.map((c) => c.courseCode), [
        'CS301',
        'CS302',
      ]);
      expect(_c.markedDoneUnscheduledExams, isEmpty);

      // 为 CS302 添加手动考试后，CS302 自动从「暂未安排考务」隐藏；删除后恢复。
      final manual = await _c.addScheduleEvent(
        ScheduleEvent(
          id: '',
          kind: ScheduleKind.exam,
          source: ScheduleSource.manual,
          title: '计算机网络',
          date: DateTime(2026, 12, 10),
          start: const TimeOfDayMinutes(14, 0),
          end: const TimeOfDayMinutes(16, 0),
          location: '明德楼S201',
          courseCode: 'CS302',
        ),
      );
      expect(_c.unscheduledExamCourses.map((c) => c.courseCode), ['CS301']);
      await _c.deleteScheduleEvent(manual.id);
      expect(_c.unscheduledExamCourses.map((c) => c.courseCode), [
        'CS301',
        'CS302',
      ]);

      // 切换学期后清理上一学期的本地已考标注与元信息。
      await _c.markUnscheduledExamDone('CS301');
      term = '2026-2027-2';
      unscheduledShouldFail = false;
      TimetableController.fetchUnscheduledExams = (_) async => const [
        UnscheduledExamCourse(courseCode: 'CS301', courseName: '操作系统'),
      ];
      await _c.syncFromJwxt();
      expect(_c.markedDoneUnscheduledExams, isEmpty);
      expect(_c.unscheduledExamCourses.map((c) => c.courseCode), ['CS301']);

      // 解绑门户时清理 exam_meta.json。
      await _c.markUnscheduledExamDone('CS301');
      await _c.handleLogout();
      expect(_c.examMeta.isEmpty, isTrue);
      expect((await ScheduleStore.readExamMeta()).isEmpty, isTrue);
    });

    test('syncHistoricalTerm 保留同期未排与已考标注，空结果清理过期详情，跨学期不混用', () async {
      await _c.ensureStarted();
      final origHistorical = TimetableController.fetchHistoricalSnapshot;
      addTearDown(
        () => TimetableController.fetchHistoricalSnapshot = origHistorical,
      );
      TimetableController.fetchHistoricalSnapshot = (t, {baseSettings}) async =>
          TimetableSnapshot(
            courses: const [],
            settings: TimetableSettings(
              termCode: t,
              termStartDate: DateTime(2026, 2, 23),
              termStartFromJwxt: true,
            ),
            syncedAt: DateTime(2026, 12, 1, 9),
          );
      TimetableController.fetchExamsWithMeta = (_) async =>
          const ExamFetchResult(exams: [], details: {});

      const term = '2025-2026-2';
      final scheduleId = sanitizeScheduleId('jwxt_$term');
      final exam = ExamParser.parseRow({
        'KCH': 'MATH101',
        'KCM': '高等数学',
        'KSRQ': '2026-06-20',
        'KSKSSJ': '09:00',
        'KSJSSJ': '11:00',
        'SFAPSJ': '1',
        'XXXQMC': '校本部',
        'JXLMC': '明德楼',
        'JASMC': '明德楼S301',
        'ZWH': '18',
      }) as ExamRowOk;
      const course = UnscheduledExamCourse(
        courseCode: 'CS301',
        courseName: '操作系统',
        teacher: '周老师',
      );
      Future<void> seedHistoryMeta(String metaTerm) =>
          TimetableStore.withScheduleScope(
            scheduleId,
            () => ScheduleStore.saveExamMeta(
              ExamMetaData(
                termCode: metaTerm,
                details: {exam.exam.jwxtKey!: exam.meta},
                unscheduledCourses: const [course],
                markedDoneCourseCodes: const {'CS301'},
              ),
            ),
          );
      Future<ExamMetaData> readHistoryMeta() =>
          TimetableStore.withScheduleScope(
            scheduleId,
            ScheduleStore.readExamMeta,
          );

      // 同一学期重拉且教务返回空考试：清空过期考场详情，保留未排课程与已考标注。
      await seedHistoryMeta(term);
      final sameMeta = await _c.syncHistoricalTerm(term);
      expect(sameMeta.termCode, term);
      final kept = await readHistoryMeta();
      expect(kept.termCode, term);
      expect(kept.details, isEmpty);
      expect(kept.unscheduledCourses.map((c) => c.courseCode), ['CS301']);
      expect(kept.markedDoneCourseCodes, {'CS301'});

      // 存储里是别的学期的数据：不带入本学期。
      await seedHistoryMeta('2024-2025-1');
      await _c.syncHistoricalTerm(term);
      final cleared = await readHistoryMeta();
      expect(cleared.details, isEmpty);
      expect(cleared.unscheduledCourses, isEmpty);
      expect(cleared.markedDoneCourseCodes, isEmpty);
    });

    test('清空教务考试本地备注恢复原值时自动移除 ExamOverride', () async {
      await _c.ensureStarted();
      final exam = ScheduleEvent(
        id: 'jwxt-exam:MATH01|2026-12-03|09:00',
        kind: ScheduleKind.exam,
        source: ScheduleSource.jwxt,
        title: '高等数学',
        date: DateTime(2026, 12, 3),
        start: const TimeOfDayMinutes(9, 0),
        end: const TimeOfDayMinutes(11, 0),
        location: '明德楼S301',
        courseCode: 'MATH01',
      );
      await _c.replaceJwxtExams([exam]);
      final key = exam.jwxtKey!;
      expect(_c.isJwxtOverridden(examKey: key), isFalse);

      await _c.updateScheduleEvent(exam.copyWith(note: '带计算器'));
      expect(_c.isJwxtOverridden(examKey: key), isTrue);

      await _c.updateScheduleEvent(exam.copyWith(note: ''));
      expect(_c.isJwxtOverridden(examKey: key), isFalse);
      expect(await ScheduleStore.readExamOverrides(), isEmpty);
    });

    test('mergedExamById 返回合并后的补全字段，且不污染原始事件索引', () async {
      await _c.ensureStarted();
      final jwxtExam = ScheduleEvent(
        id: 'jwxt-exam:MATH01|2026-12-03|09:00',
        kind: ScheduleKind.exam,
        source: ScheduleSource.jwxt,
        title: '高等数学',
        date: DateTime(2026, 12, 3),
        start: const TimeOfDayMinutes(9, 0),
        end: const TimeOfDayMinutes(11, 0),
        location: '',
        courseCode: 'MATH01',
      );
      await _c.replaceJwxtExams([jwxtExam]);
      await _c.addScheduleEvent(
        ScheduleEvent(
          id: '',
          kind: ScheduleKind.exam,
          source: ScheduleSource.manual,
          title: '高等数学',
          date: DateTime(2026, 12, 3),
          start: const TimeOfDayMinutes(9, 0),
          end: const TimeOfDayMinutes(11, 0),
          location: '明德楼N202',
        ),
      );
      expect(_c.mergedExamById(jwxtExam.id)?.location, '明德楼N202');
      expect(_c.scheduleEventById(jwxtExam.id)?.location, isEmpty);
    });
  });

  group('考试卡片与考试安排页组件交互', () {
    late Directory tmp;
    final today = DateTime(2026, 12, 1);
    final origClock = TimetableController.clock;
    final origBinding = TimetableController.bindingCheck;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('tt_exam_ui');
      TimetableStore.debugDirectory = tmp;
      _c.debugReset();
      TimetableController.clock = () => today;
      TimetableController.bindingCheck = () async => false;
    });

    tearDown(() async {
      TimetableController.clock = origClock;
      TimetableController.bindingCheck = origBinding;
      TimetableStore.debugDirectory = null;
      _c.debugReset();
      if (tmp.existsSync()) await tmp.delete(recursive: true);
    });

    Future<void> seedSampleExamState() async {
      _c.debugSetSnapshot(
        TimetableSnapshot(
          courses: const [
            Course(
              id: 'c1',
              name: '离散数学',
              source: CourseSource.jwxt,
              code: 'DISC01',
              slots: [
                CourseSlot(
                  day: 1,
                  startNode: 1,
                  endNode: 2,
                  weeks: '1111111111111111',
                ),
              ],
            ),
          ],
          settings: TimetableSettings(
            termCode: '2026-2027-1',
            termStartDate: DateTime(2026, 8, 31),
            termStartFromJwxt: true,
          ),
          syncedAt: DateTime(2026, 12, 1, 8),
        ),
      );
      final upcomingExam = ScheduleEvent(
        id: 'jwxt-exam:MATH01|2026-12-02|09:00',
        kind: ScheduleKind.exam,
        source: ScheduleSource.jwxt,
        title: '高等数学',
        date: DateTime(2026, 12, 2),
        start: const TimeOfDayMinutes(9, 0),
        end: const TimeOfDayMinutes(11, 0),
        location: '明德楼S301',
        note: '',
        courseCode: 'MATH01',
      );
      final pastExam = ScheduleEvent(
        id: 'jwxt-exam:HIST01|2026-11-20|14:00',
        kind: ScheduleKind.exam,
        source: ScheduleSource.jwxt,
        title: '近代史纲要',
        date: DateTime(2026, 11, 20),
        start: const TimeOfDayMinutes(14, 0),
        end: const TimeOfDayMinutes(16, 0),
        location: '尚贤楼201',
        courseCode: 'HIST01',
      );
      await _c.replaceJwxtExams([upcomingExam, pastExam]);
      await _c.saveExamMeta(
        ExamMetaData(
          termCode: '2026-2027-1',
          details: {
            upcomingExam.jwxtKey!: const ExamDisplayMeta(
              campusName: '校本部',
              buildingName: '明德楼',
              roomName: '明德楼S301',
              seatNumber: '08',
              examBatchName: '期末集中考试',
            ),
            pastExam.jwxtKey!: const ExamDisplayMeta(
              campusName: '校本部',
              buildingName: '尚贤楼',
              roomName: '尚贤楼201',
              seatNumber: '15',
            ),
          },
          unscheduledCourses: const [
            UnscheduledExamCourse(
              courseCode: 'OS101',
              courseName: '操作系统',
              teacher: '周老师',
            ),
            UnscheduledExamCourse(
              courseCode: 'NET101',
              courseName: '计算机网络',
              teacher: '吴老师',
            ),
          ],
        ),
      );
      // 给高等数学添加本地用户备注，验证卡片第 2 行右侧展示。
      await _c.updateScheduleEvent(upcomingExam.copyWith(note: '带计算器'));
    }

    test('同日考试在结束前保留，恰好结束及之后移入已结束', () async {
      await seedSampleExamState();
      final before = DateTime(2026, 12, 2, 10, 59, 59, 999);
      final end = DateTime(2026, 12, 2, 11);
      expect(upcomingExams(_c, today: before).single.title, '高等数学');
      expect(pastExams(_c, today: before).map((e) => e.title), ['近代史纲要']);
      expect(upcomingExams(_c, today: end), isEmpty);
      expect(pastExams(_c, today: end).map((e) => e.title), ['高等数学', '近代史纲要']);
      expect(
        upcomingExams(_c, today: end.add(const Duration(seconds: 1))),
        isEmpty,
      );
    });

    testWidgets('停留主页到考试结束时自动隐藏卡片，回前台也立即重算', (tester) async {
      void background() {
        for (final state in [
          AppLifecycleState.inactive,
          AppLifecycleState.hidden,
          AppLifecycleState.paused,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
      }

      void resume() {
        for (final state in [
          AppLifecycleState.hidden,
          AppLifecycleState.inactive,
          AppLifecycleState.resumed,
        ]) {
          tester.binding.handleAppLifecycleStateChanged(state);
        }
      }

      await tester.runAsync(seedSampleExamState);
      var now = DateTime(2026, 12, 2, 10, 59);
      TimetableController.clock = () => now;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: const TimetableExamsCard())),
      );
      await tester.pump();
      expect(find.text('高等数学'), findsOneWidget);
      now = DateTime(2026, 12, 2, 11);
      await tester.pump(const Duration(minutes: 1));
      expect(find.text('高等数学'), findsNothing);
      expect(find.text('考试安排'), findsOneWidget);
      expect(find.byKey(const Key('exams_card_empty')), findsOneWidget);
      // 重新进入尚未结束的时刻后切后台，在后台跨过结束点。
      now = DateTime(2026, 12, 2, 10, 59);
      background();
      resume();
      await tester.pump();
      expect(find.text('高等数学'), findsOneWidget);
      background();
      now = DateTime(2026, 12, 2, 11);
      resume();
      await tester.pump();
      expect(find.text('高等数学'), findsNothing);
      expect(find.byKey(const Key('exams_card_empty')), findsOneWidget);
    });

    testWidgets('主页考试卡片默认复用 TimetableController.clock，浅色倒计时胶囊满足 WCAG 对比度', (
      tester,
    ) async {
      await tester.runAsync(seedSampleExamState);
      // 不传 now 时应复用 TimetableController.clock（2026-12-01），使 12-02 显示为「明天」。
      await tester.pumpWidget(
        MaterialApp(
          theme: appLightTheme(),
          home: Scaffold(
            body: Column(
              children: [
                const TimetableExamsCard(),
                ExamCountdownBadge(
                  key: Key('light_accent_badge'),
                  today: DateTime(2026, 12, 1),
                  date: DateTime(2026, 12, 1),
                  examAccent: Color(0xFFFDE68A),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('高等数学'), findsOneWidget);
      expect(find.text('明天'), findsOneWidget);
      expect(find.text('明德楼S301'), findsOneWidget);
      expect(find.text('08号座'), findsOneWidget);
      expect(find.textContaining('校本部'), findsNothing);
      expect(find.byKey(const Key('exams_card_exam_pill')), findsNothing);

      final badgeText = tester.widget<Text>(
        find.descendant(
          of: find.byKey(const Key('light_accent_badge')),
          matching: find.byType(Text),
        ),
      );
      final fgLum = badgeText.style!.color!.computeLuminance();
      final bgLum = const Color(0xFFFDE68A).computeLuminance();
      final ratio =
          (fgLum > bgLum ? fgLum + 0.05 : bgLum + 0.05) /
          (fgLum > bgLum ? bgLum + 0.05 : fgLum + 0.05);
      expect(ratio, greaterThanOrEqualTo(4.5));
    });

    testWidgets('考试安排全屏页：三行卡片、折叠分组、详情弹层、原地备注、立即跳转与连续点击', (tester) async {
      await tester.runAsync(seedSampleExamState);
      final pushedTargets = <String>[];
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => TimetableExamsPage(now: () => today),
          ),
          GoRoute(
            path: '/apps/exam-schedule/settings',
            builder: (_, _) => const TimetableExamSettingsPage(),
          ),
          GoRoute(
            path: '/apps/timetable',
            builder: (_, state) {
              pushedTargets.add((state.extra as ScheduleEvent?)?.id ?? '');
              return const Scaffold(body: Text('TIMETABLE_TARGET'));
            },
          ),
          GoRoute(
            path: '/apps/exam-schedule/settings',
            builder: (_, _) => const TimetableExamSettingsPage(),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        MaterialApp.router(theme: appLightTheme(), routerConfig: router),
      );
      await tester.pumpAndSettle();

      // 1. 即将到来卡片展示完整考场（校区 · 楼栋 · 教室）、座位号、批次、备注与倒计时。
      expect(find.textContaining('高等数学'), findsOneWidget);
      expect(find.textContaining('期末集中考试'), findsOneWidget);
      expect(find.text('明天'), findsOneWidget);
      expect(find.text('带计算器'), findsOneWidget);
      expect(find.textContaining('校本部 · 明德楼 · '), findsOneWidget);
      expect(find.text('08号座'), findsOneWidget);
      expect(find.textContaining('第 14 周'), findsOneWidget);

      // 2. 「已结束」与「暂未安排考务」默认折叠。
      expect(find.text('近代史纲要'), findsNothing);
      expect(find.text('操作系统'), findsNothing);

      // 3. 单击已排考试卡片 → 直接进入课表定位这一天（无详情抽屉中间态）。
      await tester.tap(
        find.byKey(
          const Key('exams_page_row_jwxt-exam:MATH01|2026-12-02|09:00'),
        ),
      );
      await tester.pumpAndSettle();
      expect(pushedTargets, ['jwxt-exam:MATH01|2026-12-02|09:00']);
      expect(find.text('TIMETABLE_TARGET'), findsOneWidget);
      router.pop();
      await tester.pumpAndSettle();

      // 3a. 长按已排考试卡片 → 打开紧凑编辑/详情抽屉（不再带「在课表里查看这一天」按钮）。
      await tester.longPress(
        find.byKey(
          const Key('exams_page_row_jwxt-exam:MATH01|2026-12-02|09:00'),
        ),
      );
      await tester.pumpAndSettle();
      final detailSheet = find.byKey(const Key('exam_detail_sheet'));
      expect(detailSheet, findsOneWidget);
      expect(
        find.byKey(const Key('exam_detail_view_in_timetable')),
        findsNothing,
      );
      expect(
        find.descendant(
          of: detailSheet,
          matching: find.text('校本部 · 明德楼 · 明德楼S301'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: detailSheet, matching: find.text('期末集中考试')),
        findsOneWidget,
      );
      // 3b. 备注行直接原地可编辑（无额外取消/保存按钮），按完成自动保存并同步更新。
      expect(find.byKey(const Key('exam_detail_note_cancel')), findsNothing);
      expect(find.byKey(const Key('exam_detail_note_save')), findsNothing);
      await tester.enterText(
        find.byKey(const Key('exam_detail_note_input')),
        '带2B铅笔与计算器',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(
        _c.scheduleEventById('jwxt-exam:MATH01|2026-12-02|09:00')?.note,
        '带2B铅笔与计算器',
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      // 4. 展开「暂未安排考务」：弹窗不展示课程号；标记为已结束后移入「已结束」并统一显示「已结束」。
      await tester.tap(find.byKey(const Key('exams_page_unscheduled_toggle')));
      await tester.pumpAndSettle();
      expect(find.text('操作系统'), findsOneWidget);
      await tester.tap(find.byKey(const Key('exams_page_unscheduled_OS101')));
      await tester.pumpAndSettle();
      expect(find.textContaining('OS101'), findsNothing);
      await tester.tap(find.byKey(const Key('unscheduled_action_mark_done')));
      // 4a. 退场动画尚未结束（仅过 30ms）时立刻连续点击其他项应直接响应。
      await tester.pump(const Duration(milliseconds: 30));
      await tester.tap(find.byKey(const Key('exams_page_past_toggle')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('exams_page_unscheduled_OS101')),
        findsNothing,
      );
      expect(find.text('近代史纲要'), findsOneWidget);
      final markedRow = find.byKey(const Key('exams_page_marked_done_OS101'));
      expect(markedRow, findsOneWidget);
      expect(
        find.descendant(of: markedRow, matching: find.text('已结束')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: markedRow, matching: find.text('已标注')),
        findsNothing,
      );

      // 点击已考完课程弹出 Miuix 确认框（不显示课程号），确认后移回「考试时间待定」。
      await tester.tap(markedRow);
      await tester.pumpAndSettle();
      expect(find.textContaining('OS101'), findsNothing);
      await tester.tap(find.byKey(const Key('marked_done_action_unmark')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('exams_page_unscheduled_OS101')),
        findsOneWidget,
      );

      // 5. 为「计算机网络」设置考试日期与地点 → 保存后自动隐藏未排条目并进入「即将到来」。
      await tester.tap(find.byKey(const Key('exams_page_unscheduled_NET101')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('unscheduled_action_schedule')));
      await tester.pumpAndSettle();
      expect(find.text('填写考试安排'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('schedule_form_location')),
        '明德楼N105',
      );
      await tester.tap(find.byKey(const Key('schedule_form_save')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('exams_page_unscheduled_NET101')),
        findsNothing,
      );
      expect(find.text('计算机网络'), findsOneWidget);

      // 6. 右上角「+」手动添加考试并快捷选择当前课表课程「离散数学」。
      await tester.tap(find.byKey(const Key('exams_page_add_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('exam_quick_pick_courses')), findsOneWidget);
      await tester.tap(find.text('离散数学'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('schedule_form_save')));
      await tester.pumpAndSettle();
      expect(find.text('离散数学'), findsOneWidget);

      // 7. 考试显示设置打开后有预置卡片预览，切换批次开关会同步作用到预览和考试列表。
      final examRow = find.byKey(
        const Key('exams_page_row_jwxt-exam:MATH01|2026-12-02|09:00'),
        skipOffstage: false,
      );
      Finder rowText(String value) => find.descendant(
        of: examRow,
        matching: find.textContaining(value, skipOffstage: false),
      );
      Future<void> toggleSetting(String key) async {
        await tester.tap(find.byKey(const Key('exams_page_settings_button')));
        await tester.pumpAndSettle();
        expect(find.text('显示考试类型'), findsOneWidget);
        final preference = find.byKey(Key(key));
        await tester.ensureVisible(preference);
        await tester.tap(preference);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        if (key == 'exam_settings_batch') {
          expect(
            find.textContaining('期末集中考试'),
            _c.settings.showExamBatch ? findsOneWidget : findsNothing,
          );
        }
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(examRow, findsOneWidget);
      }

      await toggleSetting('exam_settings_batch');
      expect(_c.settings.showExamBatch, isFalse);
      expect(rowText('期末集中考试'), findsNothing);
      await toggleSetting('exam_settings_batch');
      expect(_c.settings.showExamBatch, isTrue);
      expect(rowText('期末集中考试'), findsOneWidget);

      // 校区与楼栋可分别隐藏，教室名称始终保留。
      await toggleSetting('exam_settings_campus');
      expect(rowText('校本部'), findsNothing);
      expect(rowText('明德楼S301'), findsOneWidget);
      await toggleSetting('exam_settings_campus');
      expect(rowText('校本部'), findsOneWidget);

      await toggleSetting('exam_settings_building');
      expect(rowText('校本部 · 明德楼S301'), findsOneWidget);
      expect(rowText('校本部 · 明德楼 ·'), findsNothing);
      expect(rowText('明德楼S301'), findsOneWidget);
      await toggleSetting('exam_settings_building');
      expect(rowText('校本部 · 明德楼 ·'), findsOneWidget);

      // 座位号、倒计时与教学周开关作用于真实的即将到来考试卡片。
      expect(rowText('08号座'), findsOneWidget);
      await toggleSetting('exam_settings_seat');
      expect(rowText('08号座'), findsNothing);
      await toggleSetting('exam_settings_seat');
      expect(rowText('08号座'), findsOneWidget);

      expect(rowText('明天'), findsOneWidget);
      await toggleSetting('exam_settings_countdown');
      expect(rowText('明天'), findsNothing);
      await toggleSetting('exam_settings_countdown');
      expect(rowText('明天'), findsOneWidget);

      expect(rowText('第 14 周'), findsOneWidget);
      await toggleSetting('exam_settings_week');
      expect(rowText('第 14 周'), findsNothing);
      expect(rowText('12月2日 周三'), findsOneWidget);
      await toggleSetting('exam_settings_week');
      expect(rowText('第 14 周'), findsOneWidget);

      // 开学日未知时不猜测教学周，即使「显示周数」保持开启。
      await tester.runAsync(
        () => _c.updateSettings(_c.settings.copyWith(clearTermStart: true)),
      );
      await tester.pumpAndSettle();
      expect(rowText('第 14 周'), findsNothing);
    });

    testWidgets('窄屏深色主题与详情抽屉渲染无溢出', (tester) async {
      await tester.runAsync(seedSampleExamState);
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: appDarkTheme(),
          home: TimetableExamsPage(now: () => today),
        ),
      );
      await tester.pumpAndSettle();
      await tester.longPress(
        find.byKey(
          const Key('exams_page_row_jwxt-exam:MATH01|2026-12-02|09:00'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('exam_detail_sheet')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('考试设置卡片选项热区裁剪在圆角内且正常交互', (tester) async {
      await tester.runAsync(seedSampleExamState);
      await tester.pumpWidget(
        MaterialApp(
          theme: appLightTheme(),
          home: const TimetableExamSettingsPage(),
        ),
      );
      await tester.pumpAndSettle();

      // 首行左上角圆角外区域不应触发开关。
      final campusFinder = find.byKey(const Key('exam_settings_campus'));
      await tester.ensureVisible(campusFinder);
      final campusRect = tester.getRect(campusFinder);
      final initialCampus = _c.settings.showExamCampus;
      await tester.tapAt(campusRect.topLeft + const Offset(1, 1));
      await tester.pumpAndSettle();
      expect(_c.settings.showExamCampus, initialCampus);

      // 点击行内正常切换。
      await tester.tap(campusFinder);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      expect(_c.settings.showExamCampus, !initialCampus);

      // 末行右下角圆角外区域不应触发开关。
      final weekFinder = find.byKey(const Key('exam_settings_week'));
      await tester.ensureVisible(weekFinder);
      final weekRect = tester.getRect(weekFinder);
      final initialWeek = _c.settings.showExamWeek;
      await tester.tapAt(weekRect.bottomRight - const Offset(1, 1));
      await tester.pumpAndSettle();
      expect(_c.settings.showExamWeek, initialWeek);

      // 首页卡片数量选项的圆角外区域不应触发弹层，点击行内可正常修改数量。
      final maxExamsFinder = find.byKey(
        const Key('tt_settings_home_max_exams'),
      );
      await tester.ensureVisible(maxExamsFinder);
      await tester.pumpAndSettle();
      final maxExamsRect = tester.getRect(maxExamsFinder);
      await tester.tapAt(maxExamsRect.topLeft + const Offset(1, 1));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('tt_settings_home_max_exams_opt_2')),
        findsNothing,
      );

      await tester.tap(maxExamsFinder);
      await tester.pumpAndSettle();
      final opt2 = find.byKey(const Key('tt_settings_home_max_exams_opt_2'));
      expect(opt2, findsOneWidget);
      await tester.tap(opt2);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      expect(_c.settings.homeMaxExams, 2);
      expect(tester.takeException(), isNull);
    });
  });
}
