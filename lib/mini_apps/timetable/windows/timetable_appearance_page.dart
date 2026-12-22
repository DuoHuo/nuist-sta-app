part of '../timetable_appearance_page.dart';

/// Windows 课表外观页。
class WindowsTimetableAppearancePage extends _TimetableAppearancePageInput {
  const WindowsTimetableAppearancePage({super.key, super.controller});
  static const opacityMin = _TimetableAppearancePageInput.opacityMin;
  static const opacityMax = _TimetableAppearancePageInput.opacityMax;
  static const opacityStep = _TimetableAppearancePageInput.opacityStep;
  static const cellTextColorLabels =
      _TimetableAppearancePageInput.cellTextColorLabels;
  static const homeMaxLabels = _TimetableAppearancePageInput.homeMaxLabels;

  @override
  State<WindowsTimetableAppearancePage> createState() =>
      _WindowsTimetableAppearancePageViewState();
}

class _WindowsTimetableAppearancePageViewState
    extends _TimetableAppearancePageState<WindowsTimetableAppearancePage> {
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
            _TimetableAppearancePageInput.opacityMin,
            _TimetableAppearancePageInput.opacityMax,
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
                final sideBySide =
                    constraints.maxWidth >= 1100 && textScale <= 1.3;
                final previewHeight = sideBySide
                    ? constraints.maxHeight
                    : math.min(
                        MediaQuery.sizeOf(context).height * 0.38,
                        constraints.maxHeight * 0.45,
                      );
                final collapsible =
                    !sideBySide &&
                    (previewHeight < 160 ||
                        constraints.maxHeight < 560 ||
                        textScale >= 1.5);
                final expanded = !collapsible || _previewExpanded;
                return Flex(
                  direction: sideBySide ? Axis.horizontal : Axis.vertical,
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
                        width: sideBySide ? constraints.maxWidth * 0.55 : null,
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
                                          WindowsTimetablePalettePage(
                                            controller: c,
                                          ),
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
                                    min: _TimetableAppearancePageInput
                                        .opacityMin
                                        .toDouble(),
                                    max: _TimetableAppearancePageInput
                                        .opacityMax
                                        .toDouble(),
                                    divisions:
                                        (_TimetableAppearancePageInput
                                                .opacityMax -
                                            TimetableAppearancePage
                                                .opacityMin) ~/
                                        _TimetableAppearancePageInput
                                            .opacityStep,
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

/// Windows 课表配色页。
class WindowsTimetablePalettePage extends _TimetablePalettePageInput {
  const WindowsTimetablePalettePage({super.key, super.controller});

  @override
  Widget build(BuildContext context) {
    final c = controller ?? TimetableController.instance;
    return WindowsDetail.reading(
      context,
      Scaffold(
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
                                            WindowsTimetablePaletteEditorPage(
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
                                    await _confirmDeleteCustom(
                                      context,
                                      c,
                                      item,
                                    );
                                }
                              },
                              itemBuilder: (_) => const [
                                PopupMenuItem(
                                  value: 'edit',
                                  child: Text('编辑色卡'),
                                ),
                                PopupMenuItem(
                                  value: 'copy',
                                  child: Text('复制分享口令'),
                                ),
                                PopupMenuItem(
                                  value: 'export',
                                  child: Text('导出 JSON 文件'),
                                ),
                                PopupMenuItem(
                                  value: 'delete',
                                  child: Text('删除'),
                                ),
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
                              WindowsTimetablePaletteEditorPage(controller: c),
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
      ),
    );
  }
}
