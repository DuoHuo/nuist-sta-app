/// 第二课堂提供给课表的一次性活动。
typedef PuCalendarEntry = ({
  int id,
  String title,
  String address,
  DateTime start,
  DateTime end,
});

/// 课表主动拉取；未登录或自动刷新仍在冷却期时返回 null。
Future<List<PuCalendarEntry>?> Function({bool automatic})?
fetchPuCalendarEntries;

/// PU 登录或刷新成功后推送活动；退出时推送空列表。
Future<void> Function(List<PuCalendarEntry> entries)? applyPuCalendarEntries;
