part of 'fitness_calculator_page.dart';

enum _Measure {
  height(FitnessInput.height, '身高', 'cm', step: .1),
  weight(FitnessInput.weight, '体重', 'kg', step: .1),
  vitalCapacity(FitnessInput.vitalCapacity, '肺活量', 'mL'),
  sprint(FitnessInput.sprint, '50 米跑', '秒', step: .1),
  longJump(FitnessInput.longJump, '立定跳远', 'cm'),
  flexibility(FitnessInput.flexibility, '坐位体前屈', 'cm', step: .1),
  pullUps(FitnessInput.pullUps, '引体向上', '次', decimal: false),
  sitUps(FitnessInput.sitUps, '1 分钟仰卧起坐', '次', decimal: false),
  run1000Minutes(FitnessInput.run1000, '分钟', '', decimal: false),
  run1000Seconds(FitnessInput.run1000, '秒数', ''),
  run800Minutes(FitnessInput.run800, '分钟', '', decimal: false),
  run800Seconds(FitnessInput.run800, '秒数', '');

  const _Measure(
    this.input,
    this.label,
    this.unit, {
    this.step = 1,
    this.decimal = true,
  });

  final FitnessInput input;
  final String label;
  final String unit;
  final num step;
  final bool decimal;

  bool get signed => this == flexibility;
  bool get isDuration =>
      input == FitnessInput.run1000 || input == FitnessInput.run800;
  num get minimum => switch (this) {
    height || weight || sprint || vitalCapacity => step,
    _ => 0,
  };

  String get labelWithUnit => unit.isEmpty ? label : '$label（$unit）';
}

String _durationValue(String minutes, String seconds) {
  if (minutes.isEmpty) return seconds;
  final part = seconds.isEmpty || seconds.endsWith('.')
      ? '${seconds}0'
      : seconds;
  return '$minutes:$part';
}

class _MeasureInput extends StatelessWidget {
  const _MeasureInput({
    required this.measure,
    required this.value,
    required this.showLabel,
    required this.onPressed,
    required this.onChanged,
    this.stepLimit,
  });

  final _Measure measure;
  final String value;
  final bool showLabel;
  final VoidCallback onPressed;
  final ValueChanged<String> onChanged;
  final num? stepLimit;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final current = double.tryParse(value);
    final next = current == null ? null : current + measure.step;
    final previous = current == null ? null : current - measure.step;
    final separator = Container(width: 1, height: 19, color: palette.divider);
    final bar = Material(
      color: palette.pageBg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(11),
        side: BorderSide(color: palette.rowDivider),
      ),
      clipBehavior: Clip.antiAlias,
      child: Row(
        children: [
          IconButton(
            tooltip: '减少${measure.label}',
            icon: const Icon(Icons.remove, size: 17),
            color: palette.accent,
            constraints: const BoxConstraints.tightFor(width: 40, height: 46),
            padding: EdgeInsets.zero,
            onPressed:
                previous != null &&
                    (measure.signed || previous >= measure.minimum - 1e-9)
                ? () => _useStep(previous)
                : null,
          ),
          separator,
          Expanded(
            child: Tooltip(
              message: '录入${measure.label}',
              child: TextButton(
                key: ValueKey('fitness-input-${measure.name}'),
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 46),
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: const RoundedRectangleBorder(),
                ),
                onPressed: onPressed,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text.rich(
                    TextSpan(
                      text: value.isEmpty ? '输入' : value,
                      children: [
                        if (!showLabel && measure.unit.isNotEmpty)
                          TextSpan(
                            text: ' ${measure.unit}',
                            style: TextStyle(
                              color: palette.labelText,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                      ],
                    ),
                    style: TextStyle(
                      color: value.isEmpty
                          ? Color.lerp(palette.accent, palette.titleText, .36)
                          : palette.titleText,
                      fontSize: value.isEmpty ? 13 : 18,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ),
          ),
          separator,
          IconButton(
            tooltip: '增加${measure.label}',
            icon: const Icon(Icons.add, size: 17),
            color: palette.accent,
            constraints: const BoxConstraints.tightFor(width: 40, height: 46),
            padding: EdgeInsets.zero,
            onPressed: next != null && (stepLimit == null || next < stepLimit!)
                ? () => _useStep(next)
                : null,
          ),
        ],
      ),
    );

    final unitStyle = TextStyle(
      color: palette.labelText,
      fontSize: 12,
      fontWeight: FontWeight.w500,
    );
    if (showLabel) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(measure.labelWithUnit, style: unitStyle),
          const SizedBox(height: 6),
          bar,
        ],
      );
    }
    return bar;
  }

  void _useStep(double valueWithStep) {
    final parts = value.split('.');
    final precision = parts.length == 2 && parts.last.isNotEmpty
        ? parts.last.length
        : 1;
    final valueText = valueWithStep.toStringAsFixed(precision);
    final trimmed = valueText.replaceFirst(RegExp(r'\.?0+$'), '');
    onChanged(trimmed == '-0' ? '0' : trimmed);
  }
}

