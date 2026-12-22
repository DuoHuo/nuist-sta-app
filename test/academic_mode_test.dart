import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nuist_sta_app/core/academic_mode.dart';
import 'package:nuist_sta_app/core/app_manifest.dart';
import 'package:nuist_sta_app/core/app_registry.dart';
import 'package:nuist_sta_app/core/colors.dart';
import 'package:nuist_sta_app/core/home/home_card_layout_store.dart';
import 'package:nuist_sta_app/core/refresh/silent_refresh.dart';
import 'package:nuist_sta_app/mini_apps/free_classroom/free_classroom_controller.dart';
import 'package:nuist_sta_app/mini_apps/free_classroom/free_classroom_page.dart';
import 'package:nuist_sta_app/mini_apps/registry.dart';
import 'package:nuist_sta_app/mini_apps/score/graduate_score_api.dart';
import 'package:nuist_sta_app/mini_apps/score/score_controller.dart';
import 'package:nuist_sta_app/mini_apps/score/score_models.dart';
import 'package:nuist_sta_app/mini_apps/score/score_page.dart';
import 'package:nuist_sta_app/mini_apps/timetable/graduate_timetable_api.dart';
import 'package:nuist_sta_app/mini_apps/timetable/timetable_sync_coordinator.dart';
import 'package:nuist_sta_app/shell/profile/settings/settings_page.dart';
import 'package:nuist_sta_app/shell/study/study_page.dart';

Widget _wrap(Widget child) => MaterialApp(
  theme: ThemeData.light().copyWith(extensions: const [AppPalette.light]),
  home: child,
);

