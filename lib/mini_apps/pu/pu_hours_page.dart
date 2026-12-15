import 'package:flutter/material.dart';

import '../../core/refresh/refresh_feedback.dart';
import '../../core/colors.dart';
import 'pu_controller.dart';
import 'pu_models.dart';
import '../../core/time_format.dart';
import '../../core/app_select.dart';
import '../../core/refresh/silent_refresh.dart';
import 'pu_api.dart';
import 'pu_hours_metrics.dart';

/// PU 已获活动与实践学时明细。
class PuHoursPage extends StatefulWidget {
  const PuHoursPage({super.key, required this.session, this.api});

  /// 当前账号的查询接口，宿主可注入独立数据源。
  final PuApi? api;

  /// 当前已登录的 PU 会话。
  final PuSession session;
  @override
  State<PuHoursPage> createState() => _PuHoursPageState();
}

class _PuHoursPageState extends State<PuHoursPage> {
  late final _api =
      widget.api ?? PuController.instance.client.queries(widget.session);
  (PuHours, List<PuActivity>, List<PuPractice>)? _records;
  Future<void>? _pending;
  DateTime? _fetchedAt;
  bool _manualRefreshing = false;
  String? _error;
  bool practice = false;

  @override
  void initState() {
    super.initState();
    _reload(manual: false);
  }

  Future<void> _reload({bool manual = true}) {
    if (_pending case final pending?) return pending;
    setState(() {
      _manualRefreshing = manual;
      _error = null;
    });
    final pending = _fetch(manual: manual);
    _pending = pending;
    return pending.whenComplete(() => _pending = null);
  }

