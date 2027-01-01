import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../core/app_snack_bar.dart';
import '../../core/radii.dart';
import 'timetable_controller.dart';
import 'timetable_entry_edit_page.dart';
import 'timetable_entry_form_widgets.dart';
import 'timetable_exam_parser.dart';
import 'timetable_exams_card.dart';
import 'timetable_persistence_feedback.dart';
import 'timetable_schedule_event.dart';
import 'timetable_schedule_event_layout.dart';
import 'timetable_theme.dart';

/// 拼接考试完整考场展示文案（用于卡片第三行与详情抽屉）。
({String prefix, String room}) examLocationParts(
  ScheduleEvent event, {
  required ExamDisplayMeta? meta,
  required bool locationOverridden,
}) {
  if (locationOverridden || meta == null) {
    return (prefix: '', room: event.location.trim());
  }
  final prefixParts = <String>[
    if (meta.campusName.isNotEmpty) meta.campusName,
    if (meta.buildingName.isNotEmpty) meta.buildingName,
  ];
  final room = meta.roomName.isNotEmpty ? meta.roomName : event.location.trim();
  // 若仅回退到楼栋名，避免重复拼接「明德楼 · 明德楼」。
  if (prefixParts.length == 1 && prefixParts.first == room) {
    return (prefix: '', room: room);
  }
  if (prefixParts.length == 2 && prefixParts[1] == room) {
    return (prefix: prefixParts[0], room: room);
  }
  return (prefix: prefixParts.join(' · '), room: room);
}

/// 拼接考试完整考场单行文本。
String fullExamLocationString(
  ScheduleEvent event, {
  required ExamDisplayMeta? meta,
  required bool locationOverridden,
}) {
  final parts = examLocationParts(
    event,
    meta: meta,
    locationOverridden: locationOverridden,
  );
  if (parts.prefix.isEmpty) return parts.room;
  if (parts.room.isEmpty) return parts.prefix;
  return '${parts.prefix} · ${parts.room}';
}

/// 弹出统一的 Miuix 考试详情底部抽屉（供课表周视图与考试相关入口复用）。
Future<void> showExamDetailSheet(
  BuildContext context, {
  required ScheduleEvent event,
  required TimetableController controller,
}) {
  return showGeneralDialog<void>(
    context: context,
    useRootNavigator: false,
    barrierDismissible: false,
    barrierColor: Colors.transparent,
    transitionDuration: Duration.zero,
    pageBuilder: (routeContext, _, _) =>
        _ExamDetailSheetPage(eventId: event.id, controller: controller),
  );
}

class _ExamDetailSheetPage extends StatefulWidget {
  const _ExamDetailSheetPage({required this.eventId, required this.controller});

  final String eventId;
  final TimetableController controller;

  @override
  State<_ExamDetailSheetPage> createState() => _ExamDetailSheetPageState();
}

class _ExamDetailSheetPageState extends State<_ExamDetailSheetPage> {
  bool _show = true;

  void _close() {
    FocusManager.instance.primaryFocus?.unfocus();
    if (!_show) return;
    setState(() => _show = false);
  }

