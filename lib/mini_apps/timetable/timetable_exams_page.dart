import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../core/app_snack_bar.dart';
import '../../core/layout/windows_detail.dart';
import '../../core/navigation/app_navigation.dart';
import '../../core/ui/miuix_dialog.dart';
import 'timetable_change_alert.dart';
import 'timetable_controller.dart';
import 'timetable_entry_add_pages.dart';
import 'timetable_exam_detail_sheet.dart';
import 'timetable_exam_list_card.dart';
import 'timetable_exam_parser.dart';
import 'timetable_exam_summary.dart';
import 'timetable_persistence_feedback.dart';
import 'timetable_schedule_event.dart';
import 'timetable_schedule_event_layout.dart';
import 'timetable_theme.dart';

export 'timetable_exam_detail_sheet.dart'
    show ExamDetailSheet, showExamDetailSheet;

part 'mobile/timetable_exams_page.dart';
part 'windows/timetable_exams_page.dart';

abstract class _TimetableExamsPageInput extends StatefulWidget {
  const _TimetableExamsPageInput({super.key, this.now});

  /// 测试用：替换「现在」；为空时取当前时间。
  @visibleForTesting
  final DateTime Function()? now;
}

enum _ExamSheetKind { none, detail, unscheduled }

abstract class _TimetableExamsPageState<T extends _TimetableExamsPageInput>
    extends State<T>
    with ExamTimeRefresh<T> {
  final _controller = TimetableController.instance;

  @override
  TimetableController get examController => _controller;

  @override
  DateTime examNow() => widget.now?.call() ?? _controller.now;
  late final TimetableChangeAlertCoordinator _changeAlertCoordinator;

  bool _pastExpanded = false;
  bool _unscheduledExpanded = false;

  /// 当前要显示的抽屉；同一时刻最多一个。
  _ExamSheetKind _sheetKind = _ExamSheetKind.none;

  /// 各抽屉的内容数据，在该抽屉退场动画结束后才清空，避免退场途中内容变空。
  String? _detailEventId;
  UnscheduledExamCourse? _unscheduledCourse;

  bool get _hasActiveOverlay => _sheetKind != _ExamSheetKind.none;

  @override
  void initState() {
    super.initState();
    _changeAlertCoordinator = TimetableChangeAlertCoordinator(
      resolveContext: () => mounted ? context : null,
      resolveController: () => _controller,
    );
    unawaited(_bootstrap());
  }

  Future<void> _bootstrap() async {
    await _controller.ensureLocalReady();
    if (!mounted) return;
    _changeAlertCoordinator.schedule();
    await _controller.autoSyncIfNeeded();
    if (!mounted) return;
    _changeAlertCoordinator.schedule();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _changeAlertCoordinator.attach(
      controller: _controller,
      navigation: AppNavigationScope.readOf(context)?.navigation,
      route: ModalRoute.of(context),
    );
    if (AppNavigation.isVisibleOf(context) &&
        (ModalRoute.isCurrentOf(context) ?? true)) {
      _changeAlertCoordinator.schedule();
    }
  }

  @override
  void dispose() {
    _changeAlertCoordinator.dispose();
    super.dispose();
  }

  DateTime _today() => examNow();

  void _closeOverlays() {
    FocusManager.instance.primaryFocus?.unfocus();
    if (!_hasActiveOverlay) return;
    setState(() => _sheetKind = _ExamSheetKind.none);
  }

  void _openTimetable(ScheduleEvent event) {
    if (!mounted) return;
    AppNavigation.push(context, '/apps/timetable', extra: event);
  }

  Future<void> _addManualExam() async {
    _closeOverlays();
    await showAddExamPage(
      context,
      controller: _controller,
      initialDate: _today(),
    );
  }

  void _openExamSettings() {
    AppNavigation.push(context, '/apps/exam-schedule/settings');
  }

  void _openExamDetail(ScheduleEvent event) {
    setState(() {
      _detailEventId = event.id;
      _sheetKind = _ExamSheetKind.detail;
    });
  }

  void _tapExamRow(ScheduleEvent event) {
    _closeOverlays();
    _openTimetable(event);
  }

  void _openUnscheduledActions(UnscheduledExamCourse course) {
    setState(() {
      _unscheduledCourse = course;
      _sheetKind = _ExamSheetKind.unscheduled;
    });
  }

  Future<void> _scheduleUnscheduledCourse(UnscheduledExamCourse course) async {
    _closeOverlays();
    await showAddExamPage(
      context,
      controller: _controller,
      initialDate: _today(),
      pageTitle: '填写考试安排',
      initialTitle: course.courseName,
      initialCourseCode: course.courseCode,
    );
  }

  Future<void> _markUnscheduledDone(UnscheduledExamCourse course) async {
    _closeOverlays();
    final ok = await withTimetablePersistenceFeedback<bool>(context, () async {
      await _controller.markUnscheduledExamDone(course.courseCode);
      return true;
    });
    if (!mounted || ok != true) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      AppSnackBar(
        tone: AppSnackBarTone.success,
        behavior: SnackBarBehavior.floating,
        content: const Text('已移到「已结束」'),
      ),
    );
  }

  Future<void> _openMarkedDoneActions(UnscheduledExamCourse course) async {
    _closeOverlays();
    final confirmed = await showMiuixConfirmDialog(
      context,
      title: course.courseName,
      message: '你已把这门课标为考完。如果其实还没考，可以移回「考试时间待定」。',
      confirmLabel: '移回待定',
      contentKey: const Key('marked_done_course_sheet'),
      confirmKey: const Key('marked_done_action_unmark'),
    );
    if (!mounted || !confirmed) return;
    await _unmarkMarkedDoneCourse(course);
  }

  Future<void> _unmarkMarkedDoneCourse(UnscheduledExamCourse course) async {
    final ok = await withTimetablePersistenceFeedback<bool>(context, () async {
      await _controller.unmarkUnscheduledExamDone(course.courseCode);
      return true;
    });
    if (!mounted || ok != true) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      AppSnackBar(
        tone: AppSnackBarTone.success,
        behavior: SnackBarBehavior.floating,
        content: const Text('已移回「考试时间待定」'),
      ),
    );
  }

  Widget _buildDetailContent() {
    final id = _detailEventId;
    if (id == null) return const SizedBox.shrink();
    return ExamDetailSheet(
      key: ValueKey(id),
      eventId: id,
      controller: _controller,
      onClose: _closeOverlays,
    );
  }

  Widget _buildUnscheduledContent() {
    final course = _unscheduledCourse;
    if (course == null) return const SizedBox.shrink();
    return _UnscheduledCourseSheet(
      course: course,
      onSchedule: () => _scheduleUnscheduledCourse(course),
      onMarkDone: () => _markUnscheduledDone(course),
    );
  }

  /// 构建一个抽屉实例。[onDismissFinished] 只在该抽屉退场结束且没有被重新打开时
  /// 调用，用来清空它的内容数据。
  Widget _buildSheet({
    required _ExamSheetKind kind,
    required MiuixThemeData miuixTheme,
    required VoidCallback onDismissFinished,
    required Widget child,
    String? title,
  }) {
    final show = _sheetKind == kind;
    return MiuixOverlayBottomSheet(
      show: show,
      allowDismiss: show,
      sheetMaxWidth: 560,
      // 抽屉默认底色 background 与 MiuixCard 默认底色 surfaceContainer 同值，
      // 卡片会和抽屉融成一片、只剩大块留白；改用 surface 作底，让分组卡片可辨。
      backgroundColor: miuixTheme.colors.surface,
      title: title,
      onDismissRequest: _closeOverlays,
      onDismissFinished: () {
        if (!mounted || _sheetKind == kind) return;
        setState(onDismissFinished);
      },
      insideMargin: const Size(16, 0),
      content: Material(
        type: MaterialType.transparency,
        // Miuix 抽屉只避让键盘、不避让导航栏。底距取导航栏高度与 12 的较大值
        // （不叠加），内容组件自身不再留底距。
        child: SafeArea(
          top: false,
          minimum: const EdgeInsets.only(bottom: 12),
          child: child,
        ),
      ),
    );
  }
}

