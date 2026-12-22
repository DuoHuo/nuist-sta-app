import '../../core/academic_mode.dart';
import 'score_api.dart';
import 'score_models.dart';

/// 成绩远程数据源契约：本科生走 `jwxt`，研究生走独立教务实现。
abstract interface class ScoreRemoteSource {
  /// 当前全局教务模式对应的数据源。
  static ScoreRemoteSource get current =>
      forTrack(AppAcademicTrack.instance.value);

  /// 按指定 [track] 返回对应的远程数据源。
  static ScoreRemoteSource forTrack(AcademicTrack track) => switch (track) {
    AcademicTrack.undergraduate => const UndergraduateScoreSource(),
    AcademicTrack.graduate => const GraduateScoreSource(),
  };

  /// 当前数据源是否包含本科体测成绩查询。
  bool get supportsFitness;

  /// 拉取全部课程成绩报告。
  Future<ScoreReport> fetch();

  /// 拉取体测成绩批次。
  Future<List<FitnessScoreBatch>> fetchFitnessScores();
}

/// 本科生教务（`jwxt`）成绩数据源。
class UndergraduateScoreSource implements ScoreRemoteSource {
  const UndergraduateScoreSource();

  @override
  bool get supportsFitness => true;

  @override
  Future<ScoreReport> fetch() => ScoreApi.fetch();

  @override
  Future<List<FitnessScoreBatch>> fetchFitnessScores() =>
      ScoreApi.fetchFitnessScores();
}

/// 研究生教务成绩数据源占位。
///
/// 研究生账号无法访问本科生 `jwxt` 成绩与体测接口；待研究生教务接口明确后，
/// 在此接入研究生课程成绩查询与解析。
class GraduateScoreSource implements ScoreRemoteSource {
  const GraduateScoreSource();

  @override
  bool get supportsFitness => false;

  @override
  Future<ScoreReport> fetch() async =>
      throw const AcademicTrackNotImplementedException(
        '研究生成绩接口暂未适配',
        feature: 'score.courses',
        track: AcademicTrack.graduate,
      );

  @override
  Future<List<FitnessScoreBatch>> fetchFitnessScores() async =>
      throw const AcademicTrackNotImplementedException(
        '研究生教务不包含本科体测成绩',
        feature: 'score.fitness',
        track: AcademicTrack.graduate,
      );
}
