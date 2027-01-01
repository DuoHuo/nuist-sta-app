import 'timetable_persistence_feedback.dart';

import 'package:flutter/material.dart';

import '../../core/app_snack_bar.dart';
import '../../core/navigation/app_navigation.dart';
import '../../core/radii.dart';
import '../../core/ui/app_bottom_sheet.dart';
import '../../core/ui/miuix_dialog.dart';
import 'timetable_api.dart';
import 'timetable_controller.dart';
import 'timetable_course_detail_sheet.dart';
import 'timetable_entry_add_pages.dart';
import 'timetable_entry_edit_page.dart';
import 'timetable_entry_form_widgets.dart';
import 'timetable_exam_detail_sheet.dart';
import 'timetable_schedule_event.dart';
import 'timetable_schedule_event_layout.dart';
import 'timetable_theme.dart';

export 'timetable_exam_detail_sheet.dart'
    show ExamDetailSheet, showExamDetailSheet;

/// 「+」原地弹出三选一：课程 / 考试 / 日程，分别进入对应独立添加页。
Future<void> showAddEntrySheet(
  BuildContext anchorContext, {
  required TimetableController controller,
}) async {
  final choice = await showMiuixOptionMenu<String>(
    anchorContext,
    anchorBounds: miuixAnchorRect(anchorContext),
    menuKey: const Key('add_entry_sheet'),
    items: const [
      MiuixOptionItem(
        key: Key('add_entry_course'),
        value: 'course',
        label: '课程',
      ),
      MiuixOptionItem(key: Key('add_entry_exam'), value: 'exam', label: '考试'),
      MiuixOptionItem(key: Key('add_entry_other'), value: 'other', label: '日程'),
    ],
  );
  if (choice == null || !anchorContext.mounted) return;
  if (choice == 'course') {
    await showAddCoursePage(anchorContext, controller: controller);
    return;
  }
  // 默认日期：看本周时为今天；看别的周时为该周第一天。
  final DateTime date = controller.isViewingCurrentWeek
      ? TimetableApi.shanghaiToday()
      : controller.dateOfColumn(
          controller.viewingWeek,
          controller.visibleDays(controller.viewingWeek).first,
        );
  if (choice == 'exam') {
    await showAddExamPage(
      anchorContext,
      controller: controller,
      initialDate: date,
    );
    return;
  }
  await showAddSchedulePage(
    anchorContext,
    controller: controller,
    initialDate: date,
  );
}

/// 日程/考试详情底部弹层：考试直接复用与考试安排一致的 Miuix 抽屉，普通日程走日程详情弹层。
Future<void> showScheduleEventDetailSheet(
  BuildContext context, {
  required ScheduleEvent event,
  required TimetableController controller,
}) {
  if (event.isExam) {
    return showExamDetailSheet(context, event: event, controller: controller);
  }
  // 编辑页键盘升降会更新底部路由约束，复用底层详情而非每帧重新构建。
  final detail = ScheduleEventDetailSheet(
    eventId: event.id,
    controller: controller,
  );
  if (AppNavigationScope.readOf(context)?.desktopChrome == true) {
    return showTimetableDetailDialog(context, detail);
  }
  return showAppModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (_) => detail,
  );
}

/// 普通日程（「其他」类别）的详情底部弹层（考试已统一走 [ExamDetailSheet]）。
class ScheduleEventDetailSheet extends StatefulWidget {
  const ScheduleEventDetailSheet({
    super.key,
    required this.eventId,
    required this.controller,
  });

  final String eventId;
  final TimetableController controller;

  @override
  State<ScheduleEventDetailSheet> createState() =>
      _ScheduleEventDetailSheetState();
}

class _ScheduleEventDetailSheetState extends State<ScheduleEventDetailSheet> {
  /// 已在关闭（删除后）：避免重复 pop。
  bool _closing = false;

  ScheduleEvent? get _event {
    for (final e in widget.controller.scheduleEvents) {
      if (e.id == widget.eventId) return e;
    }
    return null;
  }

  Future<void> _edit(ScheduleEvent e) async {
    await showScheduleEditPage(
      context,
      controller: widget.controller,
      initial: e,
    );
  }

  Future<void> _delete(ScheduleEvent e) async {
    await withTimetablePersistenceFeedback(context, () => _deleteUnchecked(e));
    if (mounted) _closing = false;
  }

