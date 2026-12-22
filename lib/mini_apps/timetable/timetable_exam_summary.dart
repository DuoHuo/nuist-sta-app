import 'dart:async';

import 'package:flutter/material.dart';

import 'timetable_controller.dart';
import 'timetable_schedule_event.dart';
import 'timetable_theme.dart';

/// [today] 时刻尚未结束的全部考试，按日期升序、同日按开始时间。
/// 独立于课表「显示考试」开关，始终读取已同步的考试。
/// 教务考试与手动 / 课表考试重复时按同一场合并，保留教务条目并补全空字段。
List<ScheduleEvent> upcomingExams(
  TimetableController controller, {
  required DateTime today,
}) => controller.upcomingExamsOn(today);

/// 距今天的天数（today / date 都只取年月日）。date 早于今天返回负数。
int examDaysAway(DateTime today, DateTime date) {
  final t = DateTime(today.year, today.month, today.day);
  final d = DateTime(date.year, date.month, date.day);
  return d.difference(t).inDays;
}

/// 倒计时文案：今天 / 明天 / 后天 / 还有 X 天；已过去 → 「已结束」。
String examCountdownLabel(DateTime today, DateTime date) {
  final n = examDaysAway(today, date);
  if (n < 0) return '已结束';
  if (n == 0) return '今天';
  if (n == 1) return '明天';
  if (n == 2) return '后天';
  return '还有 $n 天';
}

/// 将原始座位号格式化为 `XX号座`；已含「座」字时原样保留，空值返回空串。
String formatExamSeatLabel(String rawSeat) {
  final s = rawSeat.trim();
  if (s.isEmpty) return '';
  if (s.endsWith('座')) return s;
  if (s.endsWith('号')) return '$s座';
  return '$s号座';
}

/// 考试倒计时紧急度标签：
/// - 今天 / 明天：考试色实心胶囊 + 自适应高对比文字
/// - 2–3 天：考试色加粗
/// - 4–7 天：橙色加粗
/// - 其余：中性灰
/// - 已过去：中性灰「已结束」
class ExamCountdownBadge extends StatelessWidget {
  const ExamCountdownBadge({
    super.key,
    required this.today,
    required this.date,
    required this.examAccent,
    this.subduedWeight = false,
  });

  final DateTime today;
  final DateTime date;
  final Color examAccent;

  /// 为 `true` 时降低倒计时文字字重（只用颜色与胶囊底色区分紧急度，不与课程名抢粗重视觉）。
  final bool subduedWeight;

  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    final days = examDaysAway(today, date);
    final label = examCountdownLabel(today, date);
    if (days >= 0 && days <= 1) {
      final fg = TimetableTheme.readableCellText(
        examAccent,
        TimetableTheme.examText,
      );
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: examAccent,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          label,
          maxLines: 1,
          softWrap: false,
          style: TextStyle(
            fontSize: subduedWeight ? 11 : 11.5,
            fontWeight: subduedWeight ? FontWeight.w400 : FontWeight.w600,
            height: 1.15,
            color: fg,
          ),
        ),
      );
    }
    final Color color;
    final FontWeight weight;
    if (days >= 2 && days <= 3) {
      color = TimetableTheme.readableCellText(colors.surface, examAccent);
      weight = subduedWeight ? FontWeight.w400 : FontWeight.w600;
    } else if (days >= 4 && days <= 7) {
      color = TimetableTheme.readableCellText(colors.surface, colors.warning);
      weight = subduedWeight ? FontWeight.w400 : FontWeight.w600;
    } else {
      color = colors.hint;
      weight = subduedWeight ? FontWeight.w300 : FontWeight.w400;
    }
    return Text(
      label,
      maxLines: 1,
      softWrap: false,
      style: TextStyle(
        fontSize: subduedWeight ? 11 : (days > 7 || days < 0 ? 11.5 : 12),
        fontWeight: weight,
        height: 1.15,
        color: color,
      ),
    );
  }
}

/// 考试页面在下一场考试结束或跨天时刷新，后台暂停、回前台立即重算。
mixin ExamTimeRefresh<T extends StatefulWidget> on State<T> {
  TimetableController get examController;
  DateTime examNow();

  Timer? _examTimer;
  AppLifecycleListener? _examLifecycle;

  @override
  void initState() {
    super.initState();
    examController.addListener(_scheduleExamRefresh);
    _examLifecycle = AppLifecycleListener(
      onResume: _refreshExamTime,
      onPause: () => _examTimer?.cancel(),
      onHide: () => _examTimer?.cancel(),
    );
    _scheduleExamRefresh();
  }

  void _refreshExamTime() {
    if (!mounted) return;
    setState(() {});
    _scheduleExamRefresh();
  }

  void _scheduleExamRefresh() {
    _examTimer?.cancel();
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle == AppLifecycleState.paused ||
        lifecycle == AppLifecycleState.hidden ||
        lifecycle == AppLifecycleState.detached) {
      return;
    }
    final now = examNow();
    final exams = examController.upcomingExamsOn(now);
    if (exams.isEmpty) return;
    var next = DateTime(now.year, now.month, now.day + 1);
    for (final exam in exams) {
      if (exam.endAt.isBefore(next)) next = exam.endAt;
    }
    _examTimer = Timer(next.difference(now), _refreshExamTime);
  }

  @override
  void dispose() {
    examController.removeListener(_scheduleExamRefresh);
    _examLifecycle?.dispose();
    _examTimer?.cancel();
    super.dispose();
  }
}
