import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:nuist_sta_app/core/auth/portal_exceptions.dart';
import 'package:nuist_sta_app/core/auth/service_auth_spec.dart';
import 'package:nuist_sta_app/core/auth/session_executor.dart';
import 'package:nuist_sta_app/core/colors.dart';
import 'package:nuist_sta_app/core/logging/diagnostic_error.dart';
import 'package:nuist_sta_app/mini_apps/academic/academic_controller.dart';
import 'package:nuist_sta_app/mini_apps/academic/academic_models.dart';
import 'package:nuist_sta_app/mini_apps/academic/academic_monitor_api.dart';
import 'package:nuist_sta_app/mini_apps/academic/academic_monitor_controller.dart';
import 'package:nuist_sta_app/mini_apps/academic/academic_monitor_models.dart';
import 'package:nuist_sta_app/mini_apps/academic/academic_monitor_page.dart';
import 'package:nuist_sta_app/mini_apps/academic/academic_summary_card.dart';

class _FakeExecutor extends Fake implements SessionExecutor {
  _FakeExecutor(this.handler);

  final Future<Response<dynamic>> Function(
    ServiceAuthSpec<dynamic> spec,
    RequestOptions options,
    bool idempotent,
  )
  handler;

  final List<String> paths = [];

  @override
  Future<Response<dynamic>> execute<S>(
    ServiceAuthSpec<S> spec,
    RequestBuilder buildRequest, {
    bool idempotent = true,
  }) {
    final options = buildRequest();
    paths.add(options.path);
    return handler(spec, options, idempotent);
  }
}

Map<String, dynamic> _sampleXsjbxx({bool multiplePrograms = false}) => {
  'code': '0',
  'datas': {
    'queryXsjbxx': {
      'jbxx': {'XH': '202512340001', 'YJBYRQ': '2029-07-01'},
      'faArr': [
        {
          'PYFADM': 'prog-major-001',
          'PYFAMC': '2025级示例专业主修培养方案',
          'XDLXDM': '01',
          'XDLXDM_DISPLAY': '主修',
          'XJZTDM_DISPLAY': '注册学籍',
        },
        if (multiplePrograms)
          {
            'PYFADM': 'prog-minor-002',
            'PYFAMC': '2025级示例专业辅修培养方案',
            'XDLXDM': '02',
            'XDLXDM_DISPLAY': '辅修',
            'XJZTDM_DISPLAY': '注册学籍',
          },
      ],
    },
  },
};