void main() {
  tearDown(() {
    AppAcademicTrack.instance.resetForTest();
  });

  group('AppAcademicTrack 持久化', () {
    test('默认本科生，支持落盘读写与异常降级', () async {
      final dir = await Directory.systemTemp.createTemp('academic_track_test_');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/academic_track');

      final store = AppAcademicTrack(fileProvider: () async => file);
      expect(store.value, AcademicTrack.undergraduate);

      await store.set(AcademicTrack.graduate);
      expect(store.value, AcademicTrack.graduate);
      expect(await file.readAsString(), 'graduate');

      final reloaded = AppAcademicTrack(fileProvider: () async => file);
      await reloaded.load();
      expect(reloaded.value, AcademicTrack.graduate);

      // 非法内容降级为本科生
      await file.writeAsString('unknown_value');
      final corrupted = AppAcademicTrack(fileProvider: () async => file);
      await corrupted.load();
      expect(corrupted.value, AcademicTrack.undergraduate);
    });
  });

  group('AppRegistry 培养层次过滤与绑定分发', () {
    const undergradOnlyIds = {
      'free-classroom',
      'pu',
      'physical-test',
      'innovation-credit',
      'labor-score',
    };

    test('全局注册表中五个指定模块标记为仅本科生适用', () {
      for (final id in undergradOnlyIds) {
        final app = appRegistry.byId[id];
        expect(app, isNotNull, reason: '缺少小程序 $id');
        expect(app!.supportsTrack(AcademicTrack.undergraduate), isTrue);
        expect(app.supportsTrack(AcademicTrack.graduate), isFalse);
      }

      final gradStudyIds = {
        for (final app in appRegistry.studyAppsFor(AcademicTrack.graduate))
          app.id,
      };
      for (final id in undergradOnlyIds) {
        expect(gradStudyIds, isNot(contains(id)));
      }
      // 课表、成绩、个人信息等保留
      expect(gradStudyIds, containsAll(['scores', 'student-info']));
    });

    test('notifyPortalBindingChanged 绑定时跳过当前层次不支持的模块，解绑时仍通知全部模块', () async {
      final called = <String>[];
      final registry = AppRegistry([
        AppManifest(
          id: 'common',
          label: '通用',
          color: const Color(0xFF0082EF),
          glyph: '通',
          entry: (_) => const SizedBox.shrink(),
          onPortalBindingChanged: (bound) async => called.add('common:$bound'),
        ),
        AppManifest(
          id: 'undergrad-only',
          label: '本科专属',
          color: const Color(0xFF0082EF),
          glyph: '本',
          supportedTracks: AcademicTrack.undergraduateOnly,
          entry: (_) => const SizedBox.shrink(),
          onPortalBindingChanged: (bound) async =>
              called.add('undergrad-only:$bound'),
        ),
      ]);

      await registry.notifyPortalBindingChanged(
        bound: true,
        track: AcademicTrack.graduate,
      );
      expect(called, equals(['common:true']));

      called.clear();
      await registry.notifyPortalBindingChanged(
        bound: false,
        track: AcademicTrack.graduate,
      );
      expect(called, equals(['common:false', 'undergrad-only:false']));
    });
  });

  group('jwxt 相关模块研究生分支占位', () {
    test('TimetableRemoteSource 在研究生模式下返回占位实现并归类为 unsupported', () async {
      AppAcademicTrack.instance.value = AcademicTrack.graduate;
      final source = TimetableRemoteSource.current;
      expect(source, isA<GraduateTimetableSource>());

      Object? caught;
      try {
        await source.fetchTermSnapshot('2026-2027-1');
      } catch (e) {
        caught = e;
      }
      expect(caught, isA<AcademicTrackNotImplementedException>());
      expect(classifySyncError(caught!), TimetableSyncFailure.unsupported);
      expect(SilentRefresh.isNetworkFailure(caught), isFalse);

      await expectLater(
        source.fetchExams('2026-2027-1'),
        throwsA(isA<AcademicTrackNotImplementedException>()),
      );
      await expectLater(
        source.fetchAvailableTerms(),
        throwsA(isA<AcademicTrackNotImplementedException>()),
      );
    });

    test('ScoreRemoteSource 与 ScoreController 在研究生模式下暴露友好未适配提示', () async {
      AppAcademicTrack.instance.value = AcademicTrack.graduate;
      final source = ScoreRemoteSource.current;
      expect(source, isA<GraduateScoreSource>());
      expect(source.supportsFitness, isFalse);

      final controller = ScoreController.forTesting(
        readCache: () async => null,
        saveCache: (_) async {},
        fetch: () => ScoreRemoteSource.current.fetch(),
        fetchFitness: () => ScoreRemoteSource.current.fetchFitnessScores(),
        bindingCheck: () async => true,
      );

      await controller.refresh();
      expect(controller.error, '研究生成绩接口暂未适配');

      await controller.refreshFitness();
      expect(controller.fitnessError?.message, '研究生教务不包含本科体测成绩');
      expect(controller.fitnessError?.needsBinding, isFalse);
    });

    test('FreeClassroomController 在研究生模式下阻断查询并不进入加载态', () async {
      AppAcademicTrack.instance.value = AcademicTrack.graduate;
      final c = FreeClassroomController.instance;
      expect(c.supportedByCurrentTrack, isFalse);
      await c.ensureStarted();
      await c.refreshBuildings();
      await c.query(force: true);
      expect(c.loading, isFalse);
      expect(c.buildingsLoading, isFalse);
    });
  });

  group('页面交互行为', () {
    testWidgets('StudyPage 随教务模式动态隐藏与恢复本科专属学习卡片', (tester) async {
      final registry = AppRegistry([
        AppManifest.cardOnly(
          id: 'score',
          label: '成绩',
          studyCard: StudyCardContribution(
            order: 10,
            builder: (_) => const Text('card:score'),
          ),
        ),
        AppManifest.cardOnly(
          id: 'pu',
          label: 'PU',
          supportedTracks: AcademicTrack.undergraduateOnly,
          studyCard: StudyCardContribution(
            order: 20,
            builder: (_) => const Text('card:pu'),
          ),
        ),
      ]);

      await tester.pumpWidget(_wrap(StudyPage(registry: registry)));
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('card:score'), findsOneWidget);
      expect(find.text('card:pu'), findsOneWidget);

      AppAcademicTrack.instance.value = AcademicTrack.graduate;
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('card:score'), findsOneWidget);
      expect(find.text('card:pu'), findsNothing);

      AppAcademicTrack.instance.value = AcademicTrack.undergraduate;
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('card:pu'), findsOneWidget);
    });

    testWidgets('ScorePage 在研究生模式下隐藏体测成绩选项', (tester) async {
      final report = ScoreReport(
        records: const [
          ScoreRecord(
            term: '2025-2026-2',
            courseCode: 'CS101',
            courseName: '高级算法',
            score: '92',
            credit: '3.0',
            gradePoint: '4.2',
            passStatus: '是',
            examType: '考试',
            usualScore: '90',
            finalScore: '93',
            retakeType: '初修',
          ),
        ],
        fetchedAt: DateTime.now(),
      );
      final controller = ScoreController.forTesting(
        readCache: () async => report,
        saveCache: (_) async {},
        fetch: () async => report,
        bindingCheck: () async => true,
      );

      AppAcademicTrack.instance.value = AcademicTrack.graduate;
      await tester.pumpWidget(_wrap(ScorePage(controller: controller)));
      await tester.pumpAndSettle();

      // 点开学期选择器确认无「体测成绩」
      await tester.tap(find.text('2025-2026-2').last);
      await tester.pumpAndSettle();
      expect(find.text('体测成绩'), findsNothing);
    });

    testWidgets('FreeClassroomPage 在研究生模式下显示不支持引导', (tester) async {
      AppAcademicTrack.instance.value = AcademicTrack.graduate;
      await tester.pumpWidget(_wrap(const FreeClassroomPage()));
      await tester.pumpAndSettle();

      expect(find.text('研究生教务暂不支持空教室查询'), findsOneWidget);
    });

    testWidgets('SettingsPage 切换学生类型同步更新首页隐藏状态且保留手动删除', (tester) async {
      final apps = [
        AppManifest(
          id: 'timetable',
          label: '课表',
          color: const Color(0xFF0082EF),
          glyph: '课',
          entry: (_) => const SizedBox.shrink(),
        ),
        AppManifest(
          id: 'free-classroom',
          label: '空教室',
          color: const Color(0xFF0082EF),
          glyph: '空',
          supportedTracks: AcademicTrack.undergraduateOnly,
          entry: (_) => const SizedBox.shrink(),
        ),
        AppManifest(
          id: 'pu',
          label: 'PU',
          color: const Color(0xFF0082EF),
          glyph: 'P',
          supportedTracks: AcademicTrack.undergraduateOnly,
          entry: (_) => const SizedBox.shrink(),
        ),
      ];
      final registry = AppRegistry(apps);
      final layoutStore = HomeCardLayoutStore(
        fileProvider: () async => null,
        initialLayout: HomeCardLayout.defaultFor(apps),
      );
      final trackStore = AppAcademicTrack(fileProvider: () async => null);
      // 模拟本科生阶段已手动删除 free-classroom
      await layoutStore.setGridVisible(apps, 'free-classroom', false);

      await tester.pumpWidget(
        _wrap(
          SettingsPage(
            showAppIconEntry: false,
            registry: registry,
            cardLayoutStore: layoutStore,
            academicTrack: trackStore,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 打开「学生类型」下拉并选择「研究生」
      await tester.tap(find.byKey(const Key('settings_academic_track')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('研究生').last);
      await tester.pumpAndSettle();

      expect(trackStore.value, AcademicTrack.graduate);
      expect(
        layoutStore.value.hiddenGridIds,
        containsAll(['free-classroom', 'pu']),
      );
      expect(layoutStore.value.autoHiddenGridIds, equals({'pu'}));

      // 切回「本科生」：pu 恢复，free-classroom 仍隐藏
      await tester.tap(find.byKey(const Key('settings_academic_track')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('本科生').last);
      await tester.pumpAndSettle();

      expect(trackStore.value, AcademicTrack.undergraduate);
      expect(layoutStore.value.visibleGridIds, contains('pu'));
      expect(layoutStore.value.hiddenGridIds, contains('free-classroom'));
    });
  });
}
