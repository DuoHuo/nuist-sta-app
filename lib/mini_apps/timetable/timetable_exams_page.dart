import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../core/app_snack_bar.dart';
import '../../core/navigation/app_navigation.dart';
import '../../core/ui/miuix_dialog.dart';
import 'timetable_change_alert.dart';
import 'timetable_controller.dart';
import 'timetable_entry_add_pages.dart';
import 'timetable_exam_detail_sheet.dart';
import 'timetable_exam_parser.dart';
import 'timetable_exams_card.dart';
import 'timetable_persistence_feedback.dart';
import 'timetable_schedule_event.dart';
import 'timetable_schedule_event_layout.dart';
import 'timetable_theme.dart';

export 'timetable_exam_detail_sheet.dart'
    show ExamDetailSheet, showExamDetailSheet;

/// 「考试安排」全屏页（exam-schedule 小程序的 entry）。
///
/// 布局自上而下分为：
/// 1. 「即将到来」：扁平三行等高卡片（无左侧色条、无嵌套底色框、无「考试」胶囊）；
/// 2. 「已结束」：默认折叠，内含已过期的考试及用户本地标注为「已考试」的未排考务课程；
/// 3. 「考试时间待定」：默认折叠，展示教务 `cxyxkwapkwdkc.do` 中尚未安排考务的课程，点击可自己填写考试安排或标为已考完。
class TimetableExamsPage extends StatefulWidget {
  const TimetableExamsPage({super.key, this.now});

  /// 测试用：替换「现在」；为空时取当前时间。
  @visibleForTesting
  final DateTime Function()? now;

  @override
  State<TimetableExamsPage> createState() => _TimetableExamsPageState();
}

enum _ExamSheetKind { none, detail, unscheduled }

