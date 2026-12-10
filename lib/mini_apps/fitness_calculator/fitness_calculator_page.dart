import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_select.dart';
import '../../core/auth/student_academic_info.dart';
import '../../core/colors.dart';
import '../../core/logging/app_log.dart';
import '../../core/time_format.dart';
import '../../core/ui/app_bottom_sheet.dart';
import 'fitness_calculator.dart';

part 'fitness_calculator_keypad.dart';

/// 录入一次体测的原始成绩，实时查看估算分数。
class FitnessCalculatorPage extends StatefulWidget {
  const FitnessCalculatorPage({super.key});

  @override
  State<FitnessCalculatorPage> createState() => _FitnessCalculatorPageState();
}

class _FitnessCalculatorPageState extends State<FitnessCalculatorPage> {
  static final _log = AppLog.logger('fitness_calculator');

  final _values = <_Measure, String>{};
  FitnessSex? _sex;
  FitnessGrade? _grade;
  bool _manualSex = false;
  bool _manualGrade = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadProfile());
  }

  Future<void> _loadProfile() async {
    final source = StudentAcademics.source;
    if (source == null) return;
    try {
      final local = await source.readLocal();
      if (!mounted) return;
      _applyProfile(local);

      final fetchedAt = local.fetchedAt;
      if (source is StudentAcademicProfileSource &&
          local.portalBound &&
          (_sex == null ||
              _grade == null ||
              fetchedAt == null ||
              !isFetchedToday(fetchedAt))) {
        final updated = await source.refreshProfile();
        if (mounted) _applyProfile(updated);
      }
    } catch (error, stackTrace) {
      _log.warning(
        'academic_profile.unavailable',
        error: error,
        stackTrace: stackTrace,
      );
    }
  }

  void _applyProfile(StudentAcademicInfo profile) {
    final gender = switch ((
      profile.portalBound,
      profile.identityMatches,
      profile.gender,
    )) {
      (true, true, StudentGender.male) => FitnessSex.male,
      (true, true, StudentGender.female) => FitnessSex.female,
      _ => null,
    };
    final sex = _manualSex ? _sex : gender;
    final grade = _manualGrade
        ? _grade
        : FitnessGrade.fromNumber(profile.grade);
    if (sex == _sex && grade == _grade) return;
    setState(() {
      _sex = sex;
      _grade = grade;
    });
  }

  String _raw(_Measure measure) => _values[measure] ?? '';

  void _setValue(_Measure measure, String raw) {
    setState(() => _values[measure] = raw);
  }

  void _openKeypad(_Measure measure) {
    showAppModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (context) => _NumberPad(
        measure: measure,
        initialValue: _raw(measure),
        onChanged: (raw) => _setValue(measure, raw),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final sex = _sex;
    final grade = _grade;
    final minutes = sex == FitnessSex.female
        ? _Measure.run800Minutes
        : _Measure.run1000Minutes;
    final seconds = sex == FitnessSex.female
        ? _Measure.run800Seconds
        : _Measure.run1000Seconds;
    final repetitions = sex == FitnessSex.female
        ? _Measure.sitUps
        : _Measure.pullUps;
    final minutesText = _raw(minutes);
    final secondsText = _raw(seconds);
    final duration = sex?.enduranceInput.parse(
      _durationValue(minutesText, secondsText),
    );
    final entries = [
      (
        item: FitnessItem.vitalCapacity,
        title: '肺活量',
        measures: [_Measure.vitalCapacity],
      ),
      (item: FitnessItem.sprint, title: '50 米跑', measures: [_Measure.sprint]),
      (
        item: FitnessItem.longJump,
        title: '立定跳远',
        measures: [_Measure.longJump],
      ),
      if (sex != null)
        (
          item: FitnessItem.enduranceRun,
          title: sex == FitnessSex.male ? '1000 米跑' : '800 米跑',
          measures: [minutes, seconds],
        ),
      (
        item: FitnessItem.flexibility,
        title: '坐位体前屈',
        measures: [_Measure.flexibility],
      ),
      if (sex != null)
        (
          item: FitnessItem.repetitions,
          title: repetitions.label,
          measures: [repetitions],
        ),
    ];
    final estimate = sex == null || grade == null
        ? null
        : estimateFitness(
            sex: sex,
            batch: grade.batch,
            measurements: {
              for (final measure in _Measure.values)
                if (!measure.isDuration)
                  measure.input: ?measure.input.parse(_raw(measure)),
              sex.enduranceInput: ?duration,
            },
          );
    final summary = _EstimateCard(estimate: estimate);

    return Scaffold(
      backgroundColor: palette.pageBg,
      appBar: AppBar(title: const Text('体测成绩计算器')),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 860),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final scaler = MediaQuery.textScalerOf(context);
                final wide =
                    constraints.maxWidth >= 650 && scaler.scale(15) <= 20;
                final pinSummary =
                    constraints.maxHeight >= 300 && scaler.scale(14) <= 21;
                final edge = wide ? 24.0 : 16.0;
                const gap = 14.0;
                final contentWidth = constraints.maxWidth - edge * 2;
                final itemWidth = wide
                    ? (contentWidth - gap) / 2
                    : contentWidth;
                return Column(
                  children: [
                    Expanded(
                      child: ListView(
                        padding: EdgeInsets.fromLTRB(edge, 14, edge, 16),
                        children: [
                          _buildGroupPicker(),
                          const SizedBox(height: gap),
                          _buildCard(
                            context,
                            title: '身高体重（BMI）',
                            item: FitnessItem.bmi,
                            measures: const [_Measure.height, _Measure.weight],
                            estimate: estimate,
                          ),
                          const SizedBox(height: gap),
                          Wrap(
                            spacing: gap,
                            runSpacing: gap,
                            children: [
                              for (final entry in entries)
                                SizedBox(
                                  width: itemWidth,
                                  child: _buildCard(
                                    context,
                                    title: entry.title,
                                    item: entry.item,
                                    measures: entry.measures,
                                    estimate: estimate,
                                    invalidDuration:
                                        entry.item ==
                                            FitnessItem.enduranceRun &&
                                        duration == null &&
                                        (minutesText.isNotEmpty ||
                                            secondsText.isNotEmpty),
                                  ),
                                ),
                            ],
                          ),
                          if (!pinSummary) ...[
                            const SizedBox(height: gap),
                            summary,
                          ],
                          const SizedBox(height: gap),
                          Text(
                            '按南信大公布的《国家学生体质健康标准（2014 年修订）》大学组评分标准估算。',
                            style: TextStyle(
                              color: palette.labelText,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (pinSummary)
                      Padding(
                        padding: EdgeInsets.fromLTRB(edge, 0, edge, 12),
                        child: summary,
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildGroupPicker() => _InputPair(
    first: AppSelectField<FitnessGrade>(
      label: '年级',
      showLabel: true,
      searchable: false,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      value: _grade,
      options: [
        for (final grade in FitnessGrade.values)
          AppSelectOption(value: grade, label: grade.label),
      ],
      onChanged: (grade) => setState(() {
        _manualGrade = true;
        _grade = grade;
      }),
    ),
    second: AppSelectField<FitnessSex>(
      label: '性别',
      showLabel: true,
      searchable: false,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      value: _sex,
      options: const [
        AppSelectOption(value: FitnessSex.male, label: '男生'),
        AppSelectOption(value: FitnessSex.female, label: '女生'),
      ],
      onChanged: (sex) => setState(() {
        _manualSex = true;
        _sex = sex;
      }),
    ),
  );

  Widget _buildCard(
    BuildContext context, {
    required String title,
    required FitnessItem item,
    required List<_Measure> measures,
    required FitnessEstimate? estimate,
    bool invalidDuration = false,
  }) {
    final palette = AppPalette.of(context);
    final score = estimate?.items[item];
    final bmi = item == FitnessItem.bmi ? estimate?.bmi : null;
    final bmiBand = item == FitnessItem.bmi ? estimate?.bmiBand : null;
    final nextBand = score?.nextBand;
    final hint = switch (item) {
      FitnessItem.bmi when bmi != null =>
        '正常范围 ${_sex!.normalBmiMin}–${FitnessSex.normalBmiMax}',
      FitnessItem.enduranceRun when nextBand != null =>
        '跑到 ${_formatDuration(nextBand.cutoff)} 可得 ${nextBand.points} 分',
      FitnessItem.sprint when nextBand != null =>
        '跑到 ${_formatNumber(nextBand.cutoff)} 秒可得 ${nextBand.points} 分',
      _ when nextBand != null =>
        '达到 ${_formatNumber(nextBand.cutoff)} ${measures.single.unit} 可得 ${nextBand.points} 分',
      _ when score?.standardPoints == 100 => '已达满分档',
      _ => null,
    };
    final points = score?.standardPoints;
    final tone = switch (points) {
      null => palette.labelText,
      _
          when bmiBand == FitnessBmiBand.overweight ||
              bmiBand == FitnessBmiBand.underweight =>
        palette.warning,
      _ when bmiBand == FitnessBmiBand.obese => palette.danger,
      >= 90 => palette.success,
      >= 60 => palette.accent,
      >= 40 => palette.warning,
      _ => palette.danger,
    };
    final hasPair = measures.length == 2;
    final bmiBoundary = switch (bmi) {
      null => null,
      _ when bmiBand != FitnessBmiBand.normal => null,
      final value when value >= FitnessSex.normalBmiMax - .1 => '上限',
      final value when value <= _sex!.normalBmiMin + .1 => '下限',
      _ => null,
    };
    final inputs = [
      for (final measure in measures)
        _MeasureInput(
          measure: measure,
          value: _raw(measure),
          showLabel: hasPair,
          onPressed: () => _openKeypad(measure),
          onChanged: (value) => _setValue(measure, value),
          stepLimit:
              item == FitnessItem.enduranceRun &&
                  measure.decimal &&
                  _raw(measures.first).isNotEmpty
              ? 60
              : null,
        ),
    ];
    final hasInvalidValue =
        invalidDuration ||
        (!measures.first.isDuration &&
            measures.any((measure) {
              final raw = _raw(measure);
              return raw.isNotEmpty &&
                  raw != '-' &&
                  measure.input.parse(raw) == null;
            }));
    final contribution = score?.weightedHundredths(item);
    return _Card(
      tint: item == FitnessItem.bmi ? palette.accent : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.start,
            spacing: 8,
            runSpacing: 6,
            children: [
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 3,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      color: palette.titleText,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    '权重 ${item.weight}%',
                    style: TextStyle(
                      color: palette.labelText,
                      fontSize: 11,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              if (points != null)
                _Tag(
                  bmiBand == null
                      ? '$points 分'
                      : '$points 分 · ${bmiBand.label}',
                  tone: tone,
                ),
            ],
          ),
          const SizedBox(height: 14),
          if (hasPair)
            _InputPair(first: inputs.first, second: inputs.last)
          else
            inputs.single,
          if (hasInvalidValue)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                invalidDuration ? '分、秒同填时，秒数应小于 60，总用时须大于 0。' : '请输入有效的原始成绩',
                style: TextStyle(color: palette.danger, fontSize: 12),
              ),
            ),
          if (bmiBoundary != null) ...[
            const SizedBox(height: 8),
            Text(
              '当前 BMI 接近正常档$bmiBoundary',
              style: TextStyle(
                color: Color.lerp(palette.warning, palette.titleText, .44),
                fontSize: 12,
              ),
            ),
          ],
          if (contribution != null) ...[
            Divider(height: 22, color: palette.rowDivider),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 10,
              runSpacing: 5,
              children: [
                if (bmi != null)
                  Text(
                    'BMI ${bmi.toStringAsFixed(1)}',
                    style: TextStyle(
                      color: palette.titleText,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                Text(
                  '加权贡献 ${(contribution / 100).toStringAsFixed(2)} 分',
                  style: TextStyle(
                    color: palette.titleText,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (hint != null)
                  Text(
                    hint,
                    style: TextStyle(color: palette.labelText, fontSize: 12),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _InputPair extends StatelessWidget {
  const _InputPair({required this.first, required this.second});

  final Widget first;
  final Widget second;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
      if (constraints.maxWidth < 126 + 130 * scale) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [first, const SizedBox(height: 10), second],
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: first),
          const SizedBox(width: 12),
          Expanded(child: second),
        ],
      );
    },
  );
}

class _Tag extends StatelessWidget {
  const _Tag(this.label, {required this.tone});

  final String label;
  final Color tone;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: tone.withValues(alpha: .13),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
            color: Color.lerp(
              tone,
              palette.titleText,
              palette.isDark ? .20 : .50,
            ),
          ),
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child, this.tint});

  final Widget child;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final color = tint;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: palette.surface,
        gradient: color == null
            ? null
            : LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color.alphaBlend(
                    color.withValues(alpha: palette.isDark ? .13 : .06),
                    palette.surface,
                  ),
                  palette.surface,
                ],
              ),
        border: Border.all(color: palette.rowDivider),
        borderRadius: BorderRadius.circular(18),
      ),
      child: child,
    );
  }
}

class _EstimateCard extends StatelessWidget {
  const _EstimateCard({required this.estimate});

  final FitnessEstimate? estimate;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final result = estimate;
    final standard = result?.standardHundredths;
    final total = result?.totalHundredths;
    final details = switch ((result, standard)) {
      (null, _) => '先选择年级和性别',
      (final result?, null) =>
        '已录入 ${result.items.length}/${FitnessItem.values.length} 项',
      (final result?, final standard?) =>
        '标准分 ${_formatNumber(standard / 100)} · 附加分 ${result.bonusPoints}',
    };
    return _Card(
      tint: palette.accent,
      child: Semantics(
        liveRegion: true,
        child: Row(
          children: [
            Expanded(
              flex: 2,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '预计总分',
                    style: TextStyle(
                      color: palette.titleText,
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    details,
                    style: TextStyle(
                      color: palette.labelText,
                      fontSize: 12,
                      height: 1.3,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Align(
                alignment: Alignment.centerRight,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text.rich(
                    TextSpan(
                      text: total == null ? '—' : _formatNumber(total / 100),
                      children: [
                        if (total != null)
                          TextSpan(
                            text: ' 分',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: palette.labelText,
                            ),
                          ),
                      ],
                    ),
                    style: TextStyle(
                      color: total == null
                          ? palette.labelText
                          : Color.lerp(palette.accent, palette.titleText, .38),
                      fontSize: 30,
                      fontWeight: FontWeight.w800,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _formatNumber(num value) {
  final fixed = value.toStringAsFixed(2);
  return fixed.replaceFirst(RegExp(r'\.?0+$'), '');
}

String _formatDuration(num seconds) {
  final minutes = seconds ~/ 60;
  final rest = _formatNumber(seconds % 60);
  return '$minutes 分 $rest 秒';
}
