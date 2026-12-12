import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/app_manifest.dart';
import '../../core/colors.dart';
import '../../core/time_format.dart';
import '../../core/navigation/app_navigation.dart';
import '../../core/navigation/app_page.dart';
import '../../core/pull_to_refresh.dart';
import '../../core/refresh/silent_refresh.dart';
import '../../core/schedule/pu_calendar.dart';
import '../../core/ui/app_bottom_sheet.dart';
import '../../core/ui/miuix_dialog.dart';

import 'pu_login_page.dart';
import 'pu_models.dart';
import 'pu_web_client.dart';

const puManifest = AppManifest(
  id: 'pu',
  label: '第二课堂 PU',
  color: Colors.deepOrange,
  icon: Icons.school_outlined,
  entry: _page,
  studyCard: StudyCardContribution(
    order: 60,
    builder: _card,
    onRefresh: _refreshAll,
  ),
);

const _storage = FlutterSecureStorage();
const _key = 'pu_web_session';
final _client = PuWebClient();
final _session = ValueNotifier<PuSession?>(null);
final _hours = ValueNotifier<PuHours?>(null);
Future<void>? _initial;
bool _loggingOut = false;
DateTime? _lastActivitySync;
Future<void> _writes = Future.value();
Future<File> _cacheFile() async => File(
  '${(await getApplicationSupportDirectory()).path}/pu_activity_cache.json',
);
Future<void> _saveCalendar() {
  final s = _session.value;
  if (s == null || _loggingOut) return Future.value();
  final payload = jsonEncode({
    'syncedAt': _lastActivitySync?.toIso8601String(),
    'hours': {
      'totalCredit': _hours.value?.total,
      'activityCredit': _hours.value?.activity,
      'applyCredit': _hours.value?.practice,
    },
    'groups': {
      for (final g in _groups.entries)
        g.key.name: [for (final row in g.value) row.toJson()],
    },
    'calendar': [
      for (final e in puCalendar.value)
        {
          'id': e.id,
          'title': e.title,
          'address': e.address,
          'start': e.start.toIso8601String(),
          'end': e.end.toIso8601String(),
        },
    ],
    'overrides': puCalendarOverrides,
  });
  return _writes = _writes.then((_) async {
    if (!identical(s, _session.value)) return;
    try {
      final file = await _cacheFile();
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(payload, flush: true);
      await temp.rename(file.path);
      await _storage.write(
        key: _key,
        value: jsonEncode({'token': s.token, 'sid': s.schoolId}),
      );
    } catch (_) {
      return;
    }
  });
}

Future<void> _load() => _initial ??= _restore();
Future<void> _restore() async {
  persistPuCalendar = _saveCalendar;
  try {
    final raw = await _storage.read(key: _key);
    if (raw != null) {
      var json = jsonDecode(raw);
      _session.value = PuSession(json['token'], json['sid']);
      final legacy = json.containsKey('calendar');
      if (!legacy) {
        final file = await _cacheFile();
        if (!await file.exists()) return;
        json = jsonDecode(await file.readAsString());
      }
      _lastActivitySync = DateTime.tryParse('${json['syncedAt']}');
      if (json['hours'] case final Map<String, dynamic> hours) {
        _hours.value = PuHours.fromJson(hours);
      }
      if (json['groups'] case final Map groups) {
        for (final status in PuActivityStatus.values) {
          if (groups[status.name] case final List rows) {
            _groups[status] = rows
                .whereType<Map<String, dynamic>>()
                .map(PuActivity.fromJson)
                .toList();
          }
        }
      }
      if (json['completed'] case final List rows) {
        _groups[PuActivityStatus.completed] = rows
            .whereType<Map<String, dynamic>>()
            .map(PuActivity.fromJson)
            .toList();
      }
      if (json['overrides'] case final Map<String, dynamic> stored) {
        puCalendarOverrides.addAll(stored);
      }
      if (json['calendar'] case final List entries) {
        await preparePuCalendar?.call();
        puCalendar.value = [
          for (final e in entries)
            (
              id: e['id'] as int,
              title: e['title'] as String,
              address: e['address'] as String,
              start: DateTime.parse(e['start']),
              end: DateTime.parse(e['end']),
            ),
        ];
      }
      await flushPuCalendar?.call();
      if (legacy) await _saveCalendar();
    }
  } catch (_) {
    return;
  }
}

