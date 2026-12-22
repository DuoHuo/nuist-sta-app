import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../core/colors.dart';
import '../../core/layout/windows_detail.dart';
import '../../core/ui/miuix_dialog.dart';
import 'timetable_controller.dart';
import 'timetable_exam_list_card.dart';
import 'timetable_exam_parser.dart';
import 'timetable_models.dart';
import 'timetable_persistence_feedback.dart';
import 'timetable_schedule_event.dart';
import 'timetable_settings_text.dart';

part 'windows/timetable_exam_settings_page.dart';

/// 考试安排的独立显示设置页，顶部预览直接使用考试列表卡片。
class TimetableExamSettingsPage extends StatelessWidget {
  /// 创建考试安排显示设置页。
  const TimetableExamSettingsPage({super.key, this.controller});

  /// 为空时用 [TimetableController.instance]。
  final TimetableController? controller;

  static const _rowMargin = EdgeInsets.symmetric(horizontal: 16, vertical: 12);

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return MiuixTheme(
      data: _examSettingsMiuixTheme(brightness),
      child: _buildPage(context),
    );
  }

  Widget _buildPage(BuildContext context) {
    final controller = this.controller ?? TimetableController.instance;
    final palette = AppPalette.of(context);
    final today = controller.now;
    final sample = ScheduleEvent(
      id: 'exam-settings-preview',
      kind: ScheduleKind.exam,
      source: ScheduleSource.manual,
      title: '高等数学',
      date: DateTime(today.year, today.month, today.day + 1),
      start: const TimeOfDayMinutes(9, 0),
      end: const TimeOfDayMinutes(10, 40),
      location: '明德楼S301',
    );
    return Scaffold(
      backgroundColor: palette.pageBg,
      appBar: AppBar(title: const Text('考试安排设置')),
      body: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final settings = controller.settingsForEditing;
          return ListView(
            padding: EdgeInsets.fromLTRB(
              16,
              0,
              16,
              16 + MediaQuery.paddingOf(context).bottom,
            ),
            children: [
              const MiuixSmallTitle(
                '预览',
                insideMargin: EdgeInsets.fromLTRB(4, 8, 4, 8),
              ),
              TimetableUpcomingExamCard(
                controller: controller,
                event: sample,
                today: today,
                settings: settings,
                displayMeta: const ExamDisplayMeta(
                  campusName: '校本部',
                  buildingName: '明德楼',
                  roomName: '明德楼S301',
                  seatNumber: '08',
                  examBatchName: '期末集中考试',
                ),
              ),
              const MiuixSmallTitle(
                '显示内容',
                insideMargin: EdgeInsets.fromLTRB(4, 14, 4, 8),
              ),
              _ExamSettingsCard(
                children: [
                  _preference(
                    key: const Key('exam_settings_campus'),
                    title: '显示校区',
                    value: settings.showExamCampus,
                    onChanged: (value) => controller.updateSettings(
                      controller.settingsForEditing.copyWith(
                        showExamCampus: value,
                      ),
                    ),
                  ),
                  _preference(
                    key: const Key('exam_settings_building'),
                    title: '显示楼栋名称',
                    value: settings.showExamBuilding,
                    onChanged: (value) => controller.updateSettings(
                      controller.settingsForEditing.copyWith(
                        showExamBuilding: value,
                      ),
                    ),
                  ),
                  _preference(
                    key: const Key('exam_settings_batch'),
                    title: '显示考试类型',
                    value: settings.showExamBatch,
                    onChanged: (value) => controller.updateSettings(
                      controller.settingsForEditing.copyWith(
                        showExamBatch: value,
                      ),
                    ),
                  ),
                  _preference(
                    key: const Key('exam_settings_seat'),
                    title: '显示座位号',
                    value: settings.showExamSeat,
                    onChanged: (value) => controller.updateSettings(
                      controller.settingsForEditing.copyWith(
                        showExamSeat: value,
                      ),
                    ),
                  ),
                  _preference(
                    key: const Key('exam_settings_countdown'),
                    title: '显示倒计时',
                    value: settings.showExamCountdown,
                    onChanged: (value) => controller.updateSettings(
                      controller.settingsForEditing.copyWith(
                        showExamCountdown: value,
                      ),
                    ),
                  ),
                  _preference(
                    key: const Key('exam_settings_week'),
                    title: '显示周数',
                    value: settings.showExamWeek,
                    onChanged: (value) => controller.updateSettings(
                      controller.settingsForEditing.copyWith(
                        showExamWeek: value,
                      ),
                    ),
                  ),
                ],
              ),
              const MiuixSmallTitle(
                '首页卡片',
                insideMargin: EdgeInsets.fromLTRB(4, 14, 4, 8),
              ),
              _ExamSettingsCard(
                children: [
                  _HomeMaxExamsRow(
                    key: const Key('tt_settings_home_max_exams'),
                    value: settings.homeMaxExams,
                    onSave: (value) async =>
                        await withTimetablePersistenceFeedback(
                          context,
                          () async {
                            await controller.updateSettings(
                              controller.settingsForEditing.copyWith(
                                homeMaxExams: value,
                              ),
                            );
                            return true;
                          },
                        ) ==
                        true,
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _preference({
    required Key key,
    required String title,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) => MiuixSwitchPreference(
    key: key,
    title: title,
    insideMargin: _rowMargin,
    value: value,
    onChanged: onChanged,
  );
}

/// Miuix 圆角卡片；按压高亮与点击热区按卡片形状裁剪。
class _ExamSettingsCard extends StatelessWidget {
  const _ExamSettingsCard({required this.children});

  final List<Widget> children;

  static const _radius = MiuixCardDefaults.cornerRadius;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return ClipPath(
      clipper: const ShapeBorderClipper(
        shape: MiuixSquircleBorder(cornerRadius: _radius),
      ),
      child: MiuixCard(
        cornerRadius: _radius,
        colors: MiuixCardColors(
          color: palette.surface,
          contentColor: palette.titleText,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
  }
}

class _HomeMaxExamsRow extends StatelessWidget {
  const _HomeMaxExamsRow({
    super.key,
    required this.value,
    required this.onSave,
  });

  final int value;
  final Future<bool> Function(int value) onSave;

  static const _fieldId = 'home_max_exams';
  static const _presets = <int, String>{1: '1', 2: '2', 3: '3', 4: '4'};
  static const int _customOptionValue = -1;

  Future<void> _openCustomDialog(BuildContext context) async {
    final picked = await showMiuixDialog<int>(
      context,
      title: TtSettingsText.homeMaxExams,
      builder: (_, dialog) => _HomeMaxExamsCustomContent(
        initialValue: value,
        onClose: dialog.close,
      ),
    );
    if (picked == null || !context.mounted) return;
    if (picked != value) {
      await onSave(picked);
    }
  }

  Future<void> _pickMenu(BuildContext context) async {
    final picked = await showMiuixOptionMenu<int>(
      context,
      anchorBounds: miuixAnchorRect(context),
      items: [
        for (final entry in _presets.entries)
          MiuixOptionItem(
            key: Key('tt_settings_${_fieldId}_opt_${entry.key}'),
            value: entry.key,
            label: entry.value,
            selected: entry.key == value,
          ),
        MiuixOptionItem(
          key: const Key('tt_settings_${_fieldId}_custom'),
          value: _customOptionValue,
          label: value > 4 ? '自定义（当前 $value）' : '自定义…',
          selected: value > 4,
        ),
      ],
    );
    if (!context.mounted || picked == null) return;
    if (picked == _customOptionValue) {
      await _openCustomDialog(context);
    } else if (picked != value) {
      await onSave(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return MiuixArrowPreference(
      title: TtSettingsText.homeMaxExams,
      summary: '大卡片生效，小卡片固定显示最近 2 场',
      insideMargin: TimetableExamSettingsPage._rowMargin,
      endActions: [MiuixText('$value', fontSize: 14, color: palette.labelText)],
      onClick: () => _pickMenu(context),
    );
  }
}

class _HomeMaxExamsCustomContent extends StatefulWidget {
  const _HomeMaxExamsCustomContent({
    required this.initialValue,
    required this.onClose,
  });

  final int initialValue;
  final ValueChanged<int?> onClose;

  @override
  State<_HomeMaxExamsCustomContent> createState() =>
      _HomeMaxExamsCustomContentState();
}

class _HomeMaxExamsCustomContentState
    extends State<_HomeMaxExamsCustomContent> {
  static const _fieldId = 'home_max_exams';

  late final TextEditingController _ctrl = () {
    final text = '${widget.initialValue}';
    return TextEditingController.fromValue(
      TextEditingValue(
        text: text,
        selection: TextSelection(baseOffset: 0, extentOffset: text.length),
      ),
    );
  }();
  final FocusNode _focusNode = FocusNode();
  Timer? _focusTimer;
  String? _error;

  @override
  void initState() {
    super.initState();
    _focusTimer = Timer(const Duration(milliseconds: 80), () {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _focusTimer?.cancel();
    _focusNode.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  void _confirm() {
    final parsed = int.tryParse(_ctrl.text.trim());
    if (parsed == null || parsed < 1 || parsed > kMaxHomeMaxItems) {
      setState(() {
        _error = '请输入 1 到 $kMaxHomeMaxItems 之间的整数';
      });
      return;
    }
    widget.onClose(parsed);
  }

  @override
  Widget build(BuildContext context) {
    final miuix = MiuixTheme.of(context);
    final primary = MiuixButtonDefaults.buttonColorsPrimary(context);
    return Column(
      key: const Key('tt_home_count_dialog_$_fieldId'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ListenableBuilder(
          listenable: _focusNode,
          builder: (context, _) {
            final focused = _focusNode.hasFocus;
            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                if (!_focusNode.hasFocus) _focusNode.requestFocus();
              },
              child: DecoratedBox(
                decoration: ShapeDecoration(
                  color: miuix.colors.secondaryContainer,
                  shape: MiuixSquircleBorder(
                    cornerRadius: 14,
                    side: focused
                        ? BorderSide(color: miuix.colors.primary, width: 1.6)
                        : BorderSide.none,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  child: TextField(
                    key: const Key('tt_home_count_input_$_fieldId'),
                    controller: _ctrl,
                    focusNode: _focusNode,
                    keyboardType: TextInputType.number,
                    textInputAction: TextInputAction.done,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 15,
                      color: miuix.colors.onBackground,
                    ),
                    cursorColor: miuix.colors.primary,
                    onChanged: (_) {
                      if (_error != null) setState(() => _error = null);
                    },
                    onSubmitted: (_) => _confirm(),
                    decoration: InputDecoration(
                      isDense: true,
                      contentPadding: EdgeInsets.zero,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      disabledBorder: InputBorder.none,
                      hintText: '输入 1–$kMaxHomeMaxItems 的整数',
                      hintStyle: TextStyle(
                        fontSize: 13.5,
                        color: miuix.colors.onSecondaryContainer.withValues(
                          alpha: 0.65,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          TimetablePersistenceErrorText(_error!),
        ],
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: MiuixButton(
                key: const Key('tt_home_count_cancel_$_fieldId'),
                onPressed: () => widget.onClose(null),
                child: const Text('取消'),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: MiuixButton(
                key: const Key('tt_home_count_confirm_$_fieldId'),
                colors: primary,
                onPressed: _confirm,
                child: const Text('确定'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

MiuixThemeData _examSettingsMiuixTheme(Brightness brightness) {
  final base = MiuixThemeData.of(brightness);
  final styles = base.textStyles;
  return base.copyWith(
    fontWeightAdjustment: base.fontWeightAdjustment - 100,
    textStyles: styles.copy(
      main: styles.main.copyWith(fontSize: 15, fontWeight: FontWeight.w500),
      button: styles.button.copyWith(fontSize: 15, fontWeight: FontWeight.w500),
      headline1: styles.headline1.copyWith(fontSize: 15),
      body1: styles.body1.copyWith(fontSize: 15),
      body2: styles.body2.copyWith(fontSize: 13),
      subtitle: styles.subtitle.copyWith(
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}
