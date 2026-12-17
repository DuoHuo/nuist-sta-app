import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/navigation/app_page.dart';
import '../../core/ui/miuix_dialog.dart';
import 'timetable_color_picker.dart';
import 'timetable_colors.dart';
import 'timetable_controller.dart';
import 'timetable_models.dart';
import 'timetable_palette_editor_page.dart';
import 'timetable_persistence_feedback.dart';
import 'timetable_theme.dart';
import 'timetable_settings_widgets.dart';
import 'timetable_week_grid.dart';

/// 课表外观：固定真实课表预览与独立滚动的四组设置，修改后即时刷新。
/// 短屏或大字号时预览默认收起；预览周独立于主课表的当前查看周。
class TimetableAppearancePage extends StatefulWidget {
  const TimetableAppearancePage({super.key, this.controller});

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

  @override
  State<TimetableAppearancePage> createState() =>
      _TimetableAppearancePageState();
}

class _TimetableAppearancePageState extends State<TimetableAppearancePage> {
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

  @override
  Widget build(BuildContext context) {
    final c = _c;
    final pc = _pageController;
    return Scaffold(
      resizeToAvoidBottomInset: false,
      backgroundColor: TimetableTheme.colorsOf(context).pageBg,
      appBar: AppBar(title: const Text('外观')),
      body: ListenableBuilder(
        listenable: c,
        builder: (context, _) {
          final s = c.settings;
          final previewSettings = s.copyWith(
            cellOpacity: _draftOpacity ?? s.cellOpacity,
            cellOpacityCustomized:
                _draftOpacity != null || s.cellOpacityCustomized,
            headerTextSize: _draftHeaderSize ?? s.headerTextSize,
            periodHeight: _draftPeriodHeight ?? s.periodHeight,
          );
          final colors = TimetableTheme.colorsOf(context);
          final previewPalette = c.paletteForScheme(
            previewSettings.paletteScheme,
          );
          final previewBgSpec = TimetableTheme.resolveBackground(
            brightness: colors.brightness,
            settings: previewSettings,
            palette: previewPalette,
          );
          final opacity = previewBgSpec.effectiveOpacity.clamp(
            TimetableAppearancePage.opacityMin,
            TimetableAppearancePage.opacityMax,
          );
          final headerSize = previewSettings.headerTextSize
              .clamp(kHeaderTextSizeMin, kHeaderTextSizeMax)
              .toDouble();
          final periodHeight = previewSettings.periodHeight
              .clamp(
                TimetableTheme.periodHeightMin,
                TimetableTheme.periodHeightMax,
              )
              .toDouble();
          final total = _totalWeeks;
          // 选色键盘升起时列表末尾仍按 viewPadding 留出导航栏高度，预览与设置列表不随键盘逐帧重排。
          return SafeArea(
            top: false,
            // 内容画到导航栏下方，列表末尾留白里补上导航栏高度。
            bottom: false,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final textScale =
                    MediaQuery.textScalerOf(context).scale(14) / 14;
                final previewHeight = math.min(
                  MediaQuery.sizeOf(context).height * 0.38,
                  constraints.maxHeight * 0.45,
                );
                final collapsible =
                    previewHeight < 160 ||
                    constraints.maxHeight < 560 ||
                    textScale >= 1.5;
                final expanded = !collapsible || _previewExpanded;
                return Column(
                  children: [
                    if (collapsible)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                        child: Material(
                          color: colors.surface,
                          borderRadius: BorderRadius.circular(
                            TimetableTheme.cardRadius,
                          ),
                          child: InkWell(
                            key: const Key(
                              'tt_appearance_preview_collapse_bar',
                            ),
                            borderRadius: BorderRadius.circular(
                              TimetableTheme.cardRadius,
                            ),
                            onTap: () => setState(
                              () => _previewExpanded = !_previewExpanded,
                            ),
                            child: SizedBox(
                              height: 44,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        '预览 · 第 $_previewWeek 周',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TimetableTheme.bodyStyle(
                                          color: colors.titleText,
                                        ),
                                      ),
                                    ),
                                    Icon(
                                      expanded
                                          ? Icons.expand_less
                                          : Icons.expand_more,
                                      color: colors.hint,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (expanded)
                      SizedBox(
                        key: const Key('tt_appearance_preview_expanded'),
                        height: previewHeight,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(
                            TimetableTheme.pagePaddingH,
                            8,
                            TimetableTheme.pagePaddingH,
                            0,
                          ),
                          child: Material(
                            key: const Key('tt_appearance_preview'),
                            color: Colors.transparent,
                            borderRadius: BorderRadius.circular(
                              TimetableTheme.cardRadius,
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: DecoratedBox(
                              decoration: previewBgSpec.backgroundDecoration,
                              child: pc == null
                                  ? const SizedBox.shrink()
                                  // 只在外层限制字号：选色键盘逐帧改变视图内边距时，
                                  // 仅重建这层 MediaQuery，不重建预览周网格。
                                  : MediaQuery.withClampedTextScaling(
                                      maxScaleFactor: 1.3,
                                      child: PageView.builder(
                                        key: const Key(
                                          'tt_appearance_preview_pager',
                                        ),
                                        controller: pc,
                                        itemCount: total,
                                        onPageChanged: _onPreviewPageChanged,
                                        itemBuilder: (context, index) {
                                          final week = index + 1;
                                          return WeekGrid(
                                            key: week == _previewWeek
                                                ? const Key(
                                                    'tt_appearance_preview_grid',
                                                  )
                                                : ValueKey(
                                                    'tt_appearance_preview_grid_$week',
                                                  ),
                                            week: week,
                                            controller: c,
                                            settingsOverride: previewSettings,
                                            enableDrag: false,
                                            previewMode: true,
                                          );
                                        },
                                      ),
                                    ),
                            ),
                          ),
                        ),
                      ),
                    // 设置区在预览/折叠条分界线处裁切，上滚时不与预览叠层。
                    Expanded(
                      child: ClipRect(
                        key: const Key('tt_appearance_settings_clip'),
                        child: ListView(
                          key: const Key('tt_appearance_settings_list'),
                          padding: EdgeInsets.only(
                            bottom:
                                24 + MediaQuery.viewPaddingOf(context).bottom,
                          ),
                          children: [
                            TimetableSettingsGroup(
                              key: const Key('tt_appearance_group_week'),
                              title: '周视图',
                              children: [
                                Builder(
                                  builder: (rowContext) => TimetableSettingsRow(
                                    key: const Key('tt_settings_week_start'),
                                    title: '一周起始',
                                    value: s.weekStartsOnMonday ? '周一' : '周日',
                                    showChevron: true,
                                    onTap: () => _pickWeekStart(rowContext),
                                  ),
                                ),
                                TimetableSettingsSwitchRow(
                                  key: const Key('tt_settings_saturday'),
                                  title: '显示周六',
                                  value: s.showSaturday,
                                  onChanged: (v) => _update(
                                    (x) => x.copyWith(showSaturday: v),
                                  ),
                                ),
                                TimetableSettingsSwitchRow(
                                  key: const Key('tt_settings_sunday'),
                                  title: '显示周日',
                                  value: s.showSunday,
                                  onChanged: (v) =>
                                      _update((x) => x.copyWith(showSunday: v)),
                                ),
                              ],
                            ),
                            TimetableSettingsGroup(
                              key: const Key('tt_settings_group_exam'),
                              title: '考试',
                              children: [
                                TimetableSettingsSwitchRow(
                                  key: const Key('tt_settings_show_exams'),
                                  title: '显示考试',
                                  value: s.showExams,
                                  onChanged: (v) =>
                                      _update((x) => x.copyWith(showExams: v)),
                                ),
                                TimetableSettingsRow(
                                  key: const Key('tt_settings_exam_color'),
                                  title: '考试颜色',
                                  onTap: () => _pickExamColor(context),
                                  showChevron: true,
                                  trailing: ExcludeSemantics(
                                    child: Container(
                                      key: const Key(
                                        'tt_settings_exam_color_swatch',
                                      ),
                                      width: 18,
                                      height: 18,
                                      decoration: BoxDecoration(
                                        color: TimetableTheme.examCellBg(
                                          Color(s.examColor),
                                          dark: colors.isDark,
                                        ),
                                        borderRadius: BorderRadius.circular(4),
                                        border: Border.all(
                                          color: colors.divider,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            TimetableSettingsGroup(
                              key: const Key('tt_appearance_group_cell_info'),
                              title: '格子信息',
                              children: [
                                TimetableSettingsSwitchRow(
                                  key: const Key('tt_settings_show_location'),
                                  title: '显示地点',
                                  value: s.showLocation,
                                  onChanged: (v) => _update(
                                    (x) => x.copyWith(showLocation: v),
                                  ),
                                ),
                                TimetableSettingsSwitchRow(
                                  key: const Key('tt_settings_show_teacher'),
                                  title: '显示教师',
                                  value: s.showTeacher,
                                  onChanged: (v) => _update(
                                    (x) => x.copyWith(showTeacher: v),
                                  ),
                                ),
                                TimetableSettingsSwitchRow(
                                  key: const Key('tt_settings_non_current'),
                                  title: '显示非本周课',
                                  value: s.showNonCurrentWeek,
                                  onChanged: (v) => _update(
                                    (x) => x.copyWith(showNonCurrentWeek: v),
                                  ),
                                ),
                              ],
                            ),
                            TimetableSettingsGroup(
                              key: const Key('tt_appearance_group'),
                              title: '外观',
                              children: [
                                TimetableSettingsRow(
                                  key: const Key('tt_settings_palette_entry'),
                                  title: '配色方案',
                                  value: c.activePalette.name,
                                  showChevron: true,
                                  onTap: () => Navigator.of(context).push(
                                    AppPageRoute<void>(
                                      builder: (_) =>
                                          TimetablePalettePage(controller: c),
                                    ),
                                  ),
                                ),
                                TimetableSettingsRow(
                                  key: const Key(
                                    'tt_settings_background_color',
                                  ),
                                  title: '课表背景',
                                  onTap: () => _pickBackgroundColor(context),
                                  showChevron: true,
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        s.backgroundColor != null
                                            ? '自定义'
                                            : (c
                                                          .activePalette
                                                          .backgroundColor !=
                                                      null
                                                  ? '跟随方案'
                                                  : '默认'),
                                        style: TimetableTheme.captionStyle(
                                          color: colors.hint,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      ExcludeSemantics(
                                        child: Container(
                                          key: const Key(
                                            'tt_settings_background_color_swatch',
                                          ),
                                          width: 18,
                                          height: 18,
                                          decoration: BoxDecoration(
                                            gradient:
                                                previewBgSpec.bottomColor !=
                                                    null
                                                ? LinearGradient(
                                                    begin: Alignment.topCenter,
                                                    end: Alignment.bottomCenter,
                                                    colors: [
                                                      previewBgSpec.topColor,
                                                      previewBgSpec
                                                          .bottomColor!,
                                                    ],
                                                  )
                                                : null,
                                            color:
                                                previewBgSpec.bottomColor ==
                                                    null
                                                ? previewBgSpec.topColor
                                                : null,
                                            borderRadius: BorderRadius.circular(
                                              4,
                                            ),
                                            border: Border.all(
                                              color: colors.divider,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                TimetableSettingsChoiceRow<CellTextColorMode>(
                                  key: const Key(
                                    'tt_appearance_text_color_row',
                                  ),
                                  title: '文字颜色',
                                  segmentsKey: const Key(
                                    'tt_settings_cell_text_color',
                                  ),
                                  options: TimetableAppearancePage
                                      .cellTextColorLabels,
                                  selected: s.cellTextColor,
                                  onSelected: (v) => _update(
                                    (x) => x.copyWith(cellTextColor: v),
                                  ),
                                ),
                                _ApSliderRow(
                                  title: '不透明度',
                                  valueLabel: '$opacity%',
                                  valueKey: const Key(
                                    'tt_settings_opacity_value',
                                  ),
                                  slider: Slider(
                                    key: const Key('tt_settings_opacity'),
                                    min: TimetableAppearancePage.opacityMin
                                        .toDouble(),
                                    max: TimetableAppearancePage.opacityMax
                                        .toDouble(),
                                    divisions:
                                        (TimetableAppearancePage.opacityMax -
                                            TimetableAppearancePage
                                                .opacityMin) ~/
                                        TimetableAppearancePage.opacityStep,
                                    value: opacity.toDouble(),
                                    activeColor: colors.accent,
                                    label: '$opacity%',
                                    onChanged: (v) {
                                      final next = v.round();
                                      if (next == opacity &&
                                          _draftOpacity == next) {
                                        return;
                                      }
                                      setState(() => _draftOpacity = next);
                                    },
                                    onChangeEnd: (v) async {
                                      final next = v.round();
                                      final currentEffective =
                                          !c.settings.cellOpacityCustomized &&
                                              c
                                                      .activePalette
                                                      .defaultCellOpacity !=
                                                  null
                                          ? c.activePalette.defaultCellOpacity!
                                          : c.settings.cellOpacity;
                                      if (next != currentEffective ||
                                          !c.settings.cellOpacityCustomized) {
                                        await _update(
                                          (x) => x.copyWith(
                                            cellOpacity: next,
                                            cellOpacityCustomized: true,
                                          ),
                                        );
                                      }
                                      if (mounted && _draftOpacity == next) {
                                        setState(() => _draftOpacity = null);
                                      }
                                    },
                                  ),
                                ),
                                _ApSliderRow(
                                  title: '表头字号',
                                  valueLabel: '${headerSize.round()}',
                                  valueKey: const Key(
                                    'tt_settings_header_text_size_value',
                                  ),
                                  slider: Slider(
                                    key: const Key(
                                      'tt_settings_header_text_size',
                                    ),
                                    min: kHeaderTextSizeMin,
                                    max: kHeaderTextSizeMax,
                                    divisions:
                                        (kHeaderTextSizeMax -
                                                kHeaderTextSizeMin)
                                            .round(),
                                    value: headerSize,
                                    activeColor: colors.accent,
                                    label: '${headerSize.round()}',
                                    onChanged: (v) {
                                      final next = v.roundToDouble();
                                      if (next == headerSize &&
                                          _draftHeaderSize == next) {
                                        return;
                                      }
                                      setState(() => _draftHeaderSize = next);
                                    },
                                    onChangeEnd: (v) async {
                                      final next = v.roundToDouble();
                                      if (next != c.settings.headerTextSize) {
                                        await _update(
                                          (x) =>
                                              x.copyWith(headerTextSize: next),
                                        );
                                      }
                                      if (mounted && _draftHeaderSize == next) {
                                        setState(() => _draftHeaderSize = null);
                                      }
                                    },
                                  ),
                                ),
                                TimetableSettingsSwitchRow(
                                  key: const Key(
                                    'tt_settings_show_period_times',
                                  ),
                                  title: '节次显示时间',
                                  value: s.showPeriodTimes,
                                  onChanged: (v) => _update(
                                    (x) => x.copyWith(showPeriodTimes: v),
                                  ),
                                ),
                                _ApSliderRow(
                                  title: '格子高度',
                                  valueLabel: '${periodHeight.round()}',
                                  valueKey: const Key(
                                    'tt_settings_period_height_value',
                                  ),
                                  slider: Slider(
                                    key: const Key('tt_settings_period_height'),
                                    min: TimetableTheme.periodHeightMin,
                                    max: TimetableTheme.periodHeightMax,
                                    divisions:
                                        ((TimetableTheme.periodHeightMax -
                                                    TimetableTheme
                                                        .periodHeightMin) /
                                                2)
                                            .round(),
                                    value: periodHeight,
                                    activeColor: colors.accent,
                                    onChanged: (v) {
                                      if (v == periodHeight &&
                                          _draftPeriodHeight == v) {
                                        return;
                                      }
                                      setState(() => _draftPeriodHeight = v);
                                    },
                                    onChangeEnd: (v) async {
                                      if (v != c.settings.periodHeight) {
                                        await _update(
                                          (x) => x.copyWith(periodHeight: v),
                                        );
                                      }
                                      if (mounted && _draftPeriodHeight == v) {
                                        setState(
                                          () => _draftPeriodHeight = null,
                                        );
                                      }
                                    },
                                  ),
                                ),
                                // 与「不透明度」等行同级左对齐，勿嵌进滑杆行。
                                TimetableSettingsChoiceRow<CellFontScale>(
                                  key: const Key(
                                    'tt_appearance_font_scale_row',
                                  ),
                                  title: '格子字号',
                                  segmentsKey: const Key(
                                    'tt_settings_font_scale',
                                  ),
                                  options: const {
                                    CellFontScale.small: '小',
                                    CellFontScale.standard: '标准',
                                    CellFontScale.large: '大',
                                  },
                                  selected: s.fontScale,
                                  onSelected: (v) =>
                                      _update((x) => x.copyWith(fontScale: v)),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          );
        },
      ),
    );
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
class TimetablePalettePage extends StatelessWidget {
  const TimetablePalettePage({super.key, this.controller});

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

  @override
  Widget build(BuildContext context) {
    final c = controller ?? TimetableController.instance;
    return Scaffold(
      backgroundColor: TimetableTheme.colorsOf(context).pageBg,
      appBar: AppBar(title: const Text('配色方案')),
      body: ListenableBuilder(
        listenable: c,
        builder: (context, _) {
          final currentId = c.activePalette.id;
          final colors = TimetableTheme.colorsOf(context);
          final custom = c.customPalettes;
          return ListView(
            padding: EdgeInsets.only(
              bottom: 24 + MediaQuery.viewPaddingOf(context).bottom,
            ),
            children: [
              TimetableSettingsGroup(
                title: '内置预设',
                children: [
                  for (final preset in kBuiltinCoursePalettes)
                    TimetableSettingsRow(
                      key: Key('tt_palette_${preset.id}'),
                      title: preset.name,
                      subtitle: preset.description,
                      onTap: () => _selectPalette(context, c, preset.id),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          PaletteSwatchStrip(
                            palette: preset,
                            dark: colors.isDark,
                            maxCount: 6,
                          ),
                          const SizedBox(width: 8),
                          Icon(
                            preset.id == currentId
                                ? Icons.radio_button_checked
                                : Icons.radio_button_unchecked,
                            color: preset.id == currentId
                                ? colors.accent
                                : colors.hint,
                            size: 20,
                          ),
                        ],
                      ),
                    ),
                ],
              ),
              TimetableSettingsGroup(
                title: '自定义色卡',
                children: [
                  for (final item in custom)
                    TimetableSettingsRow(
                      key: Key('tt_palette_${item.id}'),
                      title: item.name,
                      subtitle: item.backgroundColor != null
                          ? '${item.length} 色 · 含配套背景'
                          : '${item.length} 色',
                      onTap: () => _selectPalette(context, c, item.id),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          PaletteSwatchStrip(
                            palette: item,
                            dark: colors.isDark,
                            maxCount: 5,
                          ),
                          const SizedBox(width: 4),
                          Icon(
                            item.id == currentId
                                ? Icons.radio_button_checked
                                : Icons.radio_button_unchecked,
                            color: item.id == currentId
                                ? colors.accent
                                : colors.hint,
                            size: 20,
                          ),
                          PopupMenuButton<String>(
                            icon: Icon(
                              Icons.more_vert,
                              size: 18,
                              color: colors.hint,
                            ),
                            onSelected: (action) async {
                              switch (action) {
                                case 'edit':
                                  await Navigator.of(context).push(
                                    AppPageRoute<void>(
                                      builder: (_) =>
                                          TimetablePaletteEditorPage(
                                            controller: c,
                                            initial: item,
                                          ),
                                    ),
                                  );
                                case 'copy':
                                  await copyTimetablePaletteShareCode(
                                    context,
                                    item,
                                  );
                                case 'export':
                                  await shareTimetablePaletteJson(
                                    context,
                                    item,
                                  );
                                case 'delete':
                                  await _confirmDeleteCustom(context, c, item);
                              }
                            },
                            itemBuilder: (_) => const [
                              PopupMenuItem(value: 'edit', child: Text('编辑色卡')),
                              PopupMenuItem(
                                value: 'copy',
                                child: Text('复制分享口令'),
                              ),
                              PopupMenuItem(
                                value: 'export',
                                child: Text('导出 JSON 文件'),
                              ),
                              PopupMenuItem(value: 'delete', child: Text('删除')),
                            ],
                          ),
                        ],
                      ),
                    ),
                  TimetableSettingsRow(
                    key: const Key('tt_palette_create_custom'),
                    title: '新建自定义色卡',
                    subtitle: '逐槽自选 4–24 种浅色底色，深色自动换算',
                    showChevron: true,
                    onTap: () => Navigator.of(context).push(
                      AppPageRoute<void>(
                        builder: (_) =>
                            TimetablePaletteEditorPage(controller: c),
                      ),
                    ),
                  ),
                  TimetableSettingsRow(
                    key: const Key('tt_palette_import_custom'),
                    title: '导入色卡组合',
                    subtitle: '支持口令、JSON、Coolors / ColorHunt 链接与 Hex 列表',
                    showChevron: true,
                    onTap: () => showTimetablePaletteImportDialog(context, c),
                  ),
                ],
              ),
              if (c.hasAnyUserCourseColors)
                TimetableSettingsGroup(
                  title: '单课覆盖',
                  children: [
                    TimetableSettingsRow(
                      key: const Key('tt_palette_clear_user_colors'),
                      title: '清空所有单课自定义颜色',
                      subtitle: '切换全局色卡时默认保留单课手动改色；点此可统一恢复自动配色',
                      onTap: () => _confirmClearUserColors(context, c),
                    ),
                  ],
                ),
            ],
          );
        },
      ),
    );
  }
}