  Future<void> _deleteUnchecked(ScheduleEvent e) async {
    if (!await confirmDeleteScheduleEvent(context, e)) return;
    if (!mounted) return;
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    _closing = true;
    await widget.controller.deleteScheduleEvent(e.id);
    if (!mounted) return;
    if (navigator.canPop()) navigator.pop();
    messenger?.showSnackBar(
      AppSnackBar(
        tone: AppSnackBarTone.success,
        behavior: SnackBarBehavior.floating,
        content: const Text('已删除'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final e = _event;
        if (e == null) {
          // 已删除：关闭弹层。
          // 只在本弹层位于栈顶时关闭（如在编辑页里删除，回到这里后关）；
          // 本弹层自己的「删除」会自行 pop，不重复。
          if (!_closing) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted || _closing) return;
              if (ModalRoute.of(context)?.isCurrent ?? false) {
                _closing = true;
                Navigator.of(context).pop();
              }
            });
          }
          return const SizedBox.shrink();
        }
        final c = widget.controller;
        final colors = TimetableTheme.colorsOf(context);
        final cardRadius = BorderRadius.circular(AppRadii.of(context).card);
        final accent = scheduleAccentOnWhite(c, e);
        final week = c.actualWeek(e.date);
        final dateLine = week != null && week >= 1 && week <= c.maxWeeks
            ? '${scheduleDateText(e.date)} · 第 $week 周'
            : scheduleDateText(e.date);
        final hasNote = e.note.trim().isNotEmpty;

        final isDialog = ModalRoute.of(context) is DialogRoute;
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.86,
          ),
          child: Material(
            color: colors.surface,
            borderRadius: isDialog
                ? BorderRadius.zero
                : const BorderRadius.vertical(top: Radius.circular(24)),
            clipBehavior: Clip.antiAlias,
            child: SafeArea(
              top: false,
              maintainBottomViewPadding: true,
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
                child: Column(
                  key: const Key('schedule_detail_sheet'),
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (ModalRoute.of(context) is DialogRoute)
                      const Align(
                        alignment: Alignment.centerRight,
                        child: CloseButton(),
                      )
                    else ...[
                      const Center(child: SheetDragHandle()),
                      const SizedBox(height: 14),
                    ],
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Container(
                          width: 5,
                          height: 24,
                          decoration: BoxDecoration(
                            color: accent,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            e.title,
                            style: TimetableTheme.titleStyle(
                              color: colors.titleText,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              key: const Key('schedule_detail_edit'),
                              tooltip: '编辑日程',
                              padding: const EdgeInsets.all(6),
                              onPressed: () => _edit(e),
                              constraints: const BoxConstraints.tightFor(
                                width: 44,
                                height: 36,
                              ),
                              style: IconButton.styleFrom(
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              icon: Icon(
                                Icons.edit_outlined,
                                size: 20,
                                color: colors.labelText,
                              ),
                            ),
                            IconButton(
                              key: const Key('schedule_detail_delete'),
                              tooltip: '删除日程',
                              padding: const EdgeInsets.all(6),
                              onPressed: () => _delete(e),
                              constraints: const BoxConstraints.tightFor(
                                width: 44,
                                height: 36,
                              ),
                              style: IconButton.styleFrom(
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              icon: Icon(
                                Icons.delete_outline,
                                size: 20,
                                color: colors.danger,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        SchedulePill(text: schedulePillLabel(e), color: accent),
                        _ScheduleTag(
                          label: e.source == ScheduleSource.pu
                              ? '第二课堂 PU'
                              : '手动添加',
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Container(
                      decoration: BoxDecoration(
                        color: colors.pageBg,
                        borderRadius: cardRadius,
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 6,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _ScheduleInfoRow(
                            icon: Icons.access_time_rounded,
                            text: scheduleTimeText(e),
                            secondaryText: dateLine,
                            emphasized: true,
                          ),
                          Divider(
                            height: 1,
                            color: colors.divider.withValues(alpha: 0.6),
                          ),
                          _ScheduleInfoRow(
                            icon: Icons.place_outlined,
                            text: e.location.isEmpty ? '地点未填写' : e.location,
                            muted: e.location.isEmpty,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    Material(
                      color: colors.pageBg,
                      borderRadius: cardRadius,
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () => _edit(e),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Icon(
                                  Icons.notes_rounded,
                                  size: 18,
                                  color: hasNote
                                      ? colors.labelText
                                      : colors.hint,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  hasNote ? e.note.trim() : '添加备注…',
                                  style: TextStyle(
                                    fontSize: 14,
                                    color: hasNote
                                        ? colors.titleText
                                        : colors.hint,
                                  ),
                                ),
                              ),
                              Icon(
                                Icons.chevron_right,
                                size: 18,
                                color: colors.chevron,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ScheduleTag extends StatelessWidget {
  const _ScheduleTag({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: colors.pageBg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w400,
          color: colors.labelText,
        ),
      ),
    );
  }
}

class _ScheduleInfoRow extends StatelessWidget {
  const _ScheduleInfoRow({
    required this.icon,
    required this.text,
    this.secondaryText = '',
    this.emphasized = false,
    this.muted = false,
  });

  final IconData icon;
  final String text;
  final String secondaryText;
  final bool emphasized;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(
              icon,
              size: 18,
              color: muted ? colors.hint : colors.labelText,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  text,
                  style: TextStyle(
                    fontSize: emphasized ? 15 : 14,
                    fontWeight: emphasized ? FontWeight.w600 : FontWeight.w400,
                    color: muted
                        ? colors.hint
                        : (emphasized ? colors.titleText : colors.labelText),
                  ),
                ),
                if (secondaryText.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    secondaryText,
                    style: TextStyle(fontSize: 12, color: colors.labelText),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
