import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/app_manifest.dart';
import '../../core/colors.dart';
import '../../core/schedule/pu_calendar.dart';
import '../../core/pull_to_refresh.dart';
import '../../core/ui/app_bottom_sheet.dart';
import '../../core/ui/miuix_dialog.dart';
import '../../core/navigation/app_page.dart';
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
Future<void> _writes = Future.value();
Future<void> _saveCalendar() {
  final s = _session.value;
  if (s == null) return Future.value();
  final payload = jsonEncode({
    'token': s.token,
    'sid': s.schoolId,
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
    'completed': [
      for (final row in _groups[PuActivityStatus.completed] ?? <PuActivity>[])
        row.toJson(),
    ],
  });
  return _writes = _writes.then((_) async {
    if (!identical(s, _session.value)) return;
    try {
      await _storage.write(key: _key, value: payload);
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
      final json = jsonDecode(raw);
      _session.value = PuSession(json['token'], json['sid']);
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
    }
  } catch (_) {
    return;
  }
}

Map<PuActivityStatus, List<PuActivity>> _groups = {};
Future<void>? _pendingSync;
PuSession? _syncOwner;

/// 在打开课表或刷新 PU 时，合并同一账号的并发同步。
Future<void> syncPuActivities() async {
  await _load();
  final session = _session.value;
  if (session == null) return;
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
  _groups = groups;
  puCalendar.value = List.unmodifiable(entries);
  await _saveCalendar();
}

Future<void> _refresh() async {
  await _load();
  final s = _session.value;
  if (s == null) return;
  final value = await _client.queries(s).totalHours();
  if (identical(s, _session.value)) _hours.value = value;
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
  return true;
}

Widget _card(BuildContext context) => FutureBuilder<void>(
  future: _load(),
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
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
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
                    if (_session.value case final session?)
                      TextButton(
                        onPressed: () => Navigator.of(context).push<void>(
                          AppPageRoute(
                            builder: (_) =>
                                _EarnedActivitiesPage(session: session),
                          ),
                        ),
                        child: const Text('查看明细'),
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
              ],
            ],
          ),
        ),
      );
    },
  ),
);

class _EarnedActivitiesPage extends StatefulWidget {
  const _EarnedActivitiesPage({required this.session});
  final PuSession session;
  @override
  State<_EarnedActivitiesPage> createState() => _EarnedActivitiesPageState();
}

class _EarnedActivitiesPageState extends State<_EarnedActivitiesPage> {
  late Future<List<PuActivity>> records = _client
      .queries(widget.session)
      .earnedActivities();
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('已获活动学时')),
    body: FutureBuilder<List<PuActivity>>(
      future: records,
      builder: (_, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(
            child: TextButton(
              onPressed: () => setState(() {
                records = _client.queries(widget.session).earnedActivities();
              }),
              child: const Text('获取明细失败，点击重试'),
            ),
          );
        }
        final rows = snapshot.requireData;
        if (rows.isEmpty) return const Center(child: Text('暂无已获学时的活动'));
        return ListView.builder(
          itemCount: rows.length,
          itemBuilder: (_, index) {
            final row = rows[index];
            return ListTile(
              title: Text(row.name ?? '活动'),
              subtitle: row.startTime == null ? null : Text(row.startTime!),
              trailing: Text('${row.hours} 学时'),
            );
          },
        );
      },
    ),
  );
}

class _PuPage extends StatefulWidget {
  const _PuPage();
  @override
  State<_PuPage> createState() => _PuPageState();
}

