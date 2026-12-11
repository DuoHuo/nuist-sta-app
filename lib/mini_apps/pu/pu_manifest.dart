import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/app_manifest.dart';
import '../../core/colors.dart';
import '../../core/schedule/pu_calendar.dart';
import '../../core/pull_to_refresh.dart';
import '../../core/ui/app_bottom_sheet.dart';
import '../../core/navigation/app_navigation.dart';
import 'pu_models.dart';
import 'pu_web_client.dart';

const puManifest = AppManifest(
  id: 'pu',
  label: '第二课堂 PU',
  color: Colors.deepOrange,
  icon: Icons.school_outlined,
  showInHomeGrid: false,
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
Future<void> _load() => _initial ??= _restore();
Future<void> _restore() async {
  try {
    final raw = await _storage.read(key: _key);
    if (raw != null) {
      final json = jsonDecode(raw);
      _session.value = PuSession(json['token'], json['sid']);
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
  final groups = await _client.queries(session).myActivities();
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
Widget _card(BuildContext context) => FutureBuilder<void>(
  future: _load(),
  builder: (context, _) => ListenableBuilder(
    listenable: Listenable.merge([_session, _hours]),
    builder: (context, _) {
      final palette = AppPalette.of(context);
      return Material(
        color: palette.surface,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => AppNavigation.push(context, '/apps/pu'),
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
                        onPressed: () =>
                            AppNavigation.push(context, '/apps/pu'),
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
                    style: TextStyle(fontSize: 13, color: palette.labelText),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    },
  ),
);

class _PuPage extends StatefulWidget {
  const _PuPage();
  @override
  State<_PuPage> createState() => _PuPageState();
}

class _PuPageState extends State<_PuPage> {
  final account = TextEditingController(), password = TextEditingController();
  final smsCode = TextEditingController();
  PuSmsRequired? challenge;
  bool mine = true, busy = false, more = false;
  int page = 0, revision = 0;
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

  @override
  void dispose() {
    smsCode.dispose();
    account.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    setState(() {
      busy = true;
      message = '';
    });
    try {
      final current = challenge;
      final result = current == null
          ? await _client.login(account.text.trim(), password.text)
          : await _client.verify(current, smsCode.text.trim());
      if (!mounted) return;
      password.clear();
      if (result is! PuSession) {
        setState(() {
          challenge = result as PuSmsRequired;
          message = 'PU 要求短信验证';
        });
        return;
      }
      try {
        await _storage.write(
          key: _key,
          value: jsonEncode({'token': result.token, 'sid': result.schoolId}),
        );
      } catch (_) {
        if (mounted) setState(() => message = '本机未能保存会话');
      }
      challenge = null;
      smsCode.clear();
      _session.value = result;
      if (mounted) await _query();
    } catch (_) {
      if (mounted) setState(() => message = '登录失败，请检查网络和 PU 账号后重试');
    } finally {
      if (mounted) {
        password.clear();
        setState(() => busy = false);
      }
    }
  }

  Future<void> _sendCode() async {
    final current = challenge;
    if (current == null || busy) return;
    setState(() => busy = true);
    try {
      await _client.sendCode(current);
      if (mounted) setState(() => message = '验证码已发送');
    } catch (_) {
      if (mounted) setState(() => message = '验证码发送失败，请稍后重试');
    } finally {
      if (mounted) setState(() => busy = false);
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
      await _storage.delete(key: _key);
    } catch (_) {
      if (mounted) setState(() => message = '清除本机会话失败，请重试');
      return;
    }
    _session.value = null;
    detailRequests.clear();
    mine = true;
    status = null;
    _hours.value = null;
    _groups = {};
    puCalendar.value = const [];
    if (mounted) {
      setState(() {
        rows = [];
        message = '';
        busy = false;
        account.clear();
      });
    }
  }

  Future<void> _query({bool next = false}) async {
    final s = _session.value;
    if (s == null) return;
    final id = ++revision;
    final n = next ? page + 1 : 1;
    setState(() {
      busy = true;
      message = '';
      if (!next) {
        detailRequests.clear();
        rows = mine ? personalRows : [];
        more = false;
      }
    });
    final api = _client.queries(s);
    try {
      PuActivityPage? catalog;
      await Future.wait<void>([
        if (!mine)
          api.catalog(n).then((value) {
            catalog = value;
          }),
        if (!next) _refreshAll(),
      ]);
      if (!mounted || id != revision) return;
      final batch = catalog ?? PuActivityPage(personalRows, false);
      setState(() {
        rows = [if (next) ...rows, ...batch.items];
        more = batch.hasMore;
        page = n;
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
    return Scaffold(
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
          if (signed && !busy) await _query();
        },
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          children: [
            if (!signed) ...[
              const Text('南京信息工程大学 · PU 独立登录'),
              const Text(
                '账号、密码及按需输入的短信验证码仅发送至 PU 口袋校园。本机安全保存 PU 会话，密码和验证码仅用于本次验证。',
              ),
              const Text(
                '登录后，打开课表或刷新时会自动同步本人已通过报名的未开始活动。可在右上角「PU 账号」退出并清除本机会话和同步活动。',
              ),
              if (challenge == null)
                TextField(
                  controller: account,
                  decoration: const InputDecoration(labelText: 'PU 学号或手机号'),
                ),
              if (challenge == null)
                TextField(
                  controller: password,
                  obscureText: true,
                  enableSuggestions: false,
                  autocorrect: false,
                  decoration: const InputDecoration(labelText: 'PU 密码'),
                ),
              if (challenge != null) ...[
                TextField(
                  controller: smsCode,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: '短信验证码'),
                ),
                TextButton(
                  onPressed: busy ? null : _sendCode,
                  child: const Text('发送验证码'),
                ),
                TextButton(
                  onPressed: busy
                      ? null
                      : () => setState(() {
                          challenge = null;
                          smsCode.clear();
                          message = '';
                        }),
                  child: const Text('返回账号登录'),
                ),
              ],
              FilledButton(
                onPressed: busy ? null : _login,
                child: Text(challenge == null ? '同意并登录 PU' : '验证并登录'),
              ),
            ] else ...[
              ValueListenableBuilder<PuHours?>(
                valueListenable: _hours,
                builder: (_, h, _) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'PU 总学时  ${h?.total ?? "暂无数据"}',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    Text(
                      '活动学时  ${h?.activity ?? "暂无数据"}　实践学时  ${h?.practice ?? "暂无数据"}',
                    ),
                  ],
                ),
              ),
              Wrap(
                spacing: 8,
                children: [
                  for (final personal in [true, false])
                    ChoiceChip(
                      label: Text(personal ? '我的活动' : '活动列表'),
                      selected: mine == personal,
                      onSelected: (_) {
                        mine = personal;
                        _query();
                      },
                    ),
                ],
              ),
              if (mine)
                DropdownButton<PuActivityStatus>(
                  value: status,
                  hint: const Text('全部活动'),
                  items: [
                    const DropdownMenuItem<PuActivityStatus>(
                      child: Text('全部活动'),
                    ),
                    for (final s in PuActivityStatus.values)
                      DropdownMenuItem(value: s, child: Text(s.label)),
                  ],
                  onChanged: (v) {
                    setState(() {
                      status = v;
                      rows = personalRows;
                    });
                  },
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
                    builder: (_, snapshot) =>
                        _ActivityCard(activity: row, detail: snapshot.data),
                  ),
                ),
              if (rows.isEmpty && !busy && message.isEmpty) const Text('暂无活动'),
              if (!busy)
                TextButton(
                  onPressed: () => _query(next: more && message.isEmpty),
                  child: Text(more && message.isEmpty ? '加载更多' : '刷新'),
                ),
            ],
            if (busy) const LinearProgressIndicator(),
            if (message.isNotEmpty) Text(message),
          ],
        ),
      ),
    );
  }
}

class _ActivityCard extends StatelessWidget {
  const _ActivityCard({required this.activity, this.detail});
  final PuActivity activity;
  final PuActivity? detail;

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
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color.alphaBlend(
              colors.warning.withValues(alpha: .1),
              colors.surface,
            ),
            colors.surface,
          ],
        ),
      ),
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
