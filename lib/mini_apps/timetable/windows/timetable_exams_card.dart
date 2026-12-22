import 'package:flutter/material.dart';

import '../../../core/colors.dart';
import '../../../core/navigation/app_navigation.dart';
import '../timetable_controller.dart';
import '../timetable_exam_summary.dart';
import '../timetable_schedule_event_layout.dart';

/// Windows 考试摘要，与考试列表共用去重、倒计时及跨日刷新规则。
class WindowsTimetableExamsCard extends StatefulWidget {
  const WindowsTimetableExamsCard({super.key});
  @override
  State<WindowsTimetableExamsCard> createState() => _ExamsState();
}

class _ExamsState extends State<WindowsTimetableExamsCard>
    with ExamTimeRefresh<WindowsTimetableExamsCard> {
  @override
  TimetableController get examController => TimetableController.instance;
  @override
  DateTime examNow() => examController.now;
  @override
  void initState() {
    super.initState();
    examController.ensureStarted();
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final c = examController;
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final now = examNow();
        final events = upcomingExams(c, today: now);
        return Material(
          color: p.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: p.divider),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => AppNavigation.push(context, '/apps/exam-schedule'),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.event_note_outlined,
                        color: p.accent,
                        size: 18,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '考试安排',
                          style: TextStyle(
                            fontSize: 16,
                            color: p.titleText,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      Icon(Icons.chevron_right, size: 18, color: p.chevron),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (events.isEmpty)
                    Text(
                      c.portalBound
                          ? '近期暂无考试 · 点击查看全部考试或设置'
                          : '近期暂无考试 · 登录教务后自动同步',
                      style: TextStyle(color: p.hint, fontSize: 13),
                    ),
                  for (final e in events.take(c.settings.homeMaxExams)) ...[
                    Wrap(
                      spacing: 10,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          e.title,
                          style: TextStyle(
                            color: p.titleText,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        ExamCountdownBadge(
                          today: now,
                          date: e.date,
                          examAccent: p.danger,
                        ),
                      ],
                    ),
                    Text(
                      '${scheduleDateText(e.date)}  ${scheduleTimeText(e)}',
                      style: TextStyle(color: p.labelText, fontSize: 12),
                    ),
                    Text(
                      [
                        e.location,
                        formatExamSeatLabel(
                          c.examDisplayMetaOf(e)?.seatNumber ?? '',
                        ),
                      ].where((s) => s.isNotEmpty).join(' · '),
                      style: TextStyle(color: p.labelText, fontSize: 12),
                    ),
                    const SizedBox(height: 8),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
