import 'package:flutter_test/flutter_test.dart';

import 'package:nuist_sta_app/mini_apps/fitness_calculator/fitness_calculator.dart';

FitnessEstimate _estimate(
  Map<FitnessInput, String> inputs, {
  FitnessSex sex = FitnessSex.male,
  FitnessBatch batch = FitnessBatch.firstTwo,
}) => estimateFitness(
  sex: sex,
  batch: batch,
  measurements: {
    for (final entry in inputs.entries)
      entry.key: ?entry.key.parse(entry.value),
  },
);

void main() {
  test('本科年级对应正确的评分档，超出范围时留待手选', () {
    expect(FitnessGrade.fromNumber(1)?.batch, FitnessBatch.firstTwo);
    expect(FitnessGrade.fromNumber(2)?.batch, FitnessBatch.firstTwo);
    expect(FitnessGrade.fromNumber(3)?.batch, FitnessBatch.lastTwo);
    expect(FitnessGrade.fromNumber(4)?.batch, FitnessBatch.lastTwo);
    expect(FitnessGrade.fromNumber(5), isNull);
    expect(FitnessGrade.fromNumber(null), isNull);
  });

  test('原始输入支持小数、负体前屈、零次与两种耐力跑时间', () {
    expect(FitnessInput.flexibility.parse('−1.3'), -1.3);
    expect(FitnessInput.longJump.parse('208.5'), 208.5);
    expect(FitnessInput.pullUps.parse('0'), 0);
    expect(FitnessInput.sitUps.parse('1.5'), isNull);
    expect(FitnessInput.run1000.parse('245.5'), 245.5);
    expect(FitnessInput.run1000.parse('4:05.5'), 245.5);
    expect(FitnessInput.run800.parse('4：05'), 245);
    expect(FitnessInput.run800.parse('4′05″'), 245);
    expect(FitnessInput.run800.parse('4:60'), isNull);
    expect(FitnessInput.run800.parse('0:00'), isNull);
    expect(FitnessInput.sprint.parse('-1'), isNull);
    expect(FitnessInput.height.parse('0'), isNull);
    expect(FitnessInput.weight.parse('Infinity'), isNull);
  });

  test('男生前两次体测按达到的最高档计分，跳过引体向上的空档', () {
    final result = _estimate({
      FitnessInput.height: '175',
      FitnessInput.weight: '70',
      FitnessInput.vitalCapacity: '3110',
      FitnessInput.sprint: '8.95',
      FitnessInput.flexibility: '0',
      FitnessInput.longJump: '209',
      FitnessInput.pullUps: '14',
      FitnessInput.run1000: '268',
    });
    expect(result.bmi, 22.9);
    expect(result.items[FitnessItem.sprint]!.standardPoints, 60);
    expect(result.items[FitnessItem.flexibility]!.standardPoints, 20);
    expect(result.items[FitnessItem.repetitions]!.standardPoints, 76);
    final repetitions = result.items[FitnessItem.repetitions]!;
    expect(repetitions.nextBand, (points: 80, cutoff: 15));
    expect(repetitions.weightedHundredths(FitnessItem.repetitions), 760);
    final sprint = result.items[FitnessItem.sprint]!;
    expect(sprint.nextBand, (points: 62, cutoff: 8.9));
    expect(result.standardHundredths, 6360);
    expect(result.bonusPoints, 0);
    expect(result.totalHundredths, 6360);
  });

  test('女生后两次体测按对应阈值计分并直接累加附加分', () {
    final result = _estimate(
      {
        FitnessInput.height: '160',
        FitnessInput.weight: '61.4',
        FitnessInput.vitalCapacity: '3400',
        FitnessInput.sprint: '8.3',
        FitnessInput.flexibility: '13',
        FitnessInput.longJump: '201',
        FitnessInput.sitUps: '58',
        FitnessInput.run800: '3:06',
      },
      sex: FitnessSex.female,
      batch: FitnessBatch.lastTwo,
    );
    expect(result.bmi, 24);
    expect(result.bmiBand, FitnessBmiBand.overweight);
    expect(result.items[FitnessItem.bmi]!.standardPoints, 80);
    expect(result.items[FitnessItem.repetitions]!.bonusPoints, 1);
    expect(result.items[FitnessItem.enduranceRun]!.bonusPoints, 2);
    expect(result.standardHundredths, 8785);
    expect(result.totalHundredths, 9085);
  });

  test('BMI 的一位小数边界随性别切换，肥胖档为 60 分', () {
    final inputs = {FitnessInput.height: '200', FitnessInput.weight: '68.6'};
    final male = _estimate(inputs);
    final female = _estimate(inputs, sex: FitnessSex.female);
    expect(male.bmi, 17.2);
    expect(male.bmiBand, FitnessBmiBand.underweight);
    expect(female.bmiBand, FitnessBmiBand.normal);
    expect(male.items[FitnessItem.bmi]!.standardPoints, 80);
    expect(female.items[FitnessItem.bmi]!.standardPoints, 100);
    expect(
      _estimate({...inputs, FitnessInput.weight: '111.8'})
          .items[FitnessItem.bmi]!
          .standardPoints,
      60,
    );
  });

  test('跑步满分后才按快出的整秒达到对应加分档，总分封顶 120', () {
    final inputs = {
      FitnessInput.height: '175',
      FitnessInput.weight: '70',
      FitnessInput.vitalCapacity: '5140',
      FitnessInput.sprint: '6.6',
      FitnessInput.flexibility: '25.1',
      FitnessInput.longJump: '275',
      FitnessInput.pullUps: '40',
      FitnessInput.run1000: '2:39',
    };
    final best = _estimate(inputs, batch: FitnessBatch.lastTwo);
    expect(best.standardHundredths, 10000);
    expect(best.bonusPoints, 20);
    expect(best.totalHundredths, 12000);

    final beforeBonus = _estimate({FitnessInput.run1000: '3:13.01'})
        .items[FitnessItem.enduranceRun]!;
    final earnsBonus = _estimate({FitnessInput.run1000: '3:13'})
        .items[FitnessItem.enduranceRun]!;
    expect(beforeBonus.standardPoints, 100);
    expect(beforeBonus.bonusPoints, 0);
    expect(earnsBonus.bonusPoints, 1);
  });

  test('未填项目与已录入的 0 分区分，男女专属项目不会混用', () {
    final estimate = _estimate({
      FitnessInput.pullUps: '0',
      FitnessInput.flexibility: '-1.4',
      FitnessInput.run1000: '',
      FitnessInput.run800: '3:20',
    });
    expect(estimate.items[FitnessItem.repetitions]!.standardPoints, 0);
    expect(estimate.items[FitnessItem.repetitions]!.nextBand, (
      points: 10,
      cutoff: 5,
    ));
    expect(estimate.items[FitnessItem.flexibility]!.standardPoints, 0);
    expect(estimate.items.containsKey(FitnessItem.enduranceRun), isFalse);
    expect(estimate.totalHundredths, isNull);
  });
}