  @override
  Widget build(BuildContext context) {
    final miuixTheme = MiuixThemeData.of(Theme.of(context).brightness);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _close();
      },
      child: MiuixTheme(
        data: miuixTheme,
        child: MiuixPopupScope(
          establishRoot: true,
          child: Stack(
            fit: StackFit.expand,
            children: [
              const MiuixPopupHost(),
              MiuixOverlayBottomSheet(
                show: _show,
                allowDismiss: _show,
                sheetMaxWidth: 560,
                backgroundColor: miuixTheme.colors.surface,
                onDismissRequest: _close,
                onDismissFinished: () {
                  if (mounted) Navigator.of(context).pop();
                },
                insideMargin: const Size(16, 0),
                content: Material(
                  type: MaterialType.transparency,
                  child: SafeArea(
                    top: false,
                    minimum: const EdgeInsets.only(bottom: 12),
                    child: ExamDetailSheet(
                      eventId: widget.eventId,
                      controller: widget.controller,
                      onClose: _close,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 统一的已排考试 Miuix 底部详情抽屉内容（考试安排长按与课表点击考试共用）。
class ExamDetailSheet extends StatefulWidget {
  const ExamDetailSheet({
    super.key,
    required this.eventId,
    required this.controller,
    required this.onClose,
  });

  final String eventId;
  final TimetableController controller;
  final VoidCallback onClose;

  @override
  State<ExamDetailSheet> createState() => _ExamDetailSheetState();
}

class _ExamDetailSheetState extends State<ExamDetailSheet> {
  bool _busy = false;
  bool _closing = false;

  ScheduleEvent? get _event =>
      widget.controller.mergedExamById(widget.eventId) ??
      widget.controller.scheduleEventById(widget.eventId);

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
    final messenger = ScaffoldMessenger.maybeOf(context);
    _closing = true;
    await widget.controller.deleteScheduleEvent(e.id);
    if (!mounted) return;
    widget.onClose();
    messenger?.showSnackBar(
      AppSnackBar(
        tone: AppSnackBarTone.success,
        behavior: SnackBarBehavior.floating,
        content: const Text('已删除这场考试'),
      ),
    );
  }

  Future<void> _restore(String key) async {
    setState(() => _busy = true);
    try {
      await withTimetablePersistenceFeedback(
        context,
        () => _restoreUnchecked(key),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restoreUnchecked(String key) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final ok = await widget.controller.restoreJwxtExam(key);
    if (!mounted) return;
    messenger?.showSnackBar(
      AppSnackBar(
        tone: ok ? AppSnackBarTone.success : AppSnackBarTone.error,
        behavior: SnackBarBehavior.floating,
        content: Text(ok ? '已恢复为教务信息' : '恢复失败，请稍后再试'),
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
          if (!_closing) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted || _closing) return;
              if (ModalRoute.of(context)?.isCurrent ?? false) {
                _closing = true;
                widget.onClose();
              }
            });
          }
          return const SizedBox.shrink();
        }
        final c = widget.controller;
        final colors = TimetableTheme.colorsOf(context);
        final cardRadius = AppRadii.of(context).card;
        final accent = scheduleAccentOnWhite(c, e);
        final examKey = e.isFromJwxt ? c.jwxtExamKeyOf(e.id) : null;
        final overridden =
            examKey != null && c.isJwxtOverridden(examKey: examKey);
        final meta = c.examDisplayMetaOf(e);
        final locationOverridden = c.isJwxtExamLocationOverridden(e);
        final seatLabel = formatExamSeatLabel(meta?.seatNumber ?? '');
        final batchName = meta?.examBatchName ?? '';
        final fullLocation = fullExamLocationString(
          e,
          meta: meta,
          locationOverridden: locationOverridden,
        );
        final week = c.actualWeek(e.date);
        final dateLine = week != null && week >= 1 && week <= c.totalWeeks
            ? '${scheduleDateText(e.date)} · 第 $week 周'
            : scheduleDateText(e.date);

        return SingleChildScrollView(
          child: Column(
            key: const Key('exam_detail_sheet'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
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
                      style: TimetableTheme.titleStyle(color: colors.titleText),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Tooltip(
                    message: '编辑考试',
                    child: MiuixIconButton(
                      key: const Key('exam_detail_edit'),
                      enabled: !_busy,
                      minWidth: 34,
                      minHeight: 34,
                      onPressed: _busy ? null : () => _edit(e),
                      child: Icon(
                        Icons.edit_outlined,
                        size: 20,
                        color: colors.labelText,
                      ),
                    ),
                  ),
                  const SizedBox(width: 2),
                  Tooltip(
                    message: '删除考试',
                    child: MiuixIconButton(
                      key: const Key('exam_detail_delete'),
                      enabled: !_busy,
                      minWidth: 34,
                      minHeight: 34,
                      onPressed: _busy ? null : () => _delete(e),
                      child: Icon(
                        Icons.delete_outline,
                        size: 20,
                        color: colors.danger,
                      ),
                    ),
                  ),
                ],
              ),
              if (!e.isFromJwxt || overridden) ...[
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    if (!e.isFromJwxt) const _ExamTag(label: '手动添加'),
                    if (overridden) const _ExamTag(label: '已修改', accent: true),
                  ],
                ),
              ],
              const SizedBox(height: 10),
              MiuixCard(
                cornerRadius: cardRadius,
                insideMargin: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 4,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _ExamInfoRow(
                      icon: Icons.access_time_rounded,
                      label: '考试时间',
                      text: scheduleTimeText(e),
                      secondaryText: dateLine,
                      emphasized: true,
                    ),
                    const MiuixHorizontalDivider(),
                    _ExamInfoRow(
                      icon: Icons.place_outlined,
                      label: '考场地点',
                      text: fullLocation.isEmpty ? '地点未填写' : fullLocation,
                      muted: fullLocation.isEmpty,
                    ),
                    if (seatLabel.isNotEmpty) ...[
                      const MiuixHorizontalDivider(),
                      _ExamInfoRow(
                        icon: Icons.event_seat_outlined,
                        label: '座位号',
                        text: seatLabel,
                      ),
                    ],
                    if (batchName.isNotEmpty) ...[
                      const MiuixHorizontalDivider(),
                      _ExamInfoRow(
                        icon: Icons.label_outline_rounded,
                        label: '考试类型',
                        text: batchName,
                      ),
                    ],
                  ],
                ),
              ),
              if (overridden) ...[
                const SizedBox(height: 10),
                MiuixCard(
                  cornerRadius: cardRadius,
                  insideMargin: const EdgeInsets.fromLTRB(14, 6, 8, 6),
                  child: Row(
                    children: [
                      Icon(
                        Icons.history_rounded,
                        size: 18,
                        color: colors.accent,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '你改过这场考试，和教务信息不同',
                          style: TextStyle(
                            fontSize: 13,
                            color: colors.labelText,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      MiuixButton(
                        key: const Key('exam_detail_restore'),
                        enabled: !_busy,
                        minHeight: 34,
                        cornerRadius: 12,
                        insideMargin: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        onPressed: _busy ? null : () => _restore(examKey),
                        child: Text(
                          '恢复教务信息',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: colors.accent,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 10),
              _ExamInlineNoteRow(event: e, controller: c, enabled: !_busy),
            ],
          ),
        );
      },
    );
  }
}

/// 考试详情抽屉内的备注行：直接原地可编辑，完成或失焦自动保存。
class _ExamInlineNoteRow extends StatefulWidget {
  const _ExamInlineNoteRow({
    required this.event,
    required this.controller,
    required this.enabled,
  });

  final ScheduleEvent event;
  final TimetableController controller;
  final bool enabled;

  @override
  State<_ExamInlineNoteRow> createState() => _ExamInlineNoteRowState();
}

class _ExamInlineNoteRowState extends State<_ExamInlineNoteRow> {
  late final TextEditingController _textController;
  late final FocusNode _focusNode;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _textController = TextEditingController(text: widget.event.note.trim());
    _focusNode = FocusNode()..addListener(_handleFocusChange);
  }

  @override
  void didUpdateWidget(covariant _ExamInlineNoteRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    final incoming = widget.event.note.trim();
    if (!_focusNode.hasFocus && _textController.text != incoming) {
      _textController.value = TextEditingValue(
        text: incoming,
        selection: TextSelection.collapsed(offset: incoming.length),
      );
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_handleFocusChange);
    // 抽屉关闭时若用户仍在输入且尚未失焦保存，兜底落盘避免丢字。
    final pending = _textController.text.trim();
    if (!_saving && pending != widget.event.note.trim()) {
      final base =
          widget.controller.scheduleEventById(widget.event.id) ?? widget.event;
      unawaited(
        widget.controller.updateScheduleEvent(base.copyWith(note: pending)),
      );
    }
    _textController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _handleFocusChange() {
    if (!_focusNode.hasFocus) {
      unawaited(_commit());
    }
    if (mounted) setState(() {});
  }

  Future<void> _commit({bool unfocus = false}) async {
    if (unfocus && _focusNode.hasFocus) {
      _focusNode.unfocus();
      return;
    }
    if (_saving) return;
    final nextNote = _textController.text.trim();
    if (nextNote == widget.event.note.trim()) return;
    setState(() => _saving = true);
    // 基于未合并的原始有效事件只更新 note，避免将合并补全的地点误写入覆盖层。
    final base =
        widget.controller.scheduleEventById(widget.event.id) ?? widget.event;
    await withTimetablePersistenceFeedback<bool>(
      context,
      () =>
          widget.controller.updateScheduleEvent(base.copyWith(note: nextNote)),
    );
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    final hasText = _textController.text.trim().isNotEmpty;

    return GestureDetector(
      key: const Key('exam_detail_note_row'),
      behavior: HitTestBehavior.translucent,
      onTap: widget.enabled ? () => _focusNode.requestFocus() : null,
      child: MiuixCard(
        cornerRadius: AppRadii.of(context).card,
        insideMargin: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Icon(
              Icons.notes_rounded,
              size: 18,
              color: _focusNode.hasFocus
                  ? colors.accent
                  : (hasText ? colors.labelText : colors.hint),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                key: const Key('exam_detail_note_input'),
                controller: _textController,
                focusNode: _focusNode,
                enabled: !_saving && widget.enabled,
                keyboardType: TextInputType.text,
                textInputAction: TextInputAction.done,
                minLines: 1,
                maxLines: 3,
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => _commit(unfocus: true),
                onTapOutside: (_) {
                  if (_focusNode.hasFocus) _focusNode.unfocus();
                },
                style: TextStyle(fontSize: 14, color: colors.titleText),
                decoration: InputDecoration.collapsed(
                  hintText: '添加备注…',
                  hintStyle: TextStyle(fontSize: 14, color: colors.hint),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ExamTag extends StatelessWidget {
  const _ExamTag({required this.label, this.accent = false});

  final String label;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    final miuix = MiuixTheme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: accent ? colors.accentSoft : miuix.colors.surfaceContainer,
        borderRadius: BorderRadius.circular(6),
        border: accent
            ? Border.all(color: colors.accent.withValues(alpha: 0.35))
            : null,
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: accent ? FontWeight.w500 : FontWeight.w400,
          color: accent ? colors.accent : colors.labelText,
        ),
      ),
    );
  }
}

class _ExamInfoRow extends StatelessWidget {
  const _ExamInfoRow({
    required this.icon,
    required this.label,
    required this.text,
    this.secondaryText = '',
    this.emphasized = false,
    this.muted = false,
  });

  final IconData icon;
  final String label;
  final String text;
  final String secondaryText;
  final bool emphasized;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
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
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w300,
                    height: 1.15,
                    color: colors.hint,
                  ),
                ),
                const SizedBox(height: 1.5),
                Text(
                  text,
                  style: TextStyle(
                    fontSize: emphasized ? 15 : 13.5,
                    fontWeight: emphasized ? FontWeight.w500 : FontWeight.w400,
                    height: 1.2,
                    color: muted ? colors.hint : colors.titleText,
                  ),
                ),
                if (secondaryText.isNotEmpty) ...[
                  const SizedBox(height: 1.5),
                  Text(
                    secondaryText,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w400,
                      height: 1.15,
                      color: colors.labelText,
                    ),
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
