import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../core/refresh/silent_refresh.dart';
import '../../core/schedule/pu_calendar.dart';
import 'pu_models.dart';
import 'pu_store.dart';
import 'pu_web_client.dart';

/// 将活动分组转换为需要投影到课表的日历条目（包含未开始和进行中的活动）。
List<PuCalendarEntry> puCalendarEntriesFromGroups(
  Map<PuActivityStatus, List<PuActivity>> groups,
) {
  final entries = <PuCalendarEntry>[];
  for (final status in const [
    PuActivityStatus.upcoming,
    PuActivityStatus.ongoing,
  ]) {
    for (final item in groups[status] ?? const <PuActivity>[]) {
      final id = item.id;
      final startRaw = item.startTime;
      final endRaw = item.endTime;
      if (id == null || startRaw == null || endRaw == null) continue;
      final start = DateTime.tryParse(startRaw);
      final end = DateTime.tryParse(endRaw);
      if (start == null || end == null || !end.isAfter(start)) {
        throw const FormatException('活动结束时间无效');
      }
      entries.add((
        id: id,
        title: item.name ?? 'PU 活动',
        address: item.address ?? '',
        start: start,
        end: end,
      ));
    }
  }
  return entries;
}

/// PU 会话、学时与活动同步的共享状态。
class PuController {
  PuController._();

  /// 学习卡片、活动页与课表共用的实例。
  static final instance = PuController._();

  final client = PuWebClient();
  final session = ValueNotifier<PuSession?>(null);
  final hours = ValueNotifier<PuHours?>(null);

  /// 同步未开始和进行中的 PU 活动到课表（单一真相源，默认开启）。
  final syncToTimetable = ValueNotifier<bool>(true);

  Future<void>? _initial;
  bool loggingOut = false;
  DateTime? lastActivitySync;
  DateTime? hoursFetchedAt;
  List<PuActivity>? earnedActivities;
  List<PuPractice>? practiceHours;
  Future<void> writes = Future.value();

  /// 是否已缓存完整的学时明细（汇总 + 活动学时列表 + 实践分类列表）。
  bool get hasHoursDetailCache =>
      hours.value != null && earnedActivities != null && practiceHours != null;

  /// 构建当前内存状态的缓存 JSON，便于持久化与测试校验。
  String encodeCachePayload() => jsonEncode({
    'syncedAt': lastActivitySync?.toIso8601String(),
    'syncToTimetable': syncToTimetable.value,
    'hours': ?hours.value?.toJson(),
    if (hoursFetchedAt != null)
      'hoursFetchedAt': hoursFetchedAt!.toIso8601String(),
    if (earnedActivities != null)
      'earnedActivities': [for (final item in earnedActivities!) item.toJson()],
    if (practiceHours != null)
      'practiceHours': [for (final item in practiceHours!) item.toJson()],
    'groups': {
      for (final g in groups.entries)
        g.key.name: [for (final row in g.value) row.toJson()],
    },
  });

  /// 从缓存 JSON 恢复内存状态，兼容缺少新增字段的旧缓存。
  void restoreCachePayload(String cached) {
    final json = jsonDecode(cached);
    if (json is! Map) return;
    lastActivitySync = DateTime.tryParse('${json['syncedAt']}');
    if (json['syncToTimetable'] is bool) {
      syncToTimetable.value = json['syncToTimetable'] as bool;
    }
    if (json['hours'] case final Map<String, dynamic> hoursMap) {
      hours.value = PuHours.fromJson(hoursMap);
    } else if (json['hours'] case final Map hoursMap) {
      hours.value = PuHours.fromJson(Map<String, dynamic>.from(hoursMap));
    }
    hoursFetchedAt = DateTime.tryParse('${json['hoursFetchedAt']}');
    if (json['earnedActivities'] case final List earnedRows) {
      earnedActivities = [
        for (final row in earnedRows)
          if (row is Map<String, dynamic>)
            PuActivity.fromJson(row)
          else if (row is Map)
            PuActivity.fromJson(Map<String, dynamic>.from(row)),
      ];
    }
    if (json['practiceHours'] case final List practiceRows) {
      practiceHours = practiceRows
          .whereType<Map>()
          .map(PuPractice.fromJson)
          .toList();
    }
    if (json['groups'] case final Map rawGroups) {
      final restored = <PuActivityStatus, List<PuActivity>>{};
      for (final status in PuActivityStatus.values) {
        if (rawGroups[status.name] case final List rows) {
          restored[status] = [
            for (final row in rows)
              if (row is Map<String, dynamic>)
                PuActivity.fromJson(row)
              else if (row is Map)
                PuActivity.fromJson(Map<String, dynamic>.from(row)),
          ];
        }
      }
      groups = restored;
    }
  }

  /// 保存当前账号的学时与活动缓存。
  Future<void> saveCache() {
    final s = session.value;
    if (s == null || loggingOut) return Future.value();
    final payload = encodeCachePayload();
    return writes = writes.then((_) async {
      if (!identical(s, session.value)) return;
      await PuStore.save(s, payload);
    });
  }

  /// 退出账号时清空内存中的会话、活动、学时与明细缓存。
  void clearMemoryState() {
    session.value = null;
    hours.value = null;
    groups = {};
    lastActivitySync = null;
    hoursFetchedAt = null;
    earnedActivities = null;
    practiceHours = null;
    syncToTimetable.value = true;
  }