Map<String, dynamic> _sampleXyzhbx({
  String calculatedTime = '2027-01-01 12:00:00',
}) => {
  'code': '0',
  'datas': {
    'queryXyzhbx': {
      'checkType': '04',
      'educationalProgramCompletedCredits': 127.75,
      'outEducationalProgramCompletedCredits': 2.0,
      'calculatedTime': calculatedTime,
      'fanbx': {
        'id': 'root',
        'name': '2025级示例专业主修培养方案',
        'creditsRequired': 155.0,
        'creditsEarned': 127.75,
        'creditsTaken': 119.75,
        'creditsSelection': 14.0,
        'children': [
          {
            'id': 'mod-elective',
            'name': '专业选修课程',
            'courseCategory': '12',
            'courseCategoryName': '专业选修课程',
            'creditsRequired': 7.0,
            'creditsTaken': 7.0,
            'creditsEarned': 15.0,
            'creditsSelection': 0.0,
            'creditsCourseGroupJudgement': 8.0,
            'children': null,
            'data': [
              {
                'XH': '202512340001',
                'KCH': '10000001',
                'KCM': '示例已修课程',
                'XF': 2.0,
                'ZT': '01',
                'ZT_DISPLAY': '通过',
                'SFJG': '1',
                'CJ': '88.0',
                'DJCJ_DISPLAY': '',
                'CJXNXQDM': '2025-2026-1',
                'HQFS_DISPLAY': '学分认定（方案外）',
              },
              {
                'XH': '202512340001',
                'KCH': '10000002',
                'KCM': '示例等级课',
                'XF': 2.0,
                'ZT': '01',
                'ZT_DISPLAY': '通过',
                'SFJG': '1',
                'CJ': '',
                'DJCJ_DISPLAY': '优秀',
                'CJXNXQDM': '2025-2026-2',
                'TDKCH': '10009999',
                'TDKCM': '示例原课程',
                'TDKCXF': 2.0,
              },
            ],
          },
          {
            'id': 'mod-gen',
            'name': '通识教育课程',
            'courseCategory': '14',
            'courseCategoryName': '通识教育课程',
            'creditsRequired': 10.0,
            'creditsTaken': 6.0,
            'creditsEarned': 6.0,
            'creditsSelection': 2.0,
            'children': [
              {
                'id': 'mod-gen-sub',
                'name': '一般通识课',
                'courseCategory': '29',
                'creditsRequired': 6.0,
                'creditsTaken': 4.0,
                'creditsEarned': 4.0,
                'creditsSelection': 2.0,
                'children': [
                  {
                    'id': 'mod-gen-art',
                    'name': '公共艺术类',
                    'creditsRequired': 2.0,
                    'creditsTaken': 0.0,
                    'creditsEarned': 0.0,
                    'creditsSelection': 0.0,
                    'children': null,
                    'data': null,
                  },
                ],
                'data': [
                  {
                    'XH': '202512340001',
                    'KCH': '20000001',
                    'KCM': '示例在读课程',
                    'XF': 2.0,
                    'ZT': '03',
                    'ZT_DISPLAY': '已选课',
                    'SFJG': '0',
                    'XKXNXQDM': '2026-2027-1',
                  },
                  {
                    'XH': '202512340001',
                    'KCH': '20000002',
                    'KCM': '示例未修课程',
                    'XF': 2.0,
                    'ZT': '04',
                    'ZT_DISPLAY': '未修读',
                    'SFJG': '0',
                    'JHXNXQDM': '2026-2027-2',
                  },
                ],
              },
            ],
            'data': null,
          },
        ],
      },
    },
  },
};

Map<String, dynamic> _sampleTermCredits() => {
  'code': '0',
  'datas': {
    'cxxsxqxf': {
      'totalSize': 2,
      'rows': [
        {
          'XH': '202512340001',
          'XNXQDM': '2025-2026-2',
          'XNXQDM_DISPLAY': '2025-2026-2学期',
          'XQGPA': 3.65,
          'LJGPA': 3.5,
          'YXXF': 24.0,
          'YHXF': 24.0,
          'BJGXF': 0.0,
          'WLCJXF': 0.0,
          'ZYJF': 85.0,
        },
        {
          'XH': '202512340001',
          'XNXQDM': '2026-2027-1',
          'XNXQDM_DISPLAY': '2026-2027-1学期',
          'XQGPA': null,
          'LJGPA': 3.5,
          'YXXF': 14.0,
          'YHXF': 0.0,
          'BJGXF': 14.0,
          'WLCJXF': 14.0,
          'ZYJF': 0.0,
        },
      ],
    },
  },
};

AcademicMonitorReport _buildReport({
  DateTime? fetchedAt,
  String calculatedTime = '2027-01-01 12:00:00',
}) => AcademicMonitorReport.fromApi(
  program: MonitorProgram.fromRow({
    'PYFADM': 'prog-major-001',
    'PYFAMC': '2025级示例专业主修培养方案',
    'XDLXDM': '01',
    'XDLXDM_DISPLAY': '主修',
  }),
  programs: [
    MonitorProgram.fromRow({
      'PYFADM': 'prog-major-001',
      'PYFAMC': '2025级示例专业主修培养方案',
      'XDLXDM': '01',
      'XDLXDM_DISPLAY': '主修',
    }),
  ],
  expectedGraduationDate: '2029-07-01',
  xyzhbx:
      (_sampleXyzhbx(calculatedTime: calculatedTime)['datas']
              as Map<String, dynamic>)['queryXyzhbx']
          as Map<String, dynamic>,
  termCredits:
      ((_sampleTermCredits()['datas']
                  as Map<String, dynamic>)['cxxsxqxf']['rows']
              as List)
          .map(
            (e) =>
                MonitorTermCredit.fromRow(Map<String, dynamic>.from(e as Map)),
          )
          .toList(),
  fetchedAt: fetchedAt ?? DateTime.now(),
);