Map<PuActivityStatus, List<PuActivity>> _groups = {};
Future<void>? _pendingSync;
PuSession? _syncOwner;

/// 在打开课表或刷新 PU 时，合并同一账号的并发同步。
Future<void> syncPuActivities({bool automatic = false}) async {
  await _load();
  final session = _session.value;
  if (session == null) {
    SilentRefresh.skipCurrent(reason: 'unbound');
    return;
  }
  if (automatic &&
      _lastActivitySync != null &&
      DateTime.now().difference(_lastActivitySync!) <
          const Duration(minutes: 90)) {
    SilentRefresh.skipCurrent(reason: 'fresh_cache');
    return;
  }
  if (identical(session, _syncOwner) && _pendingSync != null) {
    return _pendingSync!;
  }
  _syncOwner = session;
  final pending = _sync(session);
  _pendingSync = pending;
  try {
    await pending;
  } finally {
    if (identical(pending, _pendingSync)) _pendingSync = null;
  }
}

Future<void> _sync(PuSession session) async {
  final groups = await _client
      .queries(session)
      .myActivities(
        completed: {
          for (final item
              in _groups[PuActivityStatus.completed] ?? <PuActivity>[])
            if (item.id != null) item.id!: item,
        },
      );
  if (!identical(session, _session.value)) return;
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
  await preparePuCalendar?.call();
  if (!identical(session, _session.value)) return;
  _groups = groups;
  _lastActivitySync = DateTime.now();
  puCalendar.value = List.unmodifiable(entries);
  await flushPuCalendar?.call();
  await _saveCalendar();
}

Future<void> _refresh() async {
  await _load();
  final s = _session.value;
  if (s == null) return;
  final value = await _client.queries(s).totalHours();
  if (identical(s, _session.value)) {
    _hours.value = value;
    await _saveCalendar();
  }
}

Future<void> _refreshAll() async {
  await Future.wait([_refresh(), syncPuActivities()]);
}

Widget _page(BuildContext context) => const _PuPage();
Future<bool> _openPuLogin(BuildContext context) async {
  await _load();
  if (!context.mounted) return false;
  if (_session.value != null) return true;
  final result = await Navigator.of(context)
      .push<({PuSession session, PuHours hours})>(
        AppPageRoute(builder: (_) => const PuLoginPage()),
      );
  if (result == null) return false;
  _hours.value = result.hours;
  _session.value = result.session;
  await _saveCalendar();
  try {
    await syncPuActivities();
  } catch (_) {
    // 会话已验证，活动可稍后刷新。
  }
  return true;
}

Widget _card(BuildContext context) => const _StudyCard();

class _StudyCard extends StatefulWidget {
  const _StudyCard();
  @override
  State<_StudyCard> createState() => _StudyCardState();
}

class _StudyCardState extends State<_StudyCard> {
  late final loaded = _load();
  bool started = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!started && AppNavigation.isVisibleOf(context)) {
      started = true;
      SilentRefresh.run(
        'pu.study',
        action: _refreshAll,
        rethrowNonNetwork: false,
      );
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<void>(
    future: loaded,
    builder: (context, _) => ListenableBuilder(
      listenable: Listenable.merge([_session, _hours, puCalendar]),
      builder: (context, _) {
        final palette = AppPalette.of(context);
        final now = DateTime.now().toUtc().add(const Duration(hours: 8));
        final campusNow = DateTime(
          now.year,
          now.month,
          now.day,
          now.hour,
          now.minute,
          now.second,
        );
        PuCalendarEntry? recent;
        for (final item in puCalendar.value) {
          if (item.end.isAfter(campusNow) &&
              (recent == null || item.start.isBefore(recent.start))) {
            recent = item;
          }
        }
        return Material(
          color: palette.surface,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 32),
                  child: Row(
                    children: [
                      Icon(puManifest.icon, size: 18, color: puManifest.color),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          puManifest.label,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: palette.titleText,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (_session.value == null) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '登录 PU 查看学时',
                          style: TextStyle(fontSize: 14, color: palette.hint),
                        ),
                      ),
                      TextButton(
                        onPressed: () => _openPuLogin(context),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: const Text('去登录'),
                      ),
                    ],
                  ),
                ] else ...[
                  const SizedBox(height: 8),
                  Text(
                    'PU 总学时  ${_hours.value?.total ?? "待刷新"}',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                      color: palette.titleText,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '活动学时  ${_hours.value?.activity ?? "待刷新"}　实践学时  ${_hours.value?.practice ?? "待刷新"}',
                    style: TextStyle(fontSize: 13, color: palette.labelText),
                  ),
                  if (recent != null) ...[
                    const SizedBox(height: 8),
                    Text('最近活动　${recent.title}'),
                    Text(
                      '${recent.start.month}月${recent.start.day}日 ${recent.start.hour.toString().padLeft(2, '0')}:${recent.start.minute.toString().padLeft(2, '0')}${recent.address.isEmpty ? '' : '　${recent.address}'}',
                      style: TextStyle(fontSize: 13, color: palette.labelText),
                    ),
                  ],
                  if (_session.value case final session?)
                    Padding(
                      padding: const EdgeInsets.only(top: 10, right: 8),
                      child: InkWell(
                        onTap: () => Navigator.of(context).push<void>(
                          AppPageRoute(
                            builder: (_) =>
                                _EarnedActivitiesPage(session: session),
                          ),
                        ),
                        child: Row(
                          children: [
                            Text(
                              '查看明细',
                              style: TextStyle(
                                fontSize: 12,
                                color: palette.labelText,
                              ),
                            ),
                            const Spacer(),
                            Icon(Icons.chevron_right, color: palette.chevron),
                          ],
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
        );
      },
    ),
  );
}