/// 已结束的考试（已到结束时刻），按日期倒序（最近的在前），不受课表显示开关影响。
/// 与 [upcomingExams] 共用同一套合并去重规则。
List<ScheduleEvent> pastExams(
  TimetableController controller, {
  required DateTime today,
}) => controller.pastExamsOn(today);

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 6),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w400,
          height: 1.15,
          color: colors.hint,
        ),
      ),
    );
  }
}

class _CollapsibleSectionHeader extends StatelessWidget {
  const _CollapsibleSectionHeader({
    required this.toggleKey,
    required this.text,
    required this.expanded,
    required this.onTap,
  });

  final Key toggleKey;
  final String text;
  final bool expanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    return InkWell(
      key: toggleKey,
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        child: Row(
          children: [
            Expanded(
              child: Text(
                text,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w400,
                  height: 1.15,
                  color: colors.hint,
                ),
              ),
            ),
            Icon(
              expanded ? Icons.expand_less : Icons.expand_more,
              size: 16,
              color: colors.hint,
            ),
          ],
        ),
      ),
    );
  }
}

/// 折叠分组展开后的统一白底圆角容器，项间用细分割线隔开。
class _GroupedSurfaceCard extends StatelessWidget {
  const _GroupedSurfaceCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    return Material(
      color: colors.surface,
      borderRadius: BorderRadius.circular(TimetableTheme.cardRadius),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0)
              Divider(
                height: 1,
                thickness: 1,
                indent: 14,
                endIndent: 14,
                color: colors.divider.withValues(alpha: 0.6),
              ),
            children[i],
          ],
        ],
      ),
    );
  }
}