  /// 切换「同步活动到课表」开关。
  ///
  /// 关闭时立即移除课表中已同步的 PU 活动，但保留所有 `pu-*` 隐藏覆盖记录；
  /// 重新开启时优先从本地缓存恢复投影，必要时后台刷新。
  Future<void> setSyncToTimetable(bool enabled) async {
    if (syncToTimetable.value == enabled) return;
    syncToTimetable.value = enabled;
    await saveCache();
    if (!enabled) {
      await clearPuCalendarEntries?.call(clearOverrides: false);
      return;
    }
    if (groups.isNotEmpty) {
      try {
        await applyPuCalendarEntries?.call(puCalendarEntriesFromGroups(groups));
      } on FormatException {
        // 缓存中存在异常时间数据时交由后台重新同步覆盖。
      }
    }
    if (session.value != null &&
        (groups.isEmpty ||
            lastActivitySync == null ||
            DateTime.now().difference(lastActivitySync!) >=
                const Duration(minutes: 90))) {
      await syncActivities(automatic: false);
    }
  }

  /// 幂等恢复本机会话与缓存。
  Future<void> ensureStarted() => _initial ??= _restore();

  /// 恢复会话后判断入口是否需要登录提示。
  Future<bool> needsLogin() async {
    await ensureStarted();
    return session.value == null;
  }

  Future<void> _restore() async {
    try {
      final raw = await PuStore.readSession();
      if (raw != null) {
        final json = jsonDecode(raw);
        session.value = PuSession(json['token'], json['sid']);
        final cached = await PuStore.readCache();
        if (cached == null) return;
        restoreCachePayload(cached);
      }
    } catch (_) {
      return;
    }
  }

  /// PU 活动页与课表同步共用的活动缓存。
  Map<PuActivityStatus, List<PuActivity>> groups = {};

  Future<List<PuCalendarEntry>?>? _pendingSync;
  PuSession? _syncOwner;

  /// 供课表拉取同步范围内的 PU 活动；未登录、关闭同步或自动刷新冷却期时返回 null。
  Future<List<PuCalendarEntry>?> fetchUpcomingEntries({
    bool automatic = false,
  }) async {
    await ensureStarted();
    if (!syncToTimetable.value) {
      SilentRefresh.skipCurrent(reason: 'sync_disabled');
      return null;
    }
    final entries = await _fetchActivityEntries(automatic: automatic);
    if (!syncToTimetable.value) {
      SilentRefresh.skipCurrent(reason: 'sync_disabled');
      return null;
    }
    return entries;
  }

  Future<List<PuCalendarEntry>?> _fetchActivityEntries({
    bool automatic = false,
  }) async {
    await ensureStarted();
    final session = this.session.value;
    if (session == null) {
      SilentRefresh.skipCurrent(reason: 'unbound');
      return null;
    }
    if (automatic &&
        lastActivitySync != null &&
        DateTime.now().difference(lastActivitySync!) <
            const Duration(minutes: 90)) {
      SilentRefresh.skipCurrent(reason: 'fresh_cache');
      return null;
    }
    if (identical(session, _syncOwner) && _pendingSync != null) {
      return _pendingSync!;
    }
    _syncOwner = session;
    final pending = _sync(session);
    _pendingSync = pending;
    try {
      return await pending;
    } finally {
      if (identical(pending, _pendingSync)) _pendingSync = null;
    }
  }

  Future<List<PuCalendarEntry>?> _sync(PuSession session) async {
    final groups = await client
        .queries(session)
        .myActivities(
          completed: {
            for (final item
                in this.groups[PuActivityStatus.completed] ?? <PuActivity>[])
              if (item.id != null) item.id!: item,
          },
        );
    if (!identical(session, this.session.value)) {
      SilentRefresh.skipCurrent();
      return null;
    }
    final entries = puCalendarEntriesFromGroups(groups);
    this.groups = groups;
    lastActivitySync = DateTime.now();
    await saveCache();
    if (!identical(session, this.session.value)) {
      SilentRefresh.skipCurrent();
      return null;
    }
    return entries;
  }

  /// 刷新 PU 活动；仅在开启「同步活动到课表」时投影到课表。
  Future<void> syncActivities({bool automatic = false}) async {
    final entries = await _fetchActivityEntries(automatic: automatic);
    if (entries != null && syncToTimetable.value) {
      await applyPuCalendarEntries?.call(entries);
    }
  }

  /// 更新当前账号的学时汇总。
  Future<void> refreshHours() async {
    await ensureStarted();
    final s = session.value;
    if (s == null) {
      SilentRefresh.skipCurrent(reason: 'unbound');
      return;
    }
    final value = await client.queries(s).totalHours();
    if (!identical(s, session.value)) {
      SilentRefresh.skipCurrent();
      return;
    }
    hours.value = value;
    await saveCache();
  }
}

/// 供课表拉取同步范围内的 PU 活动（未开始 + 进行中）。
Future<List<PuCalendarEntry>?> fetchPuUpcomingEntries({
  bool automatic = false,
}) => PuController.instance.fetchUpcomingEntries(automatic: automatic);