class _PuPageState extends State<_PuPage> {
  bool busy = false;
  bool practice = false;
  List<({String name, num hours})> practiceRows = [];
  Map<PuActivity, PuActivityStatus> rowStatuses = {};
  int revision = 0;
  PuActivityStatus? status;
  List<PuActivity> get personalRows => status == null
      ? [for (final group in _groups.values) ...group]
      : _groups[status] ?? [];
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
    if (mounted && signed) await _query();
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
              Text('PU 账号', style: Theme.of(sheet).textTheme.titleLarge),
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
    try {
      final deletion = _writes.then((_) => _storage.delete(key: _key));
      _writes = deletion.catchError((Object _) {});
      await deletion;
    } catch (_) {
      if (mounted) setState(() => message = '清除本机会话失败，请重试');
      return;
    }
    _session.value = null;
    detailRequests.clear();
    status = null;
    _hours.value = null;
    _groups = {};
    practiceRows = [];
    rowStatuses = {};
    puCalendarOverrides.clear();
    puCalendar.value = const [];
    if (mounted) {
      setState(() {
        rows = [];
        message = '';
        busy = false;
      });
    }
  }

  Future<void> _query() async {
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
      if (practice) {
        final (values, _) = await (
          _client.queries(_session.value!).practiceHours(),
          _refresh(),
        ).wait;
        if (mounted && id == revision) setState(() => practiceRows = values);
      } else {
        await _refreshAll();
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
      if (mounted && id == revision) setState(() => message = '获取 PU 数据失败，请重试');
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
            IconButton(
              tooltip: '刷新学时与当前列表',
              icon: busy
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        semanticsLabel: '正在刷新',
                      ),
                    )
                  : const Icon(Icons.refresh),
              onPressed: busy ? null : _query,
            ),
          if (signed)
            TextButton(
              onPressed: busy ? null : _accountSheet,
              child: const Text('PU 账号'),
            ),
        ],
      ),
      body: PullToRefresh(
        onRefresh: () async {
          if (signed && !busy) await _query();
        },
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          children: [
            if (!signed) ...[
              const Text(
                '在 PU 官方页面完成登录和短信验证。点击「使用此账号」后，应用会在本机安全存储会话，用于查询学时和同步课表。',
              ),
              TextButton(
                onPressed: busy ? null : _login,
                child: const Text('前往 PU 官方登录'),
              ),
            ] else ...[
              ValueListenableBuilder<PuHours?>(
                valueListenable: _hours,
                builder: (_, h, _) => Container(
                  padding: const EdgeInsets.all(18),
                  decoration: _cardDecoration(palette),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'PU 总学时',
                        style: TextStyle(color: palette.labelText),
                      ),
                      Text(
                        '${h?.total ?? "暂无数据"}',
                        style: Theme.of(context).textTheme.headlineMedium
                            ?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: palette.titleText,
                            ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '活动学时  ${h?.activity ?? "暂无数据"}　实践学时  ${h?.practice ?? "暂无数据"}',
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: SegmentedButton<bool>(
                  segments: const [
                    ButtonSegment(value: false, label: Text('活动学时')),
                    ButtonSegment(value: true, label: Text('实践学时')),
                  ],
                  selected: {practice},
                  onSelectionChanged: (selection) {
                    setState(() => practice = selection.single);
                    _query();
                  },
                ),
              ),
              if (practice) ...[
                for (final item in practiceRows)
                  Container(
                    margin: const EdgeInsets.only(top: 8),
                    decoration: _cardDecoration(palette),
                    child: ListTile(
                      dense: true,
                      title: Text(item.name),
                      trailing: Text('${item.hours} 学时'),
                    ),
                  ),
                if (!busy && message.isEmpty && practiceRows.isEmpty)
                  const Text('暂无实践记录'),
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
                              (row.category == null ||
                                  row.joinEndTime == null ||
                                  row.hours == null)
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
                      ),
                    ),
                  ),
                if (rows.isEmpty && !busy && message.isEmpty)
                  const Text('暂无活动'),
              ],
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
  });
  final PuActivity activity;
  final PuActivity? detail;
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
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: _cardDecoration(colors),
      child: DefaultTextStyle(
        style: theme.bodySmall!.copyWith(color: colors.labelText),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              activity.name ?? '活动',
              style: theme.titleMedium?.copyWith(color: colors.titleText),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (status case final value?) badge(value.label),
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
            const SizedBox(height: 10),
            Text(
              '报名时间　${_range(activity.joinStartTime ?? detail?.joinStartTime, detail?.joinEndTime ?? activity.joinEndTime)}',
            ),
            const SizedBox(height: 4),
            Text('活动时间　${_range(activity.startTime, activity.endTime)}'),
          ],
        ),
      ),
    );
  }
}
