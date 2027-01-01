import 'package:flutter/material.dart';

import '../../core/radii.dart';
import 'timetable_controller.dart';
import 'timetable_exam_detail_sheet.dart';
import 'timetable_exam_parser.dart';
import 'timetable_exams_card.dart';
import 'timetable_models.dart';
import 'timetable_schedule_event.dart';
import 'timetable_schedule_event_layout.dart';
import 'timetable_theme.dart';

/// 「即将到来」扁平三行等高卡片：
/// - 第 1 行：左 课程名 + 同行小灰考试批次名（单行省略），右 紧急度倒计时
/// - 第 2 行：左 `日期 周X  HH:mm–HH:mm`，右 本地备注（小灰右对齐单行省略）
/// - 第 3 行：左 `校区 · 楼栋 · 教室`（或本地覆盖地点），右 `XX号座`
class TimetableUpcomingExamCard extends StatelessWidget {
  const TimetableUpcomingExamCard({
    super.key,
    required this.controller,
    required this.event,
    required this.today,
    this.settings,
    this.displayMeta,
    this.onTap,
    this.onLongPress,
  });

  final TimetableController controller;
  final ScheduleEvent event;
  final DateTime today;
  final TimetableSettings? settings;
  final ExamDisplayMeta? displayMeta;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    final accent = scheduleAccentOnWhite(controller, event);
    final meta = displayMeta ?? controller.examDisplayMetaOf(event);
    final locationOverridden = controller.isJwxtExamLocationOverridden(event);
    final displaySettings = settings ?? controller.settingsForEditing;
    final batchName = displaySettings.showExamBatch
        ? meta?.examBatchName ?? ''
        : '';
    final seatLabel = formatExamSeatLabel(meta?.seatNumber ?? '');
    final location = examLocationParts(
      event,
      meta: examMetaForExamList(meta, displaySettings),
      locationOverridden: locationOverridden,
    );
    final shownSeatLabel = displaySettings.showExamSeat ? seatLabel : '';
    final dateLine = examDateLineForExamList(
      controller,
      event,
      showWeek: displaySettings.showExamWeek,
    );
    final note = event.note.trim();
    final cardRadius = BorderRadius.circular(AppRadii.of(context).card);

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
                    if (displaySettings.showExamCountdown)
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
                          '$dateLine  ${scheduleTimeText(event)}',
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
                          '$dateLine  ${scheduleTimeText(event)}',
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
                    if (shownSeatLabel.isNotEmpty) ...[
                      const SizedBox(width: 10),
                      Text(
                        shownSeatLabel,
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

ExamDisplayMeta? examMetaForExamList(
  ExamDisplayMeta? meta,
  TimetableSettings settings,
) {
  if (meta == null) return null;
  return ExamDisplayMeta(
    campusName: settings.showExamCampus ? meta.campusName : '',
    buildingName: settings.showExamBuilding ? meta.buildingName : '',
    roomName: meta.roomName,
    seatNumber: meta.seatNumber,
    examBatchName: meta.examBatchName,
  );
}

String examDateLineForExamList(
  TimetableController controller,
  ScheduleEvent event, {
  bool? showWeek,
}) {
  final date = scheduleDateText(event.date);
  if (!(showWeek ?? controller.settingsForEditing.showExamWeek)) return date;
  final week = controller.actualWeek(event.date);
  if (week == null || week < 1 || week > controller.totalWeeks) return date;
  return '$date 第 $week 周';
}
