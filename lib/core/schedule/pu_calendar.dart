/// 第二课堂提供给课表的一次性活动。
typedef PuCalendarEntry = ({
  int id,
  String title,
  String address,
  DateTime start,
  DateTime end,
});

/// 课表主动拉取；未登录、关闭同步或自动刷新仍在冷却期时返回 null。
Future<List<PuCalendarEntry>?> Function({bool automatic})?
fetchPuCalendarEntries;

/// PU 登录或刷新成功后推送活动。
Future<void> Function(List<PuCalendarEntry> entries)? applyPuCalendarEntries;

/// 清空课表中的 PU 活动；[clearOverrides] 为 true 时一并清除 `pu-*` 覆盖记录。
Future<void> Function({bool clearOverrides})? clearPuCalendarEntries;

/// 返回课表中当前已隐藏的 PU 活动数量（按活动编号去重）。
int Function()? hiddenPuCalendarCount;

/// 清除所有 `pu-*` 隐藏覆盖，恢复课表展示，返回恢复的活动数量。
Future<int> Function()? restoreHiddenPuCalendarEntries;
