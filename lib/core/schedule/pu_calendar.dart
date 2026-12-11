import 'package:flutter/foundation.dart';

/// 第二课堂提供给课表的一次性活动。
typedef PuCalendarEntry = ({
  int id,
  String title,
  String address,
  DateTime start,
  DateTime end,
});

/// 仅在完整刷新成功后替换日程，退出账号时清空。
final puCalendar = ValueNotifier<List<PuCalendarEntry>>(const []);

/// 按课表保存用户覆盖，与官方快照一起写入当前 PU 账号的应用私有缓存。
final puCalendarOverrides = <String, dynamic>{};
Future<void> Function()? persistPuCalendar;

/// 由应用注册 PU 的同步入口，课表无需依赖 PU 小程序。
Future<void> Function({bool automatic})? refreshPuCalendar;

/// 发布快照前加载主课表，发布后等待主课表落盘。
Future<void> Function()? preparePuCalendar;
Future<void> Function()? flushPuCalendar;
