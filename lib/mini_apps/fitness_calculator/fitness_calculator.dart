part 'fitness_calculator_tables.dart';

/// 大学生体测的男生和女生评分表。
enum FitnessSex {
  male(FitnessInput.pullUps, FitnessInput.run1000, 17.9),
  female(FitnessInput.sitUps, FitnessInput.run800, 17.2);

  const FitnessSex(
    this.repetitionsInput,
    this.enduranceInput,
    this.normalBmiMin,
  );

  /// 本组的力量项目。
  final FitnessInput repetitionsInput;

  /// 本组的耐力跑项目。
  final FitnessInput enduranceInput;

  /// BMI 正常档的下限。
  final double normalBmiMin;

  /// 男女共用的 BMI 正常档上限。
  static const normalBmiMax = 23.9;
}

/// 南信大按测试次数使用国标相应的年级档。
enum FitnessBatch { firstTwo, lastTwo }

/// 用户选择的年级。同一学年的两个学期采用同一个评分档。
enum FitnessGrade {
  first('大一', FitnessBatch.firstTwo),
  second('大二', FitnessBatch.firstTwo),
  third('大三', FitnessBatch.lastTwo),
  fourth('大四', FitnessBatch.lastTwo);

  const FitnessGrade(this.label, this.batch);

  final String label;
  final FitnessBatch batch;

  /// 只匹配学校已公布评分表的四个年级。
  static FitnessGrade? fromNumber(int? grade) =>
      grade != null && grade >= 1 && grade <= values.length
      ? values[grade - 1]
      : null;
}

/// 七个计分项目及其标准分权重（百分比）。
enum FitnessItem {
  bmi(15),
  vitalCapacity(15, thresholds: _vitalCapacity),
  sprint(20, thresholds: _sprint, lowerIsBetter: true),
  flexibility(10, thresholds: _flexibility),
  longJump(10, thresholds: _longJump),
  repetitions(10, thresholds: _repetitions),
  enduranceRun(20, thresholds: _enduranceRun, lowerIsBetter: true);

  const FitnessItem(
    this.weight, {
    this._thresholds,
    this._lowerIsBetter = false,
  });

  /// 单项得分在标准分中的权重。
  final int weight;
  final List<_Thresholds>? _thresholds;
  final bool _lowerIsBetter;
}

/// 体测原始记录使用厘米、千克、毫升、秒与次数。
enum FitnessInput {
  height,
  weight,
  vitalCapacity,
  sprint,
  flexibility,
  longJump,
  pullUps,
  sitUps,
  run1000,
  run800;

  /// 将原始输入转换成计分表所需的单位。空白或无效的输入返回 null。
  num? parse(String raw) {
    final text = raw.trim().replaceAll('−', '-');
    switch (this) {
      case FitnessInput.pullUps:
      case FitnessInput.sitUps:
        return _unsignedInteger.hasMatch(text) ? int.tryParse(text) : null;
      case FitnessInput.run1000:
      case FitnessInput.run800:
        return _parseEnduranceTime(text);
      default:
        final value = _parseDecimal(text);
        if (value == null) return null;
        return switch (this) {
          FitnessInput.flexibility => value,
          FitnessInput.longJump => value >= 0 ? value : null,
          _ => value > 0 ? value : null,
        };
    }
  }
}

final _unsignedInteger = RegExp(r'^\d+$');
final _decimal = RegExp(r'^-?(?:\d+(?:\.\d*)?|\.\d+)$');
final _minutesAndSeconds = RegExp(
  r'''^(\d+)\s*[:：'′]\s*(\d{1,2}(?:\.\d+)?)\s*["″]?$''',
);

double? _parseDecimal(String text) {
  if (!_decimal.hasMatch(text)) return null;
  final value = double.tryParse(text);
  return value != null && value.isFinite ? value : null;
}

double? _parseEnduranceTime(String text) {
  final parts = _minutesAndSeconds.firstMatch(text);
  if (parts == null) {
    final seconds = _parseDecimal(text);
    return seconds != null && seconds > 0 ? seconds : null;
  }

  final minutes = double.parse(parts[1]!);
  final seconds = double.parse(parts[2]!);
  final total = minutes * 60 + seconds;
  return seconds < 60 && total.isFinite && total > 0 ? total : null;
}

/// 单项查表所得的分数与直接计入总分的附加分。
class FitnessItemScore {
  const FitnessItemScore._(
    this.standardPoints, {
    this.bonusPoints = 0,
    this.nextBand,
  });

  final int standardPoints;
  final int bonusPoints;

  /// 下一个更高的标准分档及达到该档所需的原始成绩。
  final ({int points, num cutoff})? nextBand;

  /// 当前项目计入标准总分的贡献，以百分之一分为单位。
  int weightedHundredths(FitnessItem item) => standardPoints * item.weight;
}