class _TimetableExamsPageState extends State<TimetableExamsPage>
    with ExamTimeRefresh<TimetableExamsPage> {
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

  @override
  Widget build(BuildContext context) {
    if (AppNavigation.isVisibleOf(context) &&
        (ModalRoute.isCurrentOf(context) ?? true)) {
      _changeAlertCoordinator.schedule();
    }
    final colors = TimetableTheme.colorsOf(context);
    final miuixTheme = MiuixThemeData.of(Theme.of(context).brightness);
    return MiuixTheme(
      data: miuixTheme,
      child: MiuixPopupScope(
        establishRoot: true,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Scaffold(
              resizeToAvoidBottomInset: false,
              backgroundColor: colors.pageBg,
              appBar: AppBar(
                backgroundColor: colors.pageBg,
                foregroundColor: colors.titleText,
                elevation: 0,
                scrolledUnderElevation: 0,
                title: const Text('考试安排'),
                actions: [
                  IconButton(
                    key: const Key('exams_page_add_button'),
                    icon: const Icon(Icons.add),
                    tooltip: '添加考试',
                    onPressed: _addManualExam,
                  ),
                ],
              ),
              body: ListenableBuilder(
                listenable: _controller,
                builder: (context, _) {
                  final now = _today();
                  final upcoming = upcomingExams(_controller, today: now);
                  final past = pastExams(_controller, today: now);
                  final markedDone = _controller.markedDoneUnscheduledExams;
                  final unscheduled = _controller.unscheduledExamCourses;
                  final pastTotal = past.length + markedDone.length;

                  if (upcoming.isEmpty &&
                      pastTotal == 0 &&
                      unscheduled.isEmpty) {
                    return Center(
                      child: Text(
                        _controller.portalBound ? '本学期暂无考试安排' : '登录教务后自动显示考试安排',
                        style: TimetableTheme.bodyStyle(color: colors.hint),
                      ),
                    );
                  }

                  return CustomScrollView(
                    slivers: [
                      const SliverPadding(padding: EdgeInsets.only(top: 8)),
                      if (upcoming.isNotEmpty) ...[
                        SliverPadding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          sliver: SliverToBoxAdapter(
                            child: _SectionHeader(
                              text: '即将到来（${upcoming.length}）',
                            ),
                          ),
                        ),
                        SliverPadding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          sliver: SliverList.builder(
                            itemCount: upcoming.length,
                            itemBuilder: (context, index) {
                              final e = upcoming[index];
                              return _UpcomingExamCard(
                                controller: _controller,
                                event: e,
                                today: now,
                                onTap: () => _tapExamRow(e),
                                onLongPress: () => _openExamDetail(e),
                              );
                            },
                          ),
                        ),
                      ],
                      if (pastTotal > 0) ...[
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(
                            16,
                            upcoming.isNotEmpty ? 8 : 0,
                            16,
                            0,
                          ),
                          sliver: SliverToBoxAdapter(
                            child: _CollapsibleSectionHeader(
                              toggleKey: const Key('exams_page_past_toggle'),
                              text: '已结束（$pastTotal）',
                              expanded: _pastExpanded,
                              onTap: () => setState(
                                () => _pastExpanded = !_pastExpanded,
                              ),
                            ),
                          ),
                        ),
                        if (_pastExpanded)
                          SliverPadding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            sliver: SliverToBoxAdapter(
                              child: _GroupedSurfaceCard(
                                children: [
                                  for (final e in past)
                                    _PastExamRow(
                                      controller: _controller,
                                      event: e,
                                      onTap: () => _tapExamRow(e),
                                      onLongPress: () => _openExamDetail(e),
                                    ),
                                  for (final c in markedDone)
                                    _MarkedDoneCourseRow(
                                      course: c,
                                      onTap: () => _openMarkedDoneActions(c),
                                    ),
                                ],
                              ),
                            ),
                          ),
                      ],
                      if (unscheduled.isNotEmpty) ...[
                        SliverPadding(
                          padding: EdgeInsets.fromLTRB(
                            16,
                            upcoming.isNotEmpty || pastTotal > 0 ? 8 : 0,
                            16,
                            0,
                          ),
                          sliver: SliverToBoxAdapter(
                            child: _CollapsibleSectionHeader(
                              toggleKey: const Key(
                                'exams_page_unscheduled_toggle',
                              ),
                              text: '考试时间待定（${unscheduled.length}）',
                              expanded: _unscheduledExpanded,
                              onTap: () => setState(
                                () => _unscheduledExpanded =
                                    !_unscheduledExpanded,
                              ),
                            ),
                          ),
                        ),
                        if (_unscheduledExpanded)
                          SliverPadding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            sliver: SliverToBoxAdapter(
                              child: _GroupedSurfaceCard(
                                children: [
                                  for (final c in unscheduled)
                                    _UnscheduledCourseRow(
                                      course: c,
                                      onTap: () => _openUnscheduledActions(c),
                                    ),
                                ],
                              ),
                            ),
                          ),
                      ],
                      SliverPadding(
                        padding: EdgeInsets.only(
                          bottom: 24 + MediaQuery.paddingOf(context).bottom,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
            // 退场期间立即放行点击，确保刚回收弹窗后连续点列表项零延迟响应。
            IgnorePointer(
              ignoring: !_hasActiveOverlay,
              child: const MiuixPopupHost(),
            ),
            // 详情与「考试时间待定」各用一个抽屉实例：Miuix 抽屉按「上次布局的高度」
            // 计算入场位移且晚一帧才更新，两类内容共用一个实例时，从矮的切到高的
            // 第一帧会露出半截再跳回去。分开后每个实例只记自己那类内容的高度。
            _buildSheet(
              kind: _ExamSheetKind.detail,
              miuixTheme: miuixTheme,
              onDismissFinished: () => _detailEventId = null,
              child: _buildDetailContent(),
            ),
            _buildSheet(
              kind: _ExamSheetKind.unscheduled,
              miuixTheme: miuixTheme,
              // 「考试时间待定」用 Miuix 原生标题行；考试详情自带带操作按钮的标题行。
              title: _unscheduledCourse?.courseName,
              onDismissFinished: () => _unscheduledCourse = null,
              child: _buildUnscheduledContent(),
            ),
          ],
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
          fontSize: 11.5,
          fontWeight: FontWeight.w300,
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
                  fontSize: 11.5,
                  fontWeight: FontWeight.w300,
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

/// 「即将到来」扁平三行等高卡片：
/// - 第 1 行：左 课程名 + 同行小灰考试批次名（单行省略），右 紧急度倒计时
/// - 第 2 行：左 `日期 周X  HH:mm–HH:mm`，右 本地备注（小灰右对齐单行省略）
/// - 第 3 行：左 `校区 · 楼栋 · 教室`（或本地覆盖地点），右 `XX号座`
class _UpcomingExamCard extends StatelessWidget {
  const _UpcomingExamCard({
    required this.controller,
    required this.event,
    required this.today,
    required this.onTap,
    required this.onLongPress,
  });

  final TimetableController controller;
  final ScheduleEvent event;
  final DateTime today;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    final accent = scheduleAccentOnWhite(controller, event);
    final meta = controller.examDisplayMetaOf(event);
    final locationOverridden = controller.isJwxtExamLocationOverridden(event);
    final batchName = meta?.examBatchName ?? '';
    final seatLabel = formatExamSeatLabel(meta?.seatNumber ?? '');
    final location = examLocationParts(
      event,
      meta: meta,
      locationOverridden: locationOverridden,
    );
    final note = event.note.trim();
    const cardRadius = BorderRadius.all(
      Radius.circular(TimetableTheme.cardRadius),
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: colors.surface,
        borderRadius: cardRadius,
        child: InkWell(
          key: Key('exams_page_row_${event.id}'),
          borderRadius: cardRadius,
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Row 1：课程名 + 同行小灰批次名 | 紧急度倒计时
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: event.title,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                height: 1.18,
                                color: colors.titleText,
                              ),
                            ),
                            if (batchName.isNotEmpty)
                              TextSpan(
                                text: '  $batchName',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w300,
                                  height: 1.18,
                                  color: colors.hint,
                                ),
                              ),
                          ],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 10),
                    ExamCountdownBadge(
                      key: Key('exams_page_countdown_${event.id}'),
                      today: today,
                      date: event.date,
                      examAccent: accent,
                      subduedWeight: true,
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                // Row 2：日期时间 | 右侧单行小灰备注（有无备注都保持等高，短备注不挤压日期）
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    if (note.isEmpty)
                      Expanded(
                        child: Text(
                          '${scheduleDateText(event.date)}  ${scheduleTimeText(event)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w400,
                            height: 1.15,
                            color: colors.labelText,
                          ),
                        ),
                      )
                    else ...[
                      Flexible(
                        flex: 5,
                        child: Text(
                          '${scheduleDateText(event.date)}  ${scheduleTimeText(event)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w400,
                            height: 1.15,
                            color: colors.labelText,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Flexible(
                        flex: 3,
                        child: Text(
                          note,
                          key: Key('exams_page_note_${event.id}'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.right,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w300,
                            height: 1.15,
                            color: colors.hint,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                // Row 3：校区 · 楼栋 · 教室 | 座位号
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Expanded(
                      child: _LocationLine(
                        key: Key('exams_page_location_${event.id}'),
                        prefix: location.prefix,
                        room: location.room,
                      ),
                    ),
                    if (seatLabel.isNotEmpty) ...[
                      const SizedBox(width: 10),
                      Text(
                        seatLabel,
                        key: Key('exams_page_seat_${event.id}'),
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
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _LocationLine extends StatelessWidget {
  const _LocationLine({super.key, required this.prefix, required this.room});

  final String prefix;
  final String room;

  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    if (prefix.isEmpty && room.isEmpty) {
      return Text(
        '地点未填写',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w300,
          height: 1.15,
          color: colors.hint,
        ),
      );
    }
    if (prefix.isEmpty) {
      return Text(
        room,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w300,
          height: 1.15,
          color: colors.labelText,
        ),
      );
    }
    if (room.isEmpty) {
      return Text(
        prefix,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w300,
          height: 1.15,
          color: colors.hint,
        ),
      );
    }
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: '$prefix · ',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w300,
              height: 1.15,
              color: colors.hint,
            ),
          ),
          TextSpan(
            text: room,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w300,
              height: 1.15,
              color: colors.labelText,
            ),
          ),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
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
    final seatLabel = formatExamSeatLabel(meta?.seatNumber ?? '');
    final loc = fullExamLocationString(
      event,
      meta: meta,
      locationOverridden: locationOverridden,
    );
    final subParts = <String>[
      '${scheduleDateText(event.date)} ${scheduleTimeText(event)}',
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