  Future<void> _fetch({required bool manual}) async {
    final ok = await SilentRefresh.run(
      'pu.hours',
      userInitiated: manual,
      rethrowNonNetwork: false,
      action: () async {
        final result = await (
          _api.totalHours(),
          _api.earnedActivities(),
          _api.practiceHours(),
        ).wait;
        if (!mounted) return;
        setState(() {
          _records = result;
          _fetchedAt = DateTime.now();
          _practiceRecords.clear();
        });
        final controller = PuController.instance;
        if (identical(widget.session, controller.session.value)) {
          controller.hours.value = result.$1;
          await controller.saveCache();
        }
      },
    );
    if (!mounted) return;
    if (manual && ok) showRefreshSuccess(context);
    setState(() {
      _manualRefreshing = false;
      if (!ok) _error = '刷新失败，请稍后再试';
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final records = _records;
    return Scaffold(
      backgroundColor: palette.pageBg,
      appBar: AppBar(title: const Text('PU 学时明细')),
      body: records == null
          ? ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              children: [
                _card(
                  child: ListTile(
                    leading: Icon(
                      Icons.school_outlined,
                      color: _error == null
                          ? Colors.deepOrange
                          : palette.danger,
                    ),
                    title: Text(_error == null ? '正在获取学时…' : '暂无学时数据'),
                    subtitle: Text(_error ?? '数据来自 PU。'),
                    onTap: _error == null ? null : _reload,
                  ),
                ),
              ],
            )
          : _details(records),
    );
  }

  Widget _details((PuHours, List<PuActivity>, List<PuPractice>) records) {
    final (hours, earned, types) = records;
    final palette = AppPalette.of(context);
    return RefreshIndicator(
      onRefresh: _reload,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            sliver: SliverToBoxAdapter(
              child: Column(
                children: [
                  _overview(hours),
                  const SizedBox(height: 12),
                  AppSelectField<bool>(
                    label: '学时类型',
                    showLabel: true,
                    value: practice,
                    options: const [
                      AppSelectOption(value: false, label: '活动学时'),
                      AppSelectOption(value: true, label: '实践学时'),
                    ],
                    onChanged: (value) => setState(() => practice = value),
                  ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              16,
              0,
              16,
              24 + MediaQuery.paddingOf(context).bottom,
            ),
            sliver: DecoratedSliver(
              decoration: BoxDecoration(
                color: palette.surface,
                borderRadius: BorderRadius.circular(12),
              ),
              sliver: SliverList.builder(
                itemCount:
                    1 +
                    (practice ? types.length : earned.length) +
                    ((practice ? types.isEmpty : earned.isEmpty) ? 1 : 0),
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                      child: Text(
                        '已获学时明细',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: palette.titleText,
                        ),
                      ),
                    );
                  }
                  if (practice ? types.isEmpty : earned.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        practice ? '暂无已获实践学时明细' : '暂无已获学时的活动',
                        style: TextStyle(fontSize: 12, color: palette.hint),
                      ),
                    );
                  }
                  final last =
                      index == (practice ? types.length : earned.length);
                  return Column(
                    children: [
                      if (practice)
                        _practiceTile(types[index - 1], outer: true)
                      else
                        _activityTile(earned[index - 1]),
                      if (!last)
                        Divider(
                          height: 1,
                          indent: 16,
                          color: palette.rowDivider,
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _overview(PuHours hours) {
    final palette = AppPalette.of(context);
    return _card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.school_outlined,
                  size: 20,
                  color: Colors.deepOrange,
                ),
                const SizedBox(width: 6),
                Text(
                  '学时概览',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: palette.titleText,
                  ),
                ),
                const Spacer(),
                Text(
                  formatShortTime(_fetchedAt!),
                  style: TextStyle(fontSize: 11, color: palette.hint),
                ),
                SizedBox(
                  width: 32,
                  height: 32,
                  child: _manualRefreshing
                      ? const Center(
                          child: SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      : IconButton(
                          tooltip: '刷新学时明细',
                          padding: EdgeInsets.zero,
                          iconSize: 18,
                          color: palette.accent,
                          icon: const Icon(Icons.refresh),
                          onPressed: _reload,
                        ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            PuHoursMetrics(hours: hours),
            if (_error case final error?) ...[
              const SizedBox(height: 10),
              Text(
                error,
                style: TextStyle(
                  fontSize: 11,
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _activityTile(PuActivity row) {
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  row.name ?? '活动',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: palette.titleText,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  row.startTime ?? '',
                  style: TextStyle(
                    fontSize: 11,
                    color: palette.hint,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          _hoursValue(row.hours),
        ],
      ),
    );
  }

  Widget _hoursValue(num? hours, {bool compact = false}) {
    final palette = AppPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          '${hours ?? "--"}',
          style: TextStyle(
            fontSize: compact ? 16 : 20,
            fontWeight: FontWeight.w700,
            color: palette.success,
          ),
        ),
        Text('学时', style: TextStyle(fontSize: 11, color: palette.success)),
      ],
    );
  }

  Widget _practiceTitle(PuPractice item, {bool compactHours = false}) {
    final palette = AppPalette.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: palette.titleText,
                ),
              ),
              if (item.auditTime?.isNotEmpty ?? false) ...[
                const SizedBox(height: 4),
                Text(
                  '审核时间　${item.auditTime}',
                  style: TextStyle(
                    fontSize: 11,
                    color: palette.hint,
                    height: 1.4,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 12),
        _hoursValue(item.hours, compact: compactHours),
      ],
    );
  }

  Widget _card({required Widget child}) => Material(
    color: AppPalette.of(context).surface,
    borderRadius: BorderRadius.circular(12),
    clipBehavior: Clip.antiAlias,
    child: child,
  );

  final _practiceRecords = <PuPractice, Future<List<PuPractice>>>{};
  Widget _practiceDivider() =>
      Divider(height: 1, indent: 16, color: AppPalette.of(context).rowDivider);

  Widget _practiceTile(PuPractice item, {bool outer = false}) =>
      ListTileTheme.merge(
        minVerticalPadding: 0,
        child: ExpansionTile(
          tilePadding: EdgeInsets.symmetric(
            horizontal: 16,
            vertical: outer ? 6 : 8,
          ),
          childrenPadding: const EdgeInsets.only(left: 16),
          expandedAlignment: Alignment.topLeft,
          expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
          minTileHeight: 0,
          shape: const Border(),
          collapsedShape: const Border(),
          iconColor: AppPalette.of(context).chevron,
          collapsedIconColor: AppPalette.of(context).chevron,
          title: _practiceTitle(item, compactHours: outer),
          onExpansionChanged: (open) {
            if (open &&
                item.children.isEmpty &&
                !_practiceRecords.containsKey(item)) {
              setState(() {
                _practiceRecords[item] = _api.practiceRecords(item);
              });
            }
          },
          children: [
            if (item.children.isNotEmpty) _practiceDivider(),
            for (var index = 0; index < item.children.length; index++) ...[
              _practiceTile(item.children[index]),
              if (index < item.children.length - 1) _practiceDivider(),
            ],
            if (_practiceRecords[item] case final future?)
              FutureBuilder(
                future: future,
                builder: (_, snap) {
                  if (snap.hasError) {
                    return TextButton(
                      onPressed: () => setState(() {
                        _practiceRecords[item] = _api.practiceRecords(item);
                      }),
                      child: const Text('获取失败，点击重试'),
                    );
                  }
                  if (!snap.hasData) return const LinearProgressIndicator();
                  if (snap.requireData.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      child: Text(
                        '暂无已获实践学时明细',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppPalette.of(context).hint,
                        ),
                      ),
                    );
                  }
                  return Column(
                    children: [
                      _practiceDivider(),
                      for (
                        var index = 0;
                        index < snap.requireData.length;
                        index++
                      ) ...[
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 8,
                          ),
                          child: _practiceTitle(snap.requireData[index]),
                        ),
                        if (index < snap.requireData.length - 1)
                          _practiceDivider(),
                      ],
                    ],
                  );
                },
              ),
          ],
        ),
      );
}
