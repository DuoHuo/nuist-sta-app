import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/layout/windows_detail.dart';
import '../../core/navigation/app_page.dart';
import '../../core/ui/miuix_dialog.dart';
import 'timetable_color_picker.dart';
import 'timetable_colors.dart';
import 'timetable_controller.dart';
import 'timetable_models.dart';
import 'timetable_palette_editor_page.dart';
import 'timetable_persistence_feedback.dart';
import 'timetable_settings_widgets.dart';
import 'timetable_theme.dart';
import 'timetable_week_grid.dart';

part 'mobile/timetable_appearance_page.dart';
part 'windows/timetable_appearance_page.dart';

/// 课表外观：固定真实课表预览与独立滚动的四组设置，修改后即时刷新。
/// 短屏或大字号时预览默认收起；预览周独立于主课表的当前查看周。
abstract class _TimetableAppearancePageInput extends StatefulWidget {
  const _TimetableAppearancePageInput({super.key, this.controller});

  final TimetableController? controller;

  static const int opacityMin = 30;
  static const int opacityMax = 100;
  static const int opacityStep = 5;

  static const cellTextColorLabels = {
    CellTextColorMode.auto: '自动',
    CellTextColorMode.white: '白',
    CellTextColorMode.black: '黑',
  };

  static const homeMaxLabels = {1: '1', 2: '2', 3: '3', 4: '4'};
}

abstract class _TimetableAppearancePageState<
  T extends _TimetableAppearancePageInput
>
    extends State<T> {
  late final TimetableController _c =
      widget.controller ?? TimetableController.instance;
  PageController? _pageController;
  late int _previewWeek;
  bool _previewExpanded = false;
  int? _draftOpacity;
  double? _draftHeaderSize;
  double? _draftPeriodHeight;

  int get _totalWeeks => math.max(1, _c.totalWeeks);

  @override
  void initState() {
    super.initState();
    _previewWeek = _c.currentDisplayWeek.clamp(1, _totalWeeks).toInt();
    _pageController = PageController(initialPage: _previewWeek - 1);
    _c.addListener(_onControllerChanged);
  }

  @override
  void dispose() {
    _c.removeListener(_onControllerChanged);
    _pageController?.dispose();
    super.dispose();
  }

  /// 总周数缩小时钳制预览周并 jump；设置变更由 ListenableBuilder 同帧刷新。
  void _onControllerChanged() {
    final total = _totalWeeks;
    final clamped = _previewWeek.clamp(1, total).toInt();
    if (clamped == _previewWeek) return;
    _previewWeek = clamped;
    final pc = _pageController;
    if (pc != null && pc.hasClients) {
      final target = clamped - 1;
      final page = pc.page?.round() ?? pc.initialPage;
      if (page != target) pc.jumpToPage(target);
    }
  }

  void _onPreviewPageChanged(int index) {
    final week = (index + 1).clamp(1, _totalWeeks).toInt();
    if (week == _previewWeek) return;
    setState(() => _previewWeek = week);
  }

  Future<bool> _update(
    TimetableSettings Function(TimetableSettings s) change,
  ) async =>
      await withTimetablePersistenceFeedback(context, () async {
        await _c.updateSettings(change(_c.settingsForEditing));
        return true;
      }) ==
      true;

  Future<void> _pickBackgroundColor(BuildContext context) async {
    final palette = _c.activePalette;
    final defaultBg = Color(
      palette.backgroundColor ?? TimetableTheme.pageBg.toARGB32(),
    );
    final current = Color(
      _c.settings.backgroundColor ??
          palette.backgroundColor ??
          TimetableTheme.pageBg.toARGB32(),
    );
    await showTimetableColorPicker(
      context,
      current: current,
      defaultColor: defaultBg,
      previewTitle: '课表背景预览',
      showReset: _c.settings.backgroundColor != null,
      forBackground: true,
      title: '课表背景颜色',
      onSave: (pick) async {
        if (pick.reset) {
          if (_c.settings.backgroundColor == null) return true;
          await _c.updateSettings(
            _c.settingsForEditing.copyWith(clearBackgroundColor: true),
          );
          return true;
        }
        final argb = pick.color!.toARGB32() | 0xFF000000;
        if (argb == _c.settings.backgroundColor) return true;
        await _c.updateSettings(
          _c.settingsForEditing.copyWith(backgroundColor: argb),
        );
        return true;
      },
    );
  }

  Future<void> _pickExamColor(BuildContext context) async {
    await showTimetableColorPicker(
      context,
      current: Color(_c.settings.examColor),
      defaultColor: const Color(kDefaultExamColor),
      previewTitle: '考试',
      opacity: _c.settings.cellOpacity,
      textColorMode: _c.settings.cellTextColor,
      showReset: _c.settings.examColor != kDefaultExamColor,
      forExam: true,
      title: '考试颜色',
      onSave: (pick) async {
        final argb = pick.reset
            ? kDefaultExamColor
            : (pick.color!.toARGB32() | 0xFF000000);
        if (argb == _c.settings.examColor) return true;
        await _c.updateSettings(
          _c.settingsForEditing.copyWith(examColor: argb),
        );
        return true;
      },
    );
  }

  Future<void> _pickWeekStart(BuildContext anchorContext) async {
    final current = _c.settingsForEditing.weekStartsOnMonday;
    final choice = await showMiuixOptionMenu<bool>(
      anchorContext,
      anchorBounds: miuixAnchorRect(anchorContext),
      items: [
        MiuixOptionItem(value: true, label: '周一', selected: current),
        MiuixOptionItem(value: false, label: '周日', selected: !current),
      ],
    );
    if (choice == null || choice == current || !mounted) return;
    await withTimetablePersistenceFeedback(context, () async {
      await _c.updateSettings(
        _c.settingsForEditing.copyWith(weekStartsOnMonday: choice),
      );
      return true;
    });
  }
}

