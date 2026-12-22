part of '../timetable_entry_add_pages.dart';

/// Windows 添加课程页。
class WindowsTimetableAddCoursePage extends _TimetableAddCoursePageInput {
  const WindowsTimetableAddCoursePage({super.key, required super.controller});

  @override
  State<WindowsTimetableAddCoursePage> createState() =>
      _WindowsTimetableAddCoursePageViewState();
}

class _WindowsTimetableAddCoursePageViewState
    extends _TimetableAddCoursePageState<WindowsTimetableAddCoursePage> {
  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    final previewName = _name.text.trim();
    final matchedExisting = findExistingCourseByName(
      widget.controller.courses,
      previewName,
    );
    final swatch = _userArgb == null
        ? TimetableTheme.resolveCoursePair(
            courseColorIndexForName(previewName.isEmpty ? '课程' : previewName),
            widget.controller.activePalette,
            dark: colors.isDark,
          ).bg
        : TimetableTheme.userCoursePair(
            Color(_userArgb!),
            dark: colors.isDark,
          ).bg;

    return WindowsDetail.reading(
      context,
      PopScope<Object?>(
        canPop: _allowPop || (!_dirty && !_saving && !_pickingColor),
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _requestClose();
        },
        child: Scaffold(
          backgroundColor: colors.pageBg,
          resizeToAvoidBottomInset: !_pickingColor,
          appBar: AppBar(
            backgroundColor: colors.pageBg,
            foregroundColor: colors.titleText,
            elevation: 0,
            scrolledUnderElevation: 0,
            leading: IconButton(
              key: const Key('add_course_close'),
              icon: const Icon(Icons.close),
              tooltip: '关闭',
              onPressed: _saving ? null : _requestClose,
            ),
            title: const Text('添加课程'),
            actions: [
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: TextButton(
                  key: const Key('add_course_save'),
                  onPressed: _saving ? null : _save,
                  child: const Text(
                    '保存',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ],
          ),
          body: SafeArea(
            top: false,
            // 内容画到导航栏下方，列表末尾留白里补上导航栏高度。
            bottom: false,
            child: Form(
              key: _formKey,
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  16,
                  8,
                  16,
                  28 + MediaQuery.paddingOf(context).bottom,
                ),
                children: [
                  TimetableFormSectionCard(
                    children: [
                      TimetableFormTextField(
                        fieldKey: const Key('add_course_name'),
                        label: '课程名称',
                        controller: _name,
                        focusNode: _nameFocus,
                        nextFocus: _teacherFocus,
                        enabled: !_saving,
                        hint: '例如：高等数学',
                        autovalidateMode: _triedSave
                            ? AutovalidateMode.onUserInteraction
                            : AutovalidateMode.disabled,
                        validator: (v) =>
                            v == null || v.trim().isEmpty ? '请填写课程名称' : null,
                      ),
                      if (matchedExisting != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 6, bottom: 6),
                          child: Text(
                            '课表中已有「${matchedExisting.name}」，保存后将合并其上课安排',
                            key: const Key('add_course_merge_hint'),
                            style: TextStyle(
                              color: colors.accent,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      TimetableFormTextField(
                        fieldKey: const Key('add_course_teacher'),
                        label: '任课教师',
                        controller: _teacher,
                        focusNode: _teacherFocus,
                        nextFocus: _noteFocus,
                        enabled: !_saving,
                        hint: '选填',
                      ),
                      TimetableFormTapRow(
                        key: const Key('add_course_color'),
                        label: '课程颜色',
                        value: _userArgb == null ? '自动配色' : '自选颜色',
                        leading: Container(
                          width: 20,
                          height: 20,
                          decoration: BoxDecoration(
                            color: swatch,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: colors.divider.withValues(alpha: 0.7),
                            ),
                          ),
                        ),
                        onTap: _saving ? null : _pickColor,
                      ),
                      TimetableFormTextField(
                        fieldKey: const Key('add_course_note'),
                        label: '备注',
                        controller: _globalNote,
                        focusNode: _noteFocus,
                        enabled: !_saving,
                        hint: '选填，如考核方式、教材、网盘链接…',
                        minLines: 1,
                        maxLines: 3,
                        textInputAction: TextInputAction.done,
                        divider: false,
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Row(
                      children: [
                        Text(
                          '上课安排',
                          style: TextStyle(
                            color: colors.titleText,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '${_slots.length} 个时段',
                          style: TextStyle(color: colors.hint, fontSize: 13),
                        ),
                        const Spacer(),
                        Text(
                          '点卡片编辑详情',
                          style: TextStyle(color: colors.hint, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 10),
                  CourseSlotHorizontalStrip(
                    slots: _slots,
                    periods: widget.controller.periods,
                    slotKeyPrefix: 'add_course_slot_',
                    addButtonKey: const Key('add_course_add_slot'),
                    onTapSlot: _saving ? null : _editSlot,
                    onDeleteSlot: _slots.length > 1 && !_saving
                        ? (i) => setState(() {
                            _slots = [..._slots]..removeAt(i);
                          })
                        : null,
                    onAddSlot: _saving ? null : _addSlot,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Windows 添加考试页。
class WindowsTimetableAddExamPage extends _TimetableAddExamPageInput {
  const WindowsTimetableAddExamPage({
    super.key,
    required super.controller,
    super.initialDate,
    super.pageTitle,
    super.initialTitle,
    super.initialCourseCode,
  });

  @override
  Widget build(BuildContext context) => WindowsDetail.reading(
    context,
    _StandaloneEventAddScaffold(
      controller: controller,
      kind: ScheduleKind.exam,
      pageTitle: pageTitle ?? '添加考试',
      nameLabel: '考试名称',
      nameHint: '例如：高等数学期末考试',
      locationLabel: '考场地点',
      locationHint: '例如：明德楼 S301',
      noteHint: '选填，如座位号、准考证要求…',
      showCourseCode: true,
      showCourseQuickPick: (initialTitle ?? '').trim().isEmpty,
      initialDate: initialDate,
      initialTitle: initialTitle,
      initialCourseCode: initialCourseCode,
    ),
  );
}

/// Windows 添加日程页。
class WindowsTimetableAddSchedulePage extends _TimetableAddSchedulePageInput {
  const WindowsTimetableAddSchedulePage({
    super.key,
    required super.controller,
    super.initialDate,
  });

  @override
  Widget build(BuildContext context) => WindowsDetail.reading(
    context,
    _StandaloneEventAddScaffold(
      controller: controller,
      kind: ScheduleKind.other,
      pageTitle: '添加日程',
      nameLabel: '日程名称',
      nameHint: '例如：班会、讲座',
      locationLabel: '地点',
      locationHint: '选填',
      noteHint: '选填',
      showCourseCode: false,
      initialDate: initialDate,
    ),
  );
}