Future<void> _activityDetails(
  BuildContext context,
  PuSession session,
  PuActivity row,
) async {
  final request = row.id == null
      ? null
      : _client.queries(session).activityDetail(row.id!);
  await showAppModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    scrollControlDisabledMaxHeightRatio: 0.5,
    builder: (sheet) => FutureBuilder<PuActivity>(
      future: request,
      builder: (_, snapshot) {
        final d = snapshot.data;
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            children: [
              Text(
                row.name ?? '活动详情',
                style: Theme.of(sheet).textTheme.titleLarge,
              ),
              if (snapshot.connectionState == ConnectionState.waiting)
                const LinearProgressIndicator(),
              if (snapshot.hasError) const Text('详情加载失败，重新打开可重试'),
              for (final field in [
                (
                  '报名时间',
                  '${d?.joinStartTime ?? row.joinStartTime ?? "待定"} ～ ${d?.joinEndTime ?? row.joinEndTime ?? "待定"}',
                ),
                (
                  '活动时间',
                  '${d?.startTime ?? row.startTime ?? "待定"} ～ ${d?.endTime ?? row.endTime ?? "待定"}',
                ),
                ('活动地点', d?.address ?? row.address),
                ('活动简介', d?.description ?? row.description),
                ('负责人', d?.contact ?? row.contact),
                ('负责人联系方式', d?.phone ?? row.phone),
              ])
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(field.$1),
                  subtitle: SelectableText(
                    (field.$2 ?? '').trim().isEmpty ? '暂无信息' : field.$2!,
                  ),
                ),
            ],
          ),
        );
      },
    ),
  );
}

class _EarnedActivitiesPage extends StatefulWidget {
  const _EarnedActivitiesPage({required this.session});
  final PuSession session;
  @override
  State<_EarnedActivitiesPage> createState() => _EarnedActivitiesPageState();
}

class _EarnedActivitiesPageState extends State<_EarnedActivitiesPage> {
  late var records = _fetch();
  DateTime? fetchedAt;
  void _reload() => setState(() {
    _practiceRecords.clear();
    records = _fetch();
  });
  Future<(PuHours, List<PuActivity>, List<PuPractice>)> _fetch() async {
    final api = _client.queries(widget.session);
    final result = await (
      api.totalHours(),
      api.earnedActivities(),
      api.practiceHours(),
    ).wait;
    fetchedAt = DateTime.now();
    return result;
  }