/// 学校评分表中的 BMI 分类。
enum FitnessBmiBand {
  normal('正常', 100),
  underweight('低体重', 80),
  overweight('超重', 80),
  obese('肥胖', 60);

  const FitnessBmiBand(this.label, this.points);

  final String label;
  final int points;
}

/// 一次体测的估算结果。可以在七个项目尚未填全时查看已经算出的单项。
class FitnessEstimate {
  FitnessEstimate._(
    this.bmi,
    this.bmiBand,
    Map<FitnessItem, FitnessItemScore> items,
  ) : items = Map.unmodifiable(items);

  /// 按学校 BMI 评分表的一位小数精度取值。
  final double? bmi;
  final FitnessBmiBand? bmiBand;

  /// 已录入项目的分数。
  final Map<FitnessItem, FitnessItemScore> items;

  /// 加权标准分，以百分之一分为单位。未填全时没有总分。
  int? get standardHundredths {
    if (items.length != FitnessItem.values.length) return null;
    return items.entries.fold<int>(
      0,
      (total, entry) => total + entry.value.weightedHundredths(entry.key),
    );
  }

  /// 力量项目和耐力跑的附加分直接相加，不乘权重。
  int get bonusPoints =>
      items.values.fold(0, (total, score) => total + score.bonusPoints);

  /// 单次体测的估算总分，以百分之一分为单位，最高为 120 分。
  int? get totalHundredths {
    final standard = standardHundredths;
    return standard == null ? null : standard + bonusPoints * 100;
  }
}

/// 将通过 [FitnessInput.parse] 验证的原始成绩换算成南信大体测分数。
FitnessEstimate estimateFitness({
  required FitnessSex sex,
  required FitnessBatch batch,
  required Map<FitnessInput, num> measurements,
}) {
  final height = measurements[FitnessInput.height];
  final weight = measurements[FitnessInput.weight];
  double? bmi;
  if (height != null && weight != null) {
    final meters = height / 100;
    final tenths = weight * 10 / (meters * meters);
    if (tenths.isFinite && tenths > 0) bmi = tenths.roundToDouble() / 10;
  }
  final bmiBand = switch (bmi) {
    null => null,
    final value when value < sex.normalBmiMin => FitnessBmiBand.underweight,
    <= FitnessSex.normalBmiMax => FitnessBmiBand.normal,
    < 28 => FitnessBmiBand.overweight,
    _ => FitnessBmiBand.obese,
  };

  final values = <FitnessItem, num?>{
    FitnessItem.vitalCapacity: measurements[FitnessInput.vitalCapacity],
    FitnessItem.sprint: measurements[FitnessInput.sprint],
    FitnessItem.flexibility: measurements[FitnessInput.flexibility],
    FitnessItem.longJump: measurements[FitnessInput.longJump],
    FitnessItem.repetitions: measurements[sex.repetitionsInput],
    FitnessItem.enduranceRun: measurements[sex.enduranceInput],
  };
  final items = {
    if (bmiBand != null) FitnessItem.bmi: FitnessItemScore._(bmiBand.points),
    for (final entry in values.entries)
      if (entry.value case final value?)
        entry.key: _scoreItem(entry.key, sex, batch, value),
  };
  return FitnessEstimate._(bmi, bmiBand, items);
}

FitnessItemScore _scoreItem(
  FitnessItem item,
  FitnessSex sex,
  FitnessBatch batch,
  num value,
) {
  final thresholds = item._thresholds!;
  ({int points, num cutoff})? nextBand;
  for (var index = 0; index < thresholds.length; index++) {
    final cutoff = _thresholdForGroup(thresholds[index], sex, batch);
    if (cutoff == null) continue;
    final points = _scoreBands[index];
    if (item._lowerIsBetter ? value > cutoff : value < cutoff) {
      nextBand = (points: points, cutoff: cutoff);
      continue;
    }
    if (points != 100) return FitnessItemScore._(points, nextBand: nextBand);

    final bonus = switch (item) {
      FitnessItem.repetitions =>
        (value.toInt() - cutoff.toInt()).clamp(0, 10).toInt(),
      FitnessItem.enduranceRun =>
        (sex == FitnessSex.male ? _run1000Bonus : _run800Bonus)
            .where((secondsFaster) => cutoff - value >= secondsFaster)
            .length,
      _ => 0,
    };
    return FitnessItemScore._(points, bonusPoints: bonus);
  }

  return FitnessItemScore._(0, nextBand: nextBand);
}

num? _thresholdForGroup(_Thresholds row, FitnessSex sex, FitnessBatch batch) =>
    switch ((sex, batch)) {
      (FitnessSex.male, FitnessBatch.firstTwo) => row.$1,
      (FitnessSex.male, FitnessBatch.lastTwo) => row.$2,
      (FitnessSex.female, FitnessBatch.firstTwo) => row.$3,
      (FitnessSex.female, FitnessBatch.lastTwo) => row.$4,
    };