class _NumberPad extends StatefulWidget {
  const _NumberPad({
    required this.measure,
    required this.initialValue,
    required this.onChanged,
  });

  final _Measure measure;
  final String initialValue;
  final ValueChanged<String> onChanged;

  @override
  State<_NumberPad> createState() => _NumberPadState();
}

class _NumberPadState extends State<_NumberPad> {
  late String _value = widget.initialValue;
  bool _replace = true;
  String _replacementSign = '';

  void _press(String key) {
    final previous = _value;
    if (key == '⌫' && previous.isEmpty) return;
    final base = _replace ? _replacementSign : previous;
    final next = switch (key) {
      '⌫' => previous.substring(0, previous.length - 1),
      '±' => previous.startsWith('-') ? previous.substring(1) : '-$previous',
      '.' when base.contains('.') => base,
      '.' when base.isEmpty || base == '-' => '${base}0.',
      _ when base == '0' => key,
      _ when base == '-0' => '-$key',
      _ => '$base$key',
    };
    if (next.length > (next.startsWith('-') ? 11 : 10)) return;
    if (key == '±' && _replace) {
      _replacementSign = next.startsWith('-') ? '-' : '';
    } else {
      _replace = false;
    }
    if (next == previous) return;
    setState(() => _value = next);
    widget.onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final measure = widget.measure;
    final keyStyle = TextButton.styleFrom(
      minimumSize: const Size(0, 48),
      padding: const EdgeInsets.symmetric(vertical: 8),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      backgroundColor: palette.pageBg,
      foregroundColor: palette.titleText,
      side: BorderSide(color: palette.rowDivider),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      textStyle: const TextStyle(
        fontSize: 20,
        fontWeight: FontWeight.w600,
        fontFeatures: [FontFeature.tabularFigures()],
      ),
    );
    const keys = [
      ['1', '2', '3'],
      ['4', '5', '6'],
      ['7', '8', '9'],
      ['.', '0', '⌫'],
    ];

    return SafeArea(
      top: false,
      child: Align(
        alignment: Alignment.topCenter,
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '录入${measure.labelWithUnit}',
                  style: TextStyle(
                    color: palette.titleText,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (measure.isDuration && measure.decimal)
                  Text(
                    '可以单独录入总秒数',
                    style: TextStyle(color: palette.labelText, fontSize: 12),
                  ),
                const SizedBox(height: 10),
                Container(
                  constraints: const BoxConstraints(minHeight: 58),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: Color.alphaBlend(
                      palette.accent.withValues(alpha: .06),
                      palette.surface,
                    ),
                    border: Border.all(
                      color: palette.accent.withValues(alpha: .25),
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          _value.isEmpty ? '—' : _value,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: palette.titleText,
                            fontSize: 30,
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      if (measure.signed)
                        Tooltip(
                          message: '切换正负',
                          child: TextButton(
                            key: const ValueKey('fitness-key-±'),
                            onPressed: () => _press('±'),
                            child: const Text(
                              '±',
                              style: TextStyle(fontSize: 19),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                for (final row in keys)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 7),
                    child: Row(
                      children: [
                        for (final (index, key) in row.indexed) ...[
                          if (index != 0) const SizedBox(width: 8),
                          Expanded(
                            child: TextButton(
                              key: ValueKey('fitness-key-$key'),
                              style: keyStyle,
                              onPressed: key == '.' && !measure.decimal
                                  ? null
                                  : () => _press(key),
                              child: key == '⌫'
                                  ? const Icon(
                                      Icons.backspace_outlined,
                                      size: 19,
                                      semanticLabel: '退格',
                                    )
                                  : Text(key),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                const SizedBox(height: 2),
                FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 46),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('确定'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
