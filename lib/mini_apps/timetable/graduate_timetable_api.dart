import '../../core/academic_mode.dart';
import 'timetable_api.dart';
import 'timetable_exam_parser.dart';
import 'timetable_models.dart';
import 'timetable_multi_models.dart';
import 'timetable_schedule_event.dart';

/// 课表与考试远程数据源契约：本科生走 `jwxt`，研究生走独立教务实现。
abstract interface class TimetableRemoteSource {
  /// 当前全局教务模式对应的数据源。
  static TimetableRemoteSource get current =>
      forTrack(AppAcademicTrack.instance.value);

  /// 按指定 [track] 返回对应的远程数据源。
  static TimetableRemoteSource forTrack(AcademicTrack track) => switch (track) {
    AcademicTrack.undergraduate => const UndergraduateTimetableSource(),
    AcademicTrack.graduate => const GraduateTimetableSource(),
  };

  /// 拉取当前学期课表快照（课程、作息、学期起止信息）。
  Future<TimetableSnapshot> fetchTermSnapshot(
    String term, {
    TimetableSettings? baseSettings,
  });

  /// 拉取指定学期的考试安排。
  Future<List<ScheduleEvent>> fetchExams(String term);

  /// 拉取指定学期含展示元信息的考试安排。
  Future<ExamFetchResult> fetchExamsWithMeta(String term);

  /// 拉取指定学期暂未安排考务的课程列表。
  Future<List<UnscheduledExamCourse>> fetchUnscheduledExams(String term);

  /// 拉取教务可选学期列表。
  Future<List<JwxtTermOption>> fetchAvailableTerms();

  /// 拉取往年学期课表快照。
  Future<TimetableSnapshot> fetchHistoricalTermSnapshot(
    String term, {
    TimetableSettings? baseSettings,
  });
}

/// 本科生教务（`jwxt`）课表与考试数据源。
class UndergraduateTimetableSource implements TimetableRemoteSource {
  const UndergraduateTimetableSource();

  @override
  Future<TimetableSnapshot> fetchTermSnapshot(
    String term, {
    TimetableSettings? baseSettings,
  }) => TimetableApi.fetchTermSnapshot(term, baseSettings: baseSettings);

  @override
  Future<List<ScheduleEvent>> fetchExams(String term) =>
      TimetableApi.fetchExams(term);

  @override
  Future<ExamFetchResult> fetchExamsWithMeta(String term) =>
      TimetableApi.fetchExamsWithMeta(term);

  @override
  Future<List<UnscheduledExamCourse>> fetchUnscheduledExams(String term) =>
      TimetableApi.fetchUnscheduledExams(term);

  @override
  Future<List<JwxtTermOption>> fetchAvailableTerms() =>
      TimetableApi.fetchAvailableTerms();

  @override
  Future<TimetableSnapshot> fetchHistoricalTermSnapshot(
    String term, {
    TimetableSettings? baseSettings,
  }) => TimetableApi.fetchHistoricalTermSnapshot(
    term,
    baseSettings: baseSettings,
  );
}

/// 研究生教务课表与考试数据源占位。
///
/// 研究生账号无法访问本科生 `jwxt` 接口；本类作为独立实现入口预留，
/// 待研究生教务接口与认证契约明确后，在此替换为实际请求与解析逻辑。
class GraduateTimetableSource implements TimetableRemoteSource {
  const GraduateTimetableSource();

  static Never _notImplemented(String feature, String label) =>
      throw AcademicTrackNotImplementedException(
        '研究生$label接口暂未适配',
        feature: feature,
        track: AcademicTrack.graduate,
      );

  @override
  Future<TimetableSnapshot> fetchTermSnapshot(
    String term, {
    TimetableSettings? baseSettings,
  }) async => _notImplemented('timetable.courses', '课表');

  @override
  Future<List<ScheduleEvent>> fetchExams(String term) async =>
      _notImplemented('timetable.exams', '考试安排');

  @override
  Future<ExamFetchResult> fetchExamsWithMeta(String term) async =>
      _notImplemented('timetable.exams', '考试安排');

  @override
  Future<List<UnscheduledExamCourse>> fetchUnscheduledExams(
    String term,
  ) async => _notImplemented('timetable.unscheduled_exams', '未排考务');

  @override
  Future<List<JwxtTermOption>> fetchAvailableTerms() async =>
      _notImplemented('timetable.terms', '学期列表');

  @override
  Future<TimetableSnapshot> fetchHistoricalTermSnapshot(
    String term, {
    TimetableSettings? baseSettings,
  }) async => _notImplemented('timetable.historical_courses', '往年课表');
}