class _ApSliderRow extends StatelessWidget {
  const _ApSliderRow({
    required this.title,
    required this.valueLabel,
    required this.valueKey,
    required this.slider,
  });
  final String title;
  final String valueLabel;
  final Key valueKey;
  final Widget slider;

  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TimetableSettingsRow.textStyle(context),
                ),
              ),
              Text(
                valueLabel,
                key: valueKey,
                style: TimetableSettingsRow.textStyle(context)
                    .copyWith(color: colors.labelText),
              ),
            ],
          ),
          slider,
        ],
      ),
    );
  }
}

/// 配色方案二级页：展示内置预设、用户自定义色卡（新建/编辑/导入/导出/删除）与单课覆盖清理。
abstract class _TimetablePalettePageInput extends StatelessWidget {
  const _TimetablePalettePageInput({super.key, this.controller});

  final TimetableController? controller;

  Future<void> _selectPalette(
    BuildContext context,
    TimetableController c,
    String id,
  ) async {
    if (c.settings.paletteScheme == id) return;
    final nextPalette = resolveCoursePalette(id, c.customPalettes);
    final s = c.settingsForEditing;
    final nextOpacity = nextPalette.defaultCellOpacity ?? 100;
    await withTimetablePersistenceFeedback(
      context,
      () => c.updateSettings(
        s.copyWith(
          paletteScheme: id,
          cellOpacity: nextOpacity,
          cellOpacityCustomized: false,
          showGridLines: !nextPalette.useWakeupStyle,
          widgetWeekOpacity: nextOpacity,
          clearBackgroundColor: nextPalette.backgroundColor != null,
        ),
      ),
    );
  }

  Future<void> _confirmDeleteCustom(
    BuildContext context,
    TimetableController c,
    CoursePaletteDefinition palette,
  ) async {
    final confirmed = await showMiuixConfirmDialog(
      context,
      title: '删除自定义色卡',
      message: '确定删除「${palette.name}」吗？若当前正在使用，将自动切换回默认「晴空清透」。',
      confirmLabel: '删除',
      destructive: true,
    );
    if (!confirmed || !context.mounted) return;
    await withTimetablePersistenceFeedback(
      context,
      () => c.deleteCustomPalette(palette.id),
    );
  }

  Future<void> _confirmClearUserColors(
    BuildContext context,
    TimetableController c,
  ) async {
    final confirmed = await showMiuixConfirmDialog(
      context,
      title: '清空单课自定义颜色',
      message: '将清除当前课表中所有手动指定的单门课颜色，统一恢复为当前色卡自动分配。确定继续？',
      confirmLabel: '清空',
      destructive: true,
    );
    if (!confirmed || !context.mounted) return;
    await withTimetablePersistenceFeedback(
      context,
      () => c.clearAllUserCourseColors(),
    );
  }
}