void main() {
  tearDown(() {
    AcademicMonitorApi.debugExecutor = null;
    AcademicMonitorApi.rolePreCallRoleId = null;
    AcademicMonitorApi.pollInterval = const Duration(seconds: 1);
    AcademicMonitorApi.maxPollAttempts = 40;
  });

  group('AcademicMonitor 模型解析与序列化', () {
    test('区分 creditsTaken 与 creditsEarned，支持嵌套树、等级成绩、替代课及往返 JSON', () {
      final report = _buildReport();

      expect(report.requiredCredits, 155.0);
      expect(report.programCompletedCredits, 127.75);
      expect(report.programTakenCredits, 119.75);
      expect(report.outOfProgramCredits, 2.0);
      expect(report.totalCompletedCredits, 129.75);
      expect(report.selectedCredits, 14.0);
      expect(report.metModuleCount, 1);
      expect(report.totalModuleCount, 2);
      expect(report.termCredits.first.termCode, '2026-2027-1');

      final elective = report.root.children.first;
      expect(elective.isMet, isTrue);
      expect(elective.creditsTaken, 7.0);
      expect(elective.creditsEarned, 15.0);
      expect(elective.courses.first.isCreditRecognized, isTrue);
      expect(elective.courses.first.displayScore, '88');
      expect(elective.courses[1].displayScore, '优秀');
      expect(elective.courses[1].hasReplacement, isTrue);

      final gen = report.root.children[1];
      expect(gen.isMet, isFalse);
      expect(gen.shortage, 4.0);
      expect(gen.children.first.children.first.name, '公共艺术类');
      expect(gen.children.first.children.first.courses, isEmpty);
      expect(
        gen.children.first.courses.first.status,
        MonitorCourseStatus.selected,
      );
      expect(
        gen.children.first.courses[1].status,
        MonitorCourseStatus.unstudied,
      );

      final restored = AcademicMonitorReport.fromJson(
        jsonDecode(jsonEncode(report.toJson())) as Map<String, dynamic>,
      );
      expect(restored.programCode, report.programCode);
      expect(restored.calculatedTime, report.calculatedTime);
      expect(restored.root.children.length, 2);
      expect(
        restored.root.children[1].children.first.children.first.name,
        '公共艺术类',
      );
      expect(jsonEncode(report.toJson()), isNot(contains('202512340001')));
    });

    test('formatMonitorCredits 去掉多余尾零', () {
      expect(formatMonitorCredits(155.0), '155');
      expect(formatMonitorCredits(127.75), '127.75');
      expect(formatMonitorCredits(68.5), '68.5');
      expect(formatMonitorCredits(0.0), '0');
    });

    test('actualFailedCredits 扣除被教务重复计入的未录成绩学分', () {
      const allUngraded = MonitorTermCredit(
        termCode: '2026-2027-1',
        termLabel: '2026-2027-1学期',
        takenCredits: 14.25,
        earnedCredits: 0.25,
        failedCredits: 14.0,
        ungradedCredits: 14.0,
      );
      expect(allUngraded.actualFailedCredits, 0);

      const mixedDoubleCounted = MonitorTermCredit(
        termCode: '2026-2027-1',
        termLabel: '2026-2027-1学期',
        takenCredits: 14.25,
        earnedCredits: 0.25,
        failedCredits: 14.0,
        ungradedCredits: 11.0,
      );
      expect(mixedDoubleCounted.actualFailedCredits, 3);

      const separated = MonitorTermCredit(
        termCode: '2026-2027-2',
        termLabel: '2026-2027-2学期',
        takenCredits: 15.0,
        earnedCredits: 10.0,
        failedCredits: 2.0,
        ungradedCredits: 3.0,
      );
      expect(separated.actualFailedCredits, 2);

      const pureFail = MonitorTermCredit(
        termCode: '2025-2026-1',
        termLabel: '2025-2026-1学期',
        takenCredits: 15.0,
        earnedCredits: 12.0,
        failedCredits: 3.0,
        ungradedCredits: 0.0,
      );
      expect(pureFail.actualFailedCredits, 3);
    });
  });

  group('AcademicMonitorApi', () {
    test('快路径默认选择主修方案并并行拉取报告与分学期汇总', () async {
      final executor = _FakeExecutor((spec, options, idempotent) async {
        expect(spec.id, 'jwxt.xyjctjapp');
        expect(options.method, 'POST');
        final path = options.path;
        if (path.endsWith('/queryXsjbxx.do')) {
          return Response(
            requestOptions: options,
            statusCode: 200,
            data: jsonEncode(_sampleXsjbxx(multiplePrograms: true)),
          );
        }
        if (path.endsWith('/queryXyzhbx.do')) {
          expect(options.data, 'PYFADM=prog-major-001&SCLX=04');
          return Response(
            requestOptions: options,
            statusCode: 200,
            data: jsonEncode(_sampleXyzhbx()),
          );
        }
        if (path.endsWith('/cxxsxqxf.do')) {
          expect(options.data, 'PYFADM=prog-major-001');
          return Response(
            requestOptions: options,
            statusCode: 200,
            data: jsonEncode(_sampleTermCredits()),
          );
        }
        fail('未预期的请求路径: $path');
      });
      AcademicMonitorApi.debugExecutor = executor;

      final report = await AcademicMonitorApi.fetch();
      expect(report.programCode, 'prog-major-001');
      expect(report.programs.length, 2);
      expect(report.termCredits.length, 2);
      expect(executor.paths.any((p) => p.endsWith('/execute.do')), isFalse);
    });

    test('分学期汇总异常时降级为空列表，不阻断主报告', () async {
      final executor = _FakeExecutor((spec, options, idempotent) async {
        final path = options.path;
        if (path.endsWith('/queryXsjbxx.do')) {
          return Response(
            requestOptions: options,
            statusCode: 200,
            data: jsonEncode(_sampleXsjbxx()),
          );
        }
        if (path.endsWith('/queryXyzhbx.do')) {
          return Response(
            requestOptions: options,
            statusCode: 200,
            data: jsonEncode(_sampleXyzhbx()),
          );
        }
        if (path.endsWith('/cxxsxqxf.do')) {
          return Response(
            requestOptions: options,
            statusCode: 500,
            data: 'error',
          );
        }
        fail('未预期的请求路径: $path');
      });
      AcademicMonitorApi.debugExecutor = executor;

      final report = await AcademicMonitorApi.fetch();
      expect(report.requiredCredits, 155.0);
      expect(report.termCredits, isEmpty);
    });

    test('手动重算依次调用 execute.do、轮询 queryProcess.do 直至完成再拉取报告', () async {
      var pollCount = 0;
      final progressTexts = <String>[];
      final executor = _FakeExecutor((spec, options, idempotent) async {
        final path = options.path;
        if (path.endsWith('/execute.do')) {
          expect(idempotent, isFalse);
          return Response(
            requestOptions: options,
            statusCode: 200,
            data: jsonEncode({
              'code': '0',
              'datas': {'execute': 'task-key-001'},
            }),
          );
        }
        if (path.endsWith('/queryProcess.do')) {
          expect(options.data, 'ZXJDKEY=task-key-001');
          pollCount++;
          return Response(
            requestOptions: options,
            statusCode: 200,
            data: jsonEncode({
              'code': '0',
              'data': {
                'ZXBZ': pollCount >= 2 ? '0' : '1',
                'ZS': '1',
                'YWCS': pollCount >= 2 ? '1' : '0',
                'BZ': '<span>ignored</span>',
              },
            }),
          );
        }
        if (path.endsWith('/queryXsjbxx.do')) {
          return Response(
            requestOptions: options,
            statusCode: 200,
            data: jsonEncode(_sampleXsjbxx()),
          );
        }
        if (path.endsWith('/queryXyzhbx.do')) {
          return Response(
            requestOptions: options,
            statusCode: 200,
            data: jsonEncode(
              _sampleXyzhbx(calculatedTime: '2027-01-01 13:50:00'),
            ),
          );
        }
        if (path.endsWith('/cxxsxqxf.do')) {
          return Response(
            requestOptions: options,
            statusCode: 200,
            data: jsonEncode(_sampleTermCredits()),
          );
        }
        fail('未预期的请求路径: $path');
      });
      AcademicMonitorApi.debugExecutor = executor;
      AcademicMonitorApi.pollInterval = Duration.zero;

      final report = await AcademicMonitorApi.recalculateAndFetch(
        onProgress: progressTexts.add,
      );
      expect(pollCount, 2);
      expect(report.calculatedTime, '2027-01-01 13:50:00');
      expect(progressTexts.any((t) => t.contains('正在计算学业数据')), isTrue);
    });

    test('轮询超时抛出 DiagnosticException', () async {
      final executor = _FakeExecutor((spec, options, idempotent) async {
        if (options.path.endsWith('/execute.do')) {
          return Response(
            requestOptions: options,
            statusCode: 200,
            data: jsonEncode({
              'code': '0',
              'datas': {'execute': 'task-key-timeout'},
            }),
          );
        }
        return Response(
          requestOptions: options,
          statusCode: 200,
          data: jsonEncode({
            'code': '0',
            'data': {'ZXBZ': '1', 'ZS': '1', 'YWCS': '0'},
          }),
        );
      });
      AcademicMonitorApi.debugExecutor = executor;
      AcademicMonitorApi.pollInterval = Duration.zero;
      AcademicMonitorApi.maxPollAttempts = 2;

      await expectLater(
        AcademicMonitorApi.recalculateAndFetch,
        throwsA(
          isA<DiagnosticException>().having(
            (e) => e.code,
            'code',
            'monitor_process_timeout',
          ),
        ),
      );
    });
  });

  group('AcademicMonitorController', () {
    test('缓存为今天时不重复请求；手动重算更新缓存与状态', () async {
      var fetches = 0;
      var recalcs = 0;
      AcademicMonitorReport? saved;
      final todayReport = _buildReport(fetchedAt: DateTime.now());
      final freshReport = _buildReport(
        fetchedAt: DateTime.now(),
        calculatedTime: '2027-01-01 14:00:00',
      );
      final controller = AcademicMonitorController.forTesting(
        readCache: () async => todayReport,
        saveCache: (r) async => saved = r,
        fetch: ({programCode}) async {
          fetches++;
          return todayReport;
        },
        recalculate: ({programCode, onProgress}) async {
          recalcs++;
          onProgress?.call('正在计算学业数据（0/1）…');
          return freshReport;
        },
        bindingCheck: () async => true,
      );

      await controller.ensureStarted();
      expect(fetches, 0);
      expect(controller.report?.calculatedTime, '2027-01-01 12:00:00');

      await controller.recalculate();
      expect(recalcs, 1);
      expect(saved?.calculatedTime, '2027-01-01 14:00:00');
      expect(controller.recalculating, isFalse);
      expect(controller.recalculateHint, isNull);
    });

    test('门户换绑仅清理旧缓存和内存状态，不主动发教务请求', () async {
      var fetches = 0;
      var clears = 0;
      final todayReport = _buildReport(fetchedAt: DateTime.now());
      final controller = AcademicMonitorController.forTesting(
        readCache: () async => todayReport,
        saveCache: (_) async {},
        clearCache: () async => clears++,
        fetch: ({programCode}) async {
          fetches++;
          return todayReport;
        },
        bindingCheck: () async => true,
      );

      await controller.ensureStarted();
      expect(controller.report, isNotNull);

      await controller.onPortalBindingChanged(true);
      expect(fetches, 0);
      expect(clears, 1);
      expect(controller.report, isNull);
      expect(controller.portalBound, isTrue);
    });

    test('凭据失效时保留错误提示供界面展示', () async {
      final controller = AcademicMonitorController.forTesting(
        readCache: () async => null,
        saveCache: (_) async {},
        fetch: ({programCode}) async =>
            throw const PortalCredentialError('门户凭据已失效，请重新绑定'),
        bindingCheck: () async => true,
      );

      await controller.refresh();
      expect(controller.error, '门户凭据已失效，请重新绑定');
      expect(controller.loading, isFalse);
    });
  });

  group('学业概览卡片入口与学业监测详情页行为', () {
    testWidgets('学业概览卡片点击查看详情进入 /apps/academic，外部卡片不拉取教务', (tester) async {
      var monitorFetches = 0;
      final summary = AcademicSummary.fromJson(const {
        'XH': '202512340001',
        'GPA': '3.60',
        'PJJD': '3.60',
        'PJF': '86.0',
        'YXXF': '120',
        'YINGXXF': '155',
      }, fetchedAt: DateTime.now());
      final summaryController = AcademicController.forTesting(
        readCache: () async => summary,
        saveCache: (_) async {},
        fetch: () async => summary,
        bindingCheck: () async => true,
      );
      final monitorController = AcademicMonitorController.forTesting(
        readCache: () async => null,
        saveCache: (_) async {},
        fetch: ({programCode}) async {
          monitorFetches++;
          return _buildReport(fetchedAt: DateTime.now());
        },
        bindingCheck: () async => true,
      );

      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => Scaffold(
              body: AcademicSummaryCard(controller: summaryController),
            ),
          ),
          GoRoute(
            path: '/apps/academic',
            builder: (_, _) =>
                AcademicMonitorPage(controller: monitorController),
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp.router(
          theme: ThemeData.light().copyWith(extensions: [AppPalette.light]),
          routerConfig: router,
        ),
      );
      await tester.pumpAndSettle();

      // 仅展示外部卡片时不请求教务接口
      expect(find.text('查看详情'), findsOneWidget);
      expect(monitorFetches, 0);

      // 点击查看详情后再按需请求教务拉取学业监测
      await tester.tap(find.text('查看详情'));
      await tester.pumpAndSettle();
      expect(monitorFetches, 1);
      expect(find.text('学业监测'), findsOneWidget);
      expect(find.text('手动更新'), findsNothing);
    });

    testWidgets('未绑定门户时详情页展示绑定引导，外部卡片不展示查看详情', (tester) async {
      final summaryController = AcademicController.forTesting(
        readCache: () async => null,
        saveCache: (_) async {},
        fetch: () async =>
            AcademicSummary.fromJson(const {}, fetchedAt: DateTime.now()),
        bindingCheck: () async => false,
      );
      final monitorController = AcademicMonitorController.forTesting(
        readCache: () async => null,
        saveCache: (_) async {},
        fetch: ({programCode}) async => _buildReport(),
        bindingCheck: () async => false,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light().copyWith(extensions: [AppPalette.light]),
          home: Scaffold(
            body: AcademicSummaryCard(controller: summaryController),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('查看详情'), findsNothing);
      expect(find.text('去绑定'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light().copyWith(extensions: [AppPalette.light]),
          home: AcademicMonitorPage(controller: monitorController),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('未绑定统一门户'), findsOneWidget);
      expect(find.text('去绑定'), findsOneWidget);
    });

    testWidgets('详情页筛选顺序为全部/已达标/未达标，支持多级折叠与未录成绩不误报不及格', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final report = _buildReport(fetchedAt: DateTime.now());
      final controller = AcademicMonitorController.forTesting(
        readCache: () async => report,
        saveCache: (_) async {},
        fetch: ({programCode}) async => report,
        bindingCheck: () async => true,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark().copyWith(extensions: [AppPalette.dark]),
          home: AcademicMonitorPage(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      // 确认「已达标」排在「未达标」前面
      final metPos = tester.getTopLeft(find.text('已达标 (1)')).dx;
      final unmetPos = tester.getTopLeft(find.text('未达标 (1)')).dx;
      expect(metPos, lessThan(unmetPos));

      expect(find.text('专业选修课程'), findsOneWidget);
      expect(find.text('通识教育课程'), findsOneWidget);

      // 筛选已达标模块
      await tester.tap(find.text('已达标 (1)'));
      await tester.pumpAndSettle();
      expect(find.text('专业选修课程'), findsOneWidget);
      expect(find.text('通识教育课程'), findsNothing);

      // 筛选未达标模块并展开两层模块树
      await tester.tap(find.text('未达标 (1)'));
      await tester.pumpAndSettle();
      expect(find.text('专业选修课程'), findsNothing);
      expect(find.text('通识教育课程'), findsOneWidget);

      await tester.tap(find.text('通识教育课程'));
      await tester.pumpAndSettle();
      expect(find.text('一般通识课'), findsOneWidget);

      await tester.tap(find.text('一般通识课'));
      await tester.pumpAndSettle();
      expect(find.text('公共艺术类'), findsOneWidget);
      expect(find.text('示例在读课程'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('未录成绩 14'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('未录成绩 14'), findsOneWidget);
      expect(find.text('不及格 14'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
