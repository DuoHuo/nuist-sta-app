part of '../timetable_entry_edit_page.dart';

/// Windows 编辑课程页。
class WindowsTimetableCourseEditPage extends _TimetableCourseEditPageInput {
  const WindowsTimetableCourseEditPage({
    super.key,
    required super.controller,
    required super.course,
    super.initialSlot,
    super.cell,
    super.autofocusNote,
    super.openSlotIndex,
  });

  @override
  State<WindowsTimetableCourseEditPage> createState() =>
      _WindowsTimetableCourseEditPageViewState();
}

class _WindowsTimetableCourseEditPageViewState
    extends _TimetableCourseEditPageState<WindowsTimetableCourseEditPage> {
  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    final distinctTeachers = _group.distinctTeachers;
    final mixedTeachersHint = !_teacherEdited && distinctTeachers.length > 1
        ? '各时段任课教师不同：${distinctTeachers.join('、')}（留空各自保留）'
        : null;
    final swatch = _userArgb == null
        ? TimetableTheme.resolveCoursePair(
            widget.controller.colorIndexOf(_group.primary),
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
              key: const Key('course_form_close'),
              icon: const Icon(Icons.close),
              tooltip: '关闭',
              onPressed: _saving ? null : _requestClose,
            ),
            title: const Text('编辑课程'),
            actions: [
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: TextButton(
                  key: const Key('course_form_save'),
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
                        fieldKey: const Key('course_form_name'),
                        label: '课程名称',
                        controller: _name,
                        focusNode: _nameFocus,
                        nextFocus: _teacherFocus,
                        enabled: !_saving,
                        hint: '请填写课程名称',
                        autovalidateMode: _triedSave
                            ? AutovalidateMode.onUserInteraction
                            : AutovalidateMode.disabled,
                        validator: (v) =>
                            v == null || v.trim().isEmpty ? '请填写课程名称' : null,
                      ),
                      if (_group.code.isNotEmpty)
                        TimetableFormReadonlyRow(
                          label: '课程号',
                          value: _group.code,
                        ),
                      TimetableFormTextField(
                        fieldKey: const Key('course_form_teacher'),
                        label: '任课教师',
                        controller: _teacher,
                        focusNode: _teacherFocus,
                        nextFocus: _noteFocus,
                        enabled: !_saving,
                        hint: distinctTeachers.length > 1 ? '留空保留各时段原教师' : '选填',
                        helperText: mixedTeachersHint,
                      ),
                      TimetableFormTapRow(
                        key: const Key('course_form_color'),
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
                        fieldKey: const Key('course_form_note'),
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
                    slotKeyPrefix: 'course_edit_slot_',
                    addButtonKey: const Key('course_edit_add_slot'),
                    currentIndex:
                        (widget.cell != null || widget.initialSlot != null)
                        ? _currentDraftIndex
                        : null,
                    onTapSlot: _saving ? null : _editSlot,
                    onDeleteSlot: _slots.length > 1 && !_saving
                        ? (i) => setState(() {
                            _slots = [..._slots]..removeAt(i);
                            if (_currentDraftIndex >= _slots.length) {
                              _currentDraftIndex = _slots.length - 1;
                            }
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

/// Windows 编辑日程页。
class WindowsTimetableScheduleEditPage extends _TimetableScheduleEditPageInput {
  const WindowsTimetableScheduleEditPage({
    super.key,
    required super.controller,
    required super.initial,
  });

  @override
  State<WindowsTimetableScheduleEditPage> createState() =>
      _WindowsTimetableScheduleEditPageViewState();
}

class _WindowsTimetableScheduleEditPageViewState
    extends _TimetableScheduleEditPageState<WindowsTimetableScheduleEditPage> {
  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    final w = widget.controller.actualWeek(_date);
    final dateValue = w != null && w >= 1 && w <= widget.controller.maxWeeks
        ? '${scheduleDateText(_date)} · 第 $w 周'
        : scheduleDateText(_date);

    return WindowsDetail.reading(
      context,
      PopScope<Object?>(
        canPop: _allowPop || (!_dirty && !_saving),
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _requestClose();
        },
        child: Scaffold(
          backgroundColor: colors.pageBg,
          appBar: AppBar(
            backgroundColor: colors.pageBg,
            foregroundColor: colors.titleText,
            elevation: 0,
            scrolledUnderElevation: 0,
            leading: IconButton(
              key: const Key('schedule_form_close'),
              icon: const Icon(Icons.close),
              tooltip: '关闭',
              onPressed: _saving ? null : _requestClose,
            ),
            title: Text(_kind == ScheduleKind.exam ? '编辑考试' : '编辑日程'),
            actions: [
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: TextButton(
                  key: const Key('schedule_form_save'),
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
                  if (!_isJwxt) ...[
                    TimetableKindSwitch(
                      kind: _kind,
                      onChanged: (value) => setState(() => _kind = value),
                    ),
                    const SizedBox(height: 12),
                  ],
                  TimetableFormSectionCard(
                    children: [
                      TimetableFormTextField(
                        fieldKey: const Key('schedule_form_title'),
                        label: _kind == ScheduleKind.exam ? '考试名称' : '日程名称',
                        controller: _title,
                        focusNode: _titleFocus,
                        nextFocus: _locationFocus,
                        enabled: !_saving,
                        hint: _kind == ScheduleKind.exam
                            ? '请填写考试名称'
                            : '请填写日程名称',
                        autovalidateMode: _triedSave
                            ? AutovalidateMode.onUserInteraction
                            : AutovalidateMode.disabled,
                        validator: (v) =>
                            v == null || v.trim().isEmpty ? '请填写名称' : null,
                      ),
                      TimetableFormTapRow(
                        key: const Key('schedule_form_date'),
                        label: '日期',
                        value: dateValue,
                        onTap: _saving ? null : _pickDate,
                      ),
                      if (isOutsideTermWeeks(widget.controller, _date))
                        Padding(
                          padding: const EdgeInsets.only(top: 6, bottom: 2),
                          child: Text(
                            kOutsideTermHint,
                            key: const Key('schedule_form_outside_term_hint'),
                            style: TextStyle(color: colors.hint, fontSize: 12),
                          ),
                        ),
                      TimetableFormTapRow(
                        key: const Key('schedule_form_start'),
                        label: '开始时间',
                        value: _start.format(),
                        onTap: _saving ? null : () => _pickTime(start: true),
                      ),
                      TimetableFormTapRow(
                        key: const Key('schedule_form_end'),
                        label: '结束时间',
                        value: _end.format(),
                        valueColor: _timeValid ? null : colors.danger,
                        onTap: _saving ? null : () => _pickTime(start: false),
                      ),
                      if (!_timeValid)
                        Padding(
                          padding: const EdgeInsets.only(top: 6, bottom: 2),
                          child: Text(
                            '结束时间需晚于开始时间',
                            key: const Key('schedule_form_time_error'),
                            style: TextStyle(
                              color: colors.danger,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      TimetableFormTextField(
                        fieldKey: const Key('schedule_form_location'),
                        label: _kind == ScheduleKind.exam ? '考场地点' : '地点',
                        controller: _location,
                        focusNode: _locationFocus,
                        nextFocus: _noteFocus,
                        enabled: !_saving,
                        hint: '选填',
                      ),
                      TimetableFormTextField(
                        fieldKey: const Key('schedule_form_note'),
                        label: '备注',
                        controller: _note,
                        focusNode: _noteFocus,
                        nextFocus: _kind == ScheduleKind.exam && !_isJwxt
                            ? _codeFocus
                            : null,
                        enabled: !_saving,
                        hint: _kind == ScheduleKind.exam
                            ? '选填，如座位号、准考证要求…'
                            : '选填',
                        minLines: 1,
                        maxLines: 4,
                        textInputAction: _kind == ScheduleKind.exam && !_isJwxt
                            ? TextInputAction.next
                            : TextInputAction.done,
                        divider: _kind == ScheduleKind.exam,
                      ),
                      if (_kind == ScheduleKind.exam)
                        _isJwxt
                            ? TimetableFormReadonlyRow(
                                label: '课程号',
                                value: _courseCode.text.trim().isEmpty
                                    ? '未填写'
                                    : _courseCode.text.trim(),
                                hint: '来自教务，不可修改',
                                divider: false,
                              )
                            : TimetableFormTextField(
                                fieldKey: const Key(
                                  'schedule_form_course_code',
                                ),
                                label: '课程号',
                                controller: _courseCode,
                                focusNode: _codeFocus,
                                enabled: !_saving,
                                hint: '选填',
                                textInputAction: TextInputAction.done,
                                divider: false,
                              ),
                    ],
                  ),
                  const SizedBox(height: 24),
                  OutlinedButton.icon(
                    key: const Key('schedule_form_delete'),
                    onPressed: _saving ? null : _delete,
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('删除'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: colors.danger,
                      side: BorderSide(
                        color: colors.danger.withValues(alpha: 0.4),
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      minimumSize: const Size(0, 48),
                    ),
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