class _PastExamRow extends StatelessWidget {
  const _PastExamRow({
    required this.controller,
    required this.event,
    required this.onTap,
    required this.onLongPress,
  });

  final TimetableController controller;
  final ScheduleEvent event;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    final meta = controller.examDisplayMetaOf(event);
    final locationOverridden = controller.isJwxtExamLocationOverridden(event);
    final settings = controller.settingsForEditing;
    final seatLabel = settings.showExamSeat
        ? formatExamSeatLabel(meta?.seatNumber ?? '')
        : '';
    final loc = fullExamLocationString(
      event,
      meta: examMetaForExamList(meta, settings),
      locationOverridden: locationOverridden,
    );
    final subParts = <String>[
      '${examDateLineForExamList(controller, event)} ${scheduleTimeText(event)}',
      if (loc.isNotEmpty) loc,
      if (seatLabel.isNotEmpty) seatLabel,
    ];

    return InkWell(
      key: Key('exams_page_row_${event.id}'),
      onTap: onTap,
      onLongPress: onLongPress,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    event.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      height: 1.18,
                      color: colors.labelText,
                    ),
                  ),
                  const SizedBox(height: 1.5),
                  Text(
                    subParts.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w300,
                      height: 1.15,
                      color: colors.hint,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '已结束',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w300,
                height: 1.15,
                color: colors.hint,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MarkedDoneCourseRow extends StatelessWidget {
  const _MarkedDoneCourseRow({required this.course, required this.onTap});

  final UnscheduledExamCourse course;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    return InkWell(
      key: Key('exams_page_marked_done_${course.courseCode}'),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    course.courseName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      height: 1.18,
                      color: colors.labelText,
                    ),
                  ),
                  if (course.teacher.isNotEmpty) ...[
                    const SizedBox(height: 1.5),
                    Text(
                      course.teacher,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w300,
                        height: 1.15,
                        color: colors.hint,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '已结束',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w300,
                height: 1.15,
                color: colors.hint,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _UnscheduledCourseRow extends StatelessWidget {
  const _UnscheduledCourseRow({required this.course, required this.onTap});

  final UnscheduledExamCourse course;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    return InkWell(
      key: Key('exams_page_unscheduled_${course.courseCode}'),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    course.courseName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      height: 1.18,
                      color: colors.titleText,
                    ),
                  ),
                  if (course.teacher.isNotEmpty) ...[
                    const SizedBox(height: 1.5),
                    Text(
                      course.teacher,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w300,
                        height: 1.15,
                        color: colors.hint,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(Icons.chevron_right, size: 17, color: colors.chevron),
          ],
        ),
      ),
    );
  }
}

/// 「考试时间待定」课程的抽屉内容。课程名由抽屉原生标题行展示，这里只放任课老师和两个操作。
class _UnscheduledCourseSheet extends StatelessWidget {
  const _UnscheduledCourseSheet({
    required this.course,
    required this.onSchedule,
    required this.onMarkDone,
  });

  final UnscheduledExamCourse course;
  final VoidCallback onSchedule;
  final VoidCallback onMarkDone;

  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    return Column(
      key: const Key('unscheduled_course_sheet'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          course.teacher.isEmpty
              ? '教务还没安排这门课的考试时间'
              : '${course.teacher} · 教务还没安排考试时间',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: colors.hint),
        ),
        const SizedBox(height: 14),
        _SheetActionRow(
          rowKey: const Key('unscheduled_action_schedule'),
          icon: Icons.event_available_outlined,
          iconColor: colors.accent,
          text: '我知道考试时间，自己填写',
          textColor: colors.titleText,
          onTap: onSchedule,
        ),
        const SizedBox(height: 10),
        _SheetActionRow(
          rowKey: const Key('unscheduled_action_mark_done'),
          icon: Icons.check_circle_outline_rounded,
          iconColor: colors.labelText,
          text: '这门课已经考完了',
          textColor: colors.titleText,
          onTap: onMarkDone,
        ),
      ],
    );
  }
}

class _SheetActionRow extends StatelessWidget {
  const _SheetActionRow({
    required this.rowKey,
    required this.icon,
    required this.iconColor,
    required this.text,
    required this.textColor,
    required this.onTap,
  });

  final Key rowKey;
  final IconData icon;
  final Color iconColor;
  final String text;
  final Color textColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    return MiuixCard(
      key: rowKey,
      cornerRadius: 16,
      insideMargin: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      onPressed: onTap,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(icon, size: 18, color: iconColor),
          const SizedBox(width: 12),
          Expanded(
            child: Text(text, style: TextStyle(fontSize: 14, color: textColor)),
          ),
          Icon(Icons.chevron_right, size: 18, color: colors.chevron),
        ],
      ),
    );
  }
}