  bool practice = false;
  @override
  Widget build(BuildContext context) {
    final colors = AppPalette.of(context);
    return Scaffold(
      backgroundColor: colors.pageBg,
      appBar: AppBar(centerTitle: true, title: const Text('PU 学时明细')),
      body: FutureBuilder(
        future: records,
        builder: (_, snap) {
          if (snap.hasError) {
            return Center(
              child: TextButton(
                onPressed: _reload,
                child: const Text('获取明细失败，点击重试'),
              ),
            );
          }
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final (h, earned, types) = snap.requireData;
          final theme = Theme.of(context).textTheme;
          final decoration = BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(12),
          );
          return ListView(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            children: [
              Container(
                decoration: decoration,
                padding: const EdgeInsets.fromLTRB(16, 16, 8, 16),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        color: puManifest.color?.withValues(alpha: .12),
                      ),
                      child: Icon(puManifest.icon, color: puManifest.color),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(
                                  text: '${h.total ?? "—"}',
                                  style: theme.headlineMedium?.copyWith(
                                    fontWeight: FontWeight.bold,
                                    color: colors.titleText,
                                  ),
                                ),
                                const TextSpan(text: ' 学时'),
                              ],
                            ),
                          ),
                          Text(
                            'PU 总学时',
                            style: theme.bodyMedium?.copyWith(
                              color: colors.labelText,
                            ),
                          ),
                          if (fetchedAt case final time?)
                            Text(
                              '更新于 ${formatFullTime(time)}',
                              style: theme.bodySmall?.copyWith(
                                color: colors.hint,
                              ),
                            ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: '刷新学时明细',
                      onPressed: snap.connectionState == ConnectionState.waiting
                          ? null
                          : _reload,
                      icon: const Icon(Icons.refresh),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Container(
                decoration: decoration,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                      child: Text('学时构成', style: theme.titleSmall),
                    ),
                    for (final part in [
                      ('活动学时', h.activity),
                      ('实践学时', h.practice),
                    ]) ...[
                      if (part.$1 == '实践学时')
                        const Divider(height: 1, indent: 16),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 11,
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                part.$1,
                                style: TextStyle(color: colors.labelText),
                              ),
                            ),
                            Text('${part.$2 ?? "—"}', style: theme.titleSmall),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Material(
                color: colors.surface,
                borderRadius: BorderRadius.circular(12),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                      child: Text('已获学时明细', style: theme.titleSmall),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      child: SegmentedButton<bool>(
                        segments: const [
                          ButtonSegment(value: false, label: Text('活动学时')),
                          ButtonSegment(value: true, label: Text('实践学时')),
                        ],
                        selected: {practice},
                        onSelectionChanged: (v) =>
                            setState(() => practice = v.single),
                      ),
                    ),
                    if (practice) ...[
                      for (final type in types) _practiceTile(type),
                      if (types.isEmpty) const ListTile(title: Text('暂无实践记录')),
                    ] else ...[
                      for (final row in earned)
                        ListTile(
                          onTap: () =>
                              _activityDetails(context, widget.session, row),
                          title: Text(row.name ?? '活动'),
                          subtitle: Text(row.startTime ?? ''),
                          trailing: Text('${row.hours} 学时'),
                        ),
                      if (earned.isEmpty)
                        const ListTile(title: Text('暂无已获学时的活动')),
                    ],
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  final _practiceRecords = <PuPractice, Future<List<PuPractice>>>{};
  Widget _practiceTile(PuPractice item) => ExpansionTile(
    title: Text(item.name),
    subtitle: Text('${item.hours ?? "—"} 学时'),
    onExpansionChanged: (open) {
      if (open &&
          item.children.isEmpty &&
          !_practiceRecords.containsKey(item)) {
        setState(
          () => _practiceRecords[item] = _client
              .queries(widget.session)
              .practiceRecords(item),
        );
      }
    },
    children: [
      ...item.children.map(_practiceTile),
      if (_practiceRecords[item] case final future?)
        FutureBuilder(
          future: future,
          builder: (_, snap) {
            if (snap.hasError) {
              return TextButton(
                onPressed: () => setState(
                  () => _practiceRecords[item] = _client
                      .queries(widget.session)
                      .practiceRecords(item),
                ),
                child: const Text('获取失败，点击重试'),
              );
            }
            if (!snap.hasData) return const LinearProgressIndicator();
            if (snap.requireData.isEmpty) {
              return const ListTile(title: Text('暂无已获实践学时明细'));
            }
            return Column(
              children: [
                for (final record in snap.requireData)
                  ListTile(
                    title: Text(record.name),
                    trailing: Text('${record.hours} 学时'),
                  ),
              ],
            );
          },
        ),
    ],
  );
}

class _PuPage extends StatefulWidget {
  const _PuPage();
  @override
  State<_PuPage> createState() => _PuPageState();
}

class _PuPageState extends State<_PuPage> {
  bool busy = false;
  Map<PuActivity, PuActivityStatus> rowStatuses = {};
  int revision = 0;
  PuActivityStatus? status;
  List<PuActivity> get personalRows =>
      (status == null
            ? [for (final group in _groups.values) ...group]
            : [...?_groups[status]])
        ..sort((a, b) => (b.startTime ?? '').compareTo(a.startTime ?? ''));
  List<PuActivity> rows = [];
  final detailRequests = <int, Future<PuActivity>>{};
  String message = '';
  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    await _load();
    if (!mounted) return;
    setState(() {});
    if (_session.value != null) await _query();
  }

  Future<void> _login() async {
    if (busy) return;
    final signed = await _openPuLogin(context);
    if (mounted && signed) {
      setState(() {
        rows = personalRows;
        rowStatuses = {
          for (final g in _groups.entries)
            for (final r in g.value) r: g.key,
        };
      });
    }
  }

  Future<void> _accountSheet() async {
    final confirm = await showAppModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const CircleAvatar(child: Icon(Icons.school_outlined)),
                title: Text(
                  'PU 账号',
                  style: Theme.of(sheet).textTheme.titleLarge,
                ),
                subtitle: const Text('已登录第二课堂'),
              ),
              const SizedBox(height: 12),
              const Text('退出后将清除本机 PU 会话和课表中的 PU 活动，并停止自动同步。'),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () => Navigator.pop(sheet, true),
                child: const Text('确认退出 PU'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(sheet, false),
                child: const Text('取消'),
              ),
            ],
          ),
        ),
      ),
    );
    if (confirm == true && mounted) await _logout();
  }

  Future<void> _logout() async {
    revision++;
    _loggingOut = true;
    setState(() => busy = true);
    var siteCleared = true;
    try {
      final deletion = _writes.then((_) async {
        if (Platform.isAndroid) {
          try {
            await const MethodChannel('nuist/pu_site')
                .invokeMethod<void>('clear');
          } on PlatformException {
            siteCleared = false;
          }
        }
        final file = await _cacheFile();
        if (await file.exists()) await file.delete();
        final temp = File('${file.path}.tmp');
        if (await temp.exists()) await temp.delete();
        await _storage.delete(key: _key);
      });
      _writes = deletion.catchError((Object _) {});
      await deletion;
    } catch (_) {
      _loggingOut = false;
      if (mounted) {
        setState(() {
          busy = false;
          message = '清除本机会话失败，请重试';
        });
      }
      return;
    }
    _session.value = null;
    _loggingOut = false;
    _lastActivitySync = null;
    detailRequests.clear();
    status = null;
    _hours.value = null;
    _groups = {};
    rowStatuses = {};
    puCalendarOverrides.clear();
    puCalendar.value = const [];
    await flushPuCalendar?.call();
    if (mounted) {
      setState(() {
        rows = [];
        message = siteCleared
            ? ''
            : '已退出应用内 PU 账号。系统 WebView 未能清理 PU 网页登录状态，请在官网退出。';
        busy = false;
      });
    }
  }

  Future<void> _query({bool manual = false}) async {
    if (_session.value == null) return;
    final id = ++revision;
    setState(() {
      busy = true;
      message = '';
      detailRequests.clear();
      rows = personalRows;
      rowStatuses = {
        for (final g in _groups.entries)
          for (final r in g.value) r: g.key,
      };
    });
    try {
      final ok = await SilentRefresh.run(
        'pu.activities',
        action: syncPuActivities,
        userInitiated: manual,
        rethrowNonNetwork: false,
      );
      if (!ok && manual && mounted && id == revision) {
        setState(() => message = '获取 PU 数据失败，请重试');
      }
      if (!mounted || id != revision) return;
      setState(() {
        rows = personalRows;
        rowStatuses = {
          for (final g in _groups.entries)
            for (final r in g.value) r: g.key,
        };
      });
    } catch (_) {
      if (manual && mounted && id == revision) {
        setState(() => message = '获取 PU 数据失败，请重试');
      }
    } finally {
      if (mounted && id == revision) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final signed = _session.value != null;
    final palette = AppPalette.of(context);
    return Scaffold(
      backgroundColor: palette.pageBg,
      appBar: AppBar(
        title: const Text('第二课堂 PU'),
        actions: [
          if (signed)
            TextButton(
              onPressed: busy ? null : _accountSheet,
              child: const Text('PU 账号'),
            ),
        ],
      ),
      body: PullToRefresh(
        onRefresh: () async {
          if (signed && !busy) await _query(manual: true);
        },
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          children: [
            if (!signed) ...[
              const Text(
                '在 PU 官方页面完成登录和短信验证。登录成功后自动返回，应用会在本机安全存储会话，用于查询学时和同步课表。',
              ),
              TextButton(
                onPressed: busy ? null : _login,
                child: const Text('前往 PU 官方登录'),
              ),
            ] else ...[
              Align(
                alignment: Alignment.centerLeft,
                child: Builder(
                  builder: (anchor) => TextButton.icon(
                    icon: const Icon(Icons.filter_list),
                    label: Text(status?.label ?? '全部活动'),
                    onPressed: () async {
                      final choice = await showMiuixOptionMenu<int>(
                        anchor,
                        anchorBounds: miuixAnchorRect(anchor),
                        items: [
                          const MiuixOptionItem(value: -1, label: '全部活动'),
                          for (final s in PuActivityStatus.values)
                            MiuixOptionItem(value: s.index, label: s.label),
                        ],
                      );
                      if (!mounted || choice == null) return;
                      setState(() {
                        status = choice < 0
                            ? null
                            : PuActivityStatus.values[choice];
                        rows = personalRows;
                      });
                    },
                  ),
                ),
              ),
              for (final row in rows)
                Builder(
                  key: ValueKey(row),
                  builder: (_) => FutureBuilder<PuActivity>(
                    future:
                        row.id != null &&
                            (row.category == null || row.hours == null)
                        ? detailRequests.putIfAbsent(
                            row.id!,
                            () => _client
                                .queries(_session.value!)
                                .activityDetail(row.id!),
                          )
                        : null,
                    builder: (_, snapshot) => _ActivityCard(
                      activity: row,
                      detail: snapshot.data,
                      status: rowStatuses[row],
                      onTap: () =>
                          _activityDetails(context, _session.value!, row),
                    ),
                  ),
                ),
              if (rows.isEmpty && !busy && message.isEmpty) const Text('暂无活动'),
            ],
            if (busy) const LinearProgressIndicator(),
            if (message.isNotEmpty) Text(message),
          ],
        ),
      ),
    );
  }
}

