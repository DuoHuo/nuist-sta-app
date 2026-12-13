import 'timetable_models.dart';

/// 明日课表通知文案；仅保留标题和正文，天气追加在标题末尾。
class NextDayReminderPayload {
  const NextDayReminderPayload(this.title, this.body);

  final String title;
  final String body;

  Map<String, Object?> toJson() => {'title': title, 'body': body};
}

/// 本机自然日键，不经 UTC 转换，避免跨时区改变去重日期。
String nextDayReminderDateKey(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-'
    '${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

/// 当天到达所选时间后可以补推，跨午夜只判断新的一天。
bool nextDayReminderDue({
  required DateTime now,
  required bool enabled,
  required int minuteOfDay,
  String? lastEveNotifyDate,
}) =>
    enabled &&
    now.hour * 60 + now.minute >= minuteOfDay &&
    lastEveNotifyDate != nextDayReminderDateKey(now);

String _short(String value, int limit) {
  final chars = value.replaceAll(RegExp(r'\s+'), ' ').trim().runes.toList();
  return chars.length <= limit
      ? String.fromCharCodes(chars)
      : '${String.fromCharCodes(chars.take(limit - 1))}…';
}

/// 生成明天的通知：标题说明课程安排，正文只展示首课或休息提示。
NextDayReminderPayload? buildNextDayReminder({
  required DateTime tomorrow,
  required List<TodayCourseItem> courses,
  required List<PeriodTime> periods,
  required bool loggedIn,
  required bool hasCache,
  bool outsideTerm = false,
  String? Function(TodayCourseItem item)? startTimeOf,
}) {
  if (!loggedIn || !hasCache) return null;
  if (outsideTerm) {
    return const NextDayReminderPayload('明天没课 · 假期中', '享受假期，也记得好好休息。');
  }
  final weekend = tomorrow.weekday >= DateTime.saturday;
  if (courses.isEmpty) {
    return NextDayReminderPayload(
      weekend ? '周末没课' : '明天没课',
      '好好休息，按自己的节奏安排一天。',
    );
  }
  final sorted = [...courses]
    ..sort((a, b) => a.slot.startNode.compareTo(b.slot.startNode));
  final first = sorted.first;
  final node = first.slot.startNode;
  final early = node <= 2;
  final time = startTimeOf != null
      ? startTimeOf(first)
      : periods.where((p) => p.node == node).firstOrNull?.start;
  final when = time == null || time.isEmpty ? '第$node节' : time;
  final name = _short(
    courseDisplayName(course: first.course, slot: first.slot),
    16,
  );
  final location = _short(first.slot.location, 12);
  final firstDesc = '$when · $name${location.isEmpty ? '' : ' · $location'}';
  final title = weekend
      ? '周末有 ${courses.length} 门课'
      : early
      ? '明天早八${courses.length > 1 ? ' · 共 ${courses.length} 门课' : ''}'
      : '明天有 ${courses.length} 门课';
  return NextDayReminderPayload(
    title,
    early || courses.length > 1 ? '首课 $firstDesc' : firstDesc,
  );
}
