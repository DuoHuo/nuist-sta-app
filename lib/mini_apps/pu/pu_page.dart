import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/material.dart';

import '../../core/refresh/refresh_feedback.dart';
import '../../core/colors.dart';
import '../../core/app_snack_bar.dart';
import '../../core/navigation/app_navigation.dart';
import 'pu_controller.dart';
import 'pu_models.dart';
import '../../core/pull_to_refresh.dart';
import '../../core/refresh/silent_refresh.dart';
import '../../core/schedule/pu_calendar.dart';
import '../../core/ui/app_bottom_sheet.dart';
import '../../core/ui/miuix_dialog.dart';
import 'pu_login_page.dart';
import 'pu_activity_sheet.dart';
import 'pu_store.dart';

/// PU 个人活动列表与账号管理。
class PuPage extends StatefulWidget {
  const PuPage({super.key});
  @override
  State<PuPage> createState() => _PuPageState();
}

class _PuPageState extends State<PuPage> {
  bool busy = false;
  Map<PuActivity, PuActivityStatus> rowStatuses = {};
  int revision = 0;
  PuActivityStatus? status;
  List<PuActivity> get personalRows =>
      (status == null
            ? [
                for (final group in PuController.instance.groups.values)
                  ...group,
              ]
            : [...?PuController.instance.groups[status]])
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
    await PuController.instance.ensureStarted();
    if (!mounted) return;
    setState(() {});
    if (PuController.instance.session.value != null) {
      await _query();
    } else {
      await _login();
      if (mounted && PuController.instance.session.value == null) {
        AppNavigation.pop(context);
      }
    }
  }

  Future<void> _login() async {
    if (busy) return;
    final signed = await openPuLogin(context, showNotice: false);
    if (mounted && signed) {
      setState(() {
        rows = personalRows;
        rowStatuses = {
          for (final g in PuController.instance.groups.entries)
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
    PuController.instance.loggingOut = true;
    setState(() => busy = true);
    var siteCleared = true;
    try {
      final deletion = PuController.instance.writes.then((_) async {
        if (Platform.isAndroid) {
          try {
            await const MethodChannel('nuist/pu_site')
                .invokeMethod<void>('clear');
          } on PlatformException {
            siteCleared = false;
          }
        }
        await PuStore.clear();
      });
      PuController.instance.writes = deletion.catchError((Object _) {});
      await deletion;
    } catch (_) {
      PuController.instance.loggingOut = false;
      if (mounted) {
        setState(() {
          busy = false;
          message = '清除本机会话失败，请重试';
        });
      }
      return;
    }
    PuController.instance.session.value = null;
    PuController.instance.loggingOut = false;
    PuController.instance.lastActivitySync = null;
    detailRequests.clear();
    status = null;
    PuController.instance.hours.value = null;
    PuController.instance.groups = {};
    rowStatuses = {};
    await applyPuCalendarEntries?.call(const []);
    if (mounted) {
      if (!siteCleared) {
        ScaffoldMessenger.of(context).showSnackBar(
          AppSnackBar(
            tone: AppSnackBarTone.warning,
            content: const Text(
              '已退出应用内 PU 账号。系统 WebView 未能清理 PU 网页登录状态，请在官网退出。',
            ),
          ),
        );
      }
      AppNavigation.pop(context);
    }
  }

  Future<void> _query({bool manual = false}) async {
    if (PuController.instance.session.value == null) return;
    final id = ++revision;
    setState(() {
      busy = true;
      message = '';
      detailRequests.clear();
      rows = personalRows;
      rowStatuses = {
        for (final g in PuController.instance.groups.entries)
          for (final r in g.value) r: g.key,
      };
    });
    try {
      final ok = await SilentRefresh.run(
        'pu.activities',
        action: PuController.instance.syncActivities,
        userInitiated: manual,
        rethrowNonNetwork: false,
      );
      if (!mounted || id != revision) return;
      if (ok && manual) showRefreshSuccess(context);
      if (!ok && manual) {
        setState(() => message = '获取 PU 数据失败，请重试');
      }
      setState(() {
        rows = personalRows;
        rowStatuses = {
          for (final g in PuController.instance.groups.entries)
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

  Widget _activity(PuActivity row, {required bool grid}) =>
      FutureBuilder<PuActivity>(
        key: ValueKey(row),
        future: row.id != null && (row.category == null || row.hours == null)
            ? detailRequests.putIfAbsent(
                row.id!,
                () => PuController.instance.client
                    .queries(PuController.instance.session.value!)
                    .activityDetail(row.id!),
              )
            : null,
        builder: (_, snapshot) => _ActivityCard(
          activity: row,
          grid: grid,
          detail: snapshot.data,
          status: rowStatuses[row],
          onTap: () => showPuActivityDetails(
            context,
            PuController.instance.session.value!,
            row,
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final signed = PuController.instance.session.value != null;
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
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.all(16),
              sliver: SliverMainAxisGroup(
                slivers: [
                  if (signed) ...[
                    SliverToBoxAdapter(
                      child: Align(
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
                                  const MiuixOptionItem(
                                    value: -1,
                                    label: '全部活动',
                                  ),
                                  for (final s in PuActivityStatus.values)
                                    MiuixOptionItem(
                                      value: s.index,
                                      label: s.label,
                                    ),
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
                    ),
                    if (AppNavigationScope.desktopOf(context))
                      SliverLayoutBuilder(
                        builder: (context, constraints) {
                          const gap = 12.0;
                          final scale =
                              (MediaQuery.textScalerOf(context).scale(14) / 14)
                                  .clamp(1.0, double.infinity);
                          final columns =
                              ((constraints.crossAxisExtent + gap) /
                                      (332 * scale + gap))
                                  .floor()
                                  .clamp(1, 4);
                          return SliverGrid.builder(
                            gridDelegate:
                                SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: columns,
                                  crossAxisSpacing: gap,
                                  mainAxisSpacing: gap,
                                  mainAxisExtent: 64 + 124 * scale,
                                ),
                            itemCount: rows.length,
                            itemBuilder: (_, index) =>
                                _activity(rows[index], grid: true),
                          );
                        },
                      )
                    else
                      SliverList.builder(
                        itemCount: rows.length,
                        itemBuilder: (_, index) =>
                            _activity(rows[index], grid: false),
                      ),
                    if (rows.isEmpty && !busy && message.isEmpty)
                      const SliverToBoxAdapter(child: Text('暂无活动')),
                  ],
                  if (busy)
                    const SliverToBoxAdapter(child: LinearProgressIndicator()),
                  if (message.isNotEmpty)
                    SliverToBoxAdapter(child: Text(message)),
                ],
              ),
            ),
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
    required this.grid,
    required this.status,
    this.detail,
    required this.onTap,
  });
  final PuActivity activity;
  final bool grid;
  final PuActivity? detail;
  final VoidCallback onTap;
  final PuActivityStatus? status;

  Widget _gridCard(AppPalette colors, TextTheme theme) {
    final tone = switch (status) {
      PuActivityStatus.pending => colors.warning,
      PuActivityStatus.upcoming => colors.accent,
      PuActivityStatus.ongoing => colors.success,
      PuActivityStatus.ended ||
      PuActivityStatus.completed ||
      null => colors.hint,
    };
    final name = activity.name ?? '活动';
    final category = activity.category ?? detail?.category;
    final address = activity.address?.trim() ?? '';
    final label = theme.bodySmall?.copyWith(color: colors.labelText);
    Widget line(IconData icon, String text) => Row(
      children: [
        Icon(icon, size: 16, color: colors.labelText),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: label,
          ),
        ),
      ],
    );
    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: colors.divider),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        hoverColor: colors.accent.withValues(alpha: .07),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      name,
                      style: theme.titleMedium?.copyWith(
                        color: colors.titleText,
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (status case final value?) ...[
                    const SizedBox(width: 8),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: tone.withValues(alpha: .14),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.circle, size: 8, color: tone),
                            const SizedBox(width: 5),
                            Text(
                              value.label,
                              style: theme.labelMedium?.copyWith(
                                color: colors.titleText,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              Text(
                [
                  ?category,
                  'PU 学时  ${activity.hours ?? detail?.hours ?? '暂无数据'}',
                ].join('   ·   '),
                style: label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const Spacer(),
              if (address.isNotEmpty) ...[
                line(Icons.location_on_outlined, address),
                const SizedBox(height: 6),
              ],
              line(Icons.schedule_outlined, activity.compactTimeRange),
            ],
          ),
        ),
      ),
    );
  }

  String _range(String? start, String? end) =>
      '${start ?? "待定"} ～ ${end ?? "待定"}';

  @override
  Widget build(BuildContext context) {
    final colors = AppPalette.of(context);
    final theme = Theme.of(context).textTheme;
    if (grid) return _gridCard(colors, theme);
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