BoxDecoration _cardDecoration(AppPalette colors) => BoxDecoration(
  borderRadius: BorderRadius.circular(14),
  gradient: LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      Color.alphaBlend(colors.warning.withValues(alpha: .1), colors.surface),
      colors.surface,
    ],
  ),
);

class _ActivityCard extends StatelessWidget {
  const _ActivityCard({
    required this.activity,
    required this.status,
    this.detail,
    required this.onTap,
  });
  final PuActivity activity;
  final PuActivity? detail;
  final VoidCallback onTap;
  final PuActivityStatus? status;

  String _range(String? start, String? end) =>
      '${start ?? "待定"} ～ ${end ?? "待定"}';

  @override
  Widget build(BuildContext context) {
    final colors = AppPalette.of(context);
    final theme = Theme.of(context).textTheme;
    final badgeColor = Color.alphaBlend(
      colors.warning.withValues(alpha: .18),
      colors.surface,
    );
    Widget badge(String text) => DecoratedBox(
      decoration: BoxDecoration(
        color: badgeColor,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: Text(
          text,
          style: theme.labelMedium?.copyWith(color: colors.titleText),
        ),
      ),
    );
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: _cardDecoration(colors),
        child: DefaultTextStyle(
          style: theme.bodySmall!.copyWith(color: colors.labelText),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(activity.name ?? '活动', style: theme.titleSmall),
                  ),
                  const SizedBox(width: 8),
                  if (status case final value?) badge(value.label),
                ],
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if ((activity.category ?? detail?.category)
                      case final category?)
                    badge(category),
                  Text('PU 学时　${activity.hours ?? detail?.hours ?? "暂无数据"}'),
                ],
              ),
              if (activity.address?.trim().isNotEmpty ?? false)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Row(
                    children: [
                      Icon(
                        Icons.location_on_outlined,
                        size: 16,
                        color: colors.labelText,
                      ),
                      const SizedBox(width: 4),
                      Expanded(child: Text(activity.address!)),
                    ],
                  ),
                ),
              const SizedBox(height: 4),
              Text(
                '活动时间　${_range(activity.startTime, activity.endTime)}',
                style: theme.labelSmall?.copyWith(
                  color: colors.labelText,
                  fontWeight: FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
