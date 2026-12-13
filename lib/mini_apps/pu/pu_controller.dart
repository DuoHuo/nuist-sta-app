import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../core/refresh/silent_refresh.dart';
import '../../core/schedule/pu_calendar.dart';
import 'pu_models.dart';
import 'pu_store.dart';
import 'pu_web_client.dart';

/// PU 会话、学时与活动同步的共享状态。
class PuController {
  PuController._();

  /// 学习卡片、活动页与课表共用的实例。
  static final instance = PuController._();

  final client = PuWebClient();
  final session = ValueNotifier<PuSession?>(null);
  final hours = ValueNotifier<PuHours?>(null);
  Future<void>? _initial;
  bool loggingOut = false;
  DateTime? lastActivitySync;
  Future<void> writes = Future.value();

  /// 保存当前账号的学时与活动缓存。
  Future<void> saveCache() {
    final s = session.value;
    if (s == null || loggingOut) return Future.value();
    final payload = jsonEncode({
      'syncedAt': lastActivitySync?.toIso8601String(),
      'hours': {
        'totalCredit': hours.value?.total,
        'activityCredit': hours.value?.activity,
        'applyCredit': hours.value?.practice,
      },
      'groups': {
        for (final g in groups.entries)
          g.key.name: [for (final row in g.value) row.toJson()],
      },
    });
    return writes = writes.then((_) async {
      if (!identical(s, session.value)) return;
      await PuStore.save(s, payload);
    });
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
        var json = jsonDecode(raw);
        session.value = PuSession(json['token'], json['sid']);
        final cached = await PuStore.readCache();
        if (cached == null) return;
        json = jsonDecode(cached);
        lastActivitySync = DateTime.tryParse('${json['syncedAt']}');
        if (json['hours'] case final Map<String, dynamic> hours) {
          this.hours.value = PuHours.fromJson(hours);
        }
        if (json['groups'] case final Map groups) {
          final restored = <PuActivityStatus, List<PuActivity>>{};
          for (final status in PuActivityStatus.values) {
            if (groups[status.name] case final List rows) {
              restored[status] = rows
                  .whereType<Map<String, dynamic>>()
                  .map(PuActivity.fromJson)
                  .toList();
            }
          }
          this.groups = restored;
        }
      }
    } catch (_) {
      return;
    }
  }

  /// 活动缓存的共享通知源。
  final activityGroups = ValueNotifier<Map<PuActivityStatus, List<PuActivity>>>(
    {},
  );

  Map<PuActivityStatus, List<PuActivity>> get groups => activityGroups.value;
  set groups(Map<PuActivityStatus, List<PuActivity>> value) =>
      activityGroups.value = value;

  /// 未开始活动的时间信息，按当前活动缓存派生。
  List<PuCalendarEntry> get upcomingEntries => [
    for (final item in groups[PuActivityStatus.upcoming] ?? <PuActivity>[])
      (
        id: item.id!,
        title: item.name ?? 'PU 活动',
        address: item.address ?? '',
        start: DateTime.parse(item.startTime!),
        end: DateTime.parse(item.endTime!),
      ),
  ];
  Future<List<PuCalendarEntry>?>? _pendingSync;
  PuSession? _syncOwner;

  /// 在打开课表或刷新 PU 时，合并同一账号的并发同步。
  Future<List<PuCalendarEntry>?> fetchUpcomingEntries({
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
    final entries = <PuCalendarEntry>[];
    for (final item in groups[PuActivityStatus.upcoming]!) {
      final start = DateTime.parse(item.startTime!);
      final end = DateTime.parse(item.endTime!);
      if (!end.isAfter(start)) throw const FormatException('活动结束时间无效');
      entries.add((
        id: item.id!,
        title: item.name ?? 'PU 活动',
        address: item.address ?? '',
        start: start,
        end: end,
      ));
    }
    this.groups = groups;
    lastActivitySync = DateTime.now();
    await saveCache();
    if (!identical(session, this.session.value)) {
      SilentRefresh.skipCurrent();
      return null;
    }
    return entries;
  }

  /// 刷新 PU 活动并交由课表应用最新结果。
  Future<void> syncActivities({bool automatic = false}) async {
    final entries = await fetchUpcomingEntries(automatic: automatic);
    if (entries != null) await applyPuCalendarEntries?.call(entries);
  }

  /// 更新当前账号的学时汇总。
  Future<void> refreshHours() async {
    await ensureStarted();
    final s = session.value;
    if (s == null) return;
    final value = await client.queries(s).totalHours();
    if (identical(s, session.value)) {
      hours.value = value;
      await saveCache();
    }
  }

  /// 同时刷新学时与个人活动。
  Future<void> refreshAll() async {
    await Future.wait([refreshHours(), syncActivities()]);
  }
}

/// 供课表拉取 PU 未开始活动，未登录或处于自动刷新冷却期时返回 null。
Future<List<PuCalendarEntry>?> fetchPuUpcomingEntries({
  bool automatic = false,
}) => PuController.instance.fetchUpcomingEntries(automatic: automatic);
