import 'package:flutter/material.dart';

import '../../core/app_select.dart';
import '../../core/colors.dart';
import '../../core/radii.dart';
import '../../core/refresh/refresh_feedback.dart';
import '../../core/refresh/silent_refresh.dart';
import '../../core/time_format.dart';
import 'pu_api.dart';
import 'pu_controller.dart';
import 'pu_hours_metrics.dart';
import 'pu_models.dart';
import 'pu_theme.dart';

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
  PuHours? _summaryOnly;
  Future<void>? _pending;
  DateTime? _fetchedAt;
  bool _manualRefreshing = false;
  String? _error;
  bool practice = false;
  final _practiceRecords = <PuPractice, Future<List<PuPractice>>>{};

  bool _hydrateFromCache() {
    final controller = PuController.instance;
    if (!identical(widget.session, controller.session.value)) return false;
    final cachedHours = controller.hours.value;
    final cachedEarned = controller.earnedActivities;
    final cachedPractice = controller.practiceHours;
    if (cachedHours != null && cachedEarned != null && cachedPractice != null) {
      _records = (cachedHours, cachedEarned, cachedPractice);
      _summaryOnly = null;
      _fetchedAt = controller.hoursFetchedAt;
      return true;
    }
    if (cachedHours != null && _records == null) {
      _summaryOnly = cachedHours;
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    _hydrateFromCache();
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
        final fetchedAt = DateTime.now();
        if (!mounted) return;
        setState(() {
          _records = result;
          _summaryOnly = null;
          _fetchedAt = fetchedAt;
          _practiceRecords.clear();
        });
        final controller = PuController.instance;
        if (identical(widget.session, controller.session.value)) {
          controller.hours.value = result.$1;
          controller.earnedActivities = List.unmodifiable(result.$2);
          controller.practiceHours = List.unmodifiable(result.$3);
          controller.hoursFetchedAt = fetchedAt;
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
    final summaryOnly = _summaryOnly;
    return Scaffold(
      backgroundColor: palette.pageBg,
      appBar: AppBar(title: const Text('PU 学时明细')),
      body: records != null
          ? _details(records)
          : summaryOnly != null
          ? _summaryWithLoading(summaryOnly)
          : _loadingOrError(),
    );
  }

  Widget _loadingOrError() {
    final palette = AppPalette.of(context);
    final accent = puAccent(palette);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        _card(
          child: InkWell(
            onTap: _error == null ? null : () => _reload(manual: true),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
              child: Row(
                children: [
                  Icon(
                    _error == null
                        ? Icons.school_outlined
                        : Icons.error_outline,
                    color: _error == null ? accent : palette.danger,
                    size: 22,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _error == null ? '正在获取学时…' : '暂无学时数据',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: palette.titleText,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _error ?? '数据来自 PU。',
                          style: TextStyle(fontSize: 12, color: palette.hint),
                        ),
                      ],
                    ),
                  ),
                  if (_error != null)
                    TextButton(
                      onPressed: () => _reload(manual: true),
                      child: const Text('重试'),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _summaryWithLoading(PuHours hours) {
    final palette = AppPalette.of(context);
    final accent = puAccent(palette);
    return RefreshIndicator(
      onRefresh: _reload,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        children: [
          _overview(hours),
          const SizedBox(height: 12),
          _card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
              child: Row(
                children: [
                  Icon(
                    _error == null
                        ? Icons.school_outlined
                        : Icons.error_outline,
                    size: 18,
                    color: _error == null ? accent : palette.danger,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _error ?? '正在获取已获学时明细…',
                      style: TextStyle(fontSize: 13, color: palette.hint),
                    ),
                  ),
                  if (_error != null)
                    TextButton(
                      onPressed: () => _reload(manual: true),
                      style: TextButton.styleFrom(
                        minimumSize: Size.zero,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const Text('重试'),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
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
                borderRadius: BorderRadius.circular(AppRadii.of(context).card),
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
                        )
                      else
                        const SizedBox(height: 4),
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
    final accent = puAccent(palette);
    return _card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.school_outlined, size: 20, color: accent),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '学时概览',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: palette.titleText,
                    ),
                  ),
                ),
                if (_fetchedAt case final ts?) ...[
                  const SizedBox(width: 8),
                  Text(
                    formatShortTime(ts),
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                      fontSize: 11,
                      color: palette.hint,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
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
              Row(
                children: [
                  Expanded(
                    child: Text(
                      error,
                      style: TextStyle(fontSize: 11, color: palette.danger),
                    ),
                  ),
                  TextButton(
                    onPressed: () => _reload(manual: true),
                    style: TextButton.styleFrom(
                      minimumSize: Size.zero,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text('重试', style: TextStyle(fontSize: 12)),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _detailRow({
    required String title,
    String? subtitle,
    required num? hours,
    bool compactHours = false,
  }) {
    final palette = AppPalette.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.3,
                  fontWeight: FontWeight.w600,
                  color: palette.titleText,
                ),
              ),
              if (subtitle != null && subtitle.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    height: 1.25,
                    color: palette.hint,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 12),
        _hoursValue(hours, compact: compactHours),
      ],
    );
  }

  Widget _activityTile(PuActivity row) {
    final startTime = (row.startTime ?? '').trim();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      child: _detailRow(
        title: row.name ?? '活动',
        subtitle: startTime.isEmpty ? null : startTime,
        hours: row.hours,
      ),
    );
  }

  Widget _hoursValue(num? hours, {bool compact = false}) {
    final palette = AppPalette.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          '${hours ?? "--"}',
          style: TextStyle(
            fontSize: compact ? 15.5 : 17.5,
            height: 1.05,
            fontWeight: FontWeight.w700,
            color: palette.success,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        Text(
          '学时',
          style: TextStyle(fontSize: 10.5, height: 1.2, color: palette.success),
        ),
      ],
    );
  }

  Widget _practiceTitle(PuPractice item, {bool compactHours = false}) {
    final auditTime = (item.auditTime ?? '').trim();
    return _detailRow(
      title: item.name,
      subtitle: auditTime.isEmpty ? null : '审核时间　$auditTime',
      hours: item.hours,
      compactHours: compactHours,
    );
  }

  Widget _card({required Widget child}) => Material(
    color: AppPalette.of(context).surface,
    borderRadius: BorderRadius.circular(AppRadii.of(context).card),
    clipBehavior: Clip.antiAlias,
    child: child,
  );

  Widget _practiceDivider() =>
      Divider(height: 1, indent: 16, color: AppPalette.of(context).rowDivider);

  Widget _practiceTile(
    PuPractice item, {
    bool outer = false,
  }) => ListTileTheme.merge(
    minVerticalPadding: 0,
    child: ExpansionTile(
      tilePadding: EdgeInsets.symmetric(
        horizontal: 16,
        vertical: outer ? 10 : 9,
      ),
      childrenPadding: const EdgeInsets.only(left: 12),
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
          FutureBuilder<List<PuPractice>>(
            future: future,
            builder: (_, snap) {
              final palette = AppPalette.of(context);
              if (snap.hasError) {
                return InkWell(
                  onTap: () => setState(() {
                    _practiceRecords[item] = _api.practiceRecords(item);
                  }),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.error_outline,
                          size: 16,
                          color: palette.danger,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '获取失败，点击重试',
                          style: TextStyle(fontSize: 12, color: palette.danger),
                        ),
                      ],
                    ),
                  ),
                );
              }
              if (!snap.hasData) {
                return Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: puAccent(palette),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '正在加载明细…',
                        style: TextStyle(fontSize: 12, color: palette.hint),
                      ),
                    ],
                  ),
                );
              }
              if (snap.requireData.isEmpty) {
                return Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  child: Text(
                    '暂无已获实践学时明细',
                    style: TextStyle(fontSize: 12, color: palette.hint),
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
                        vertical: 10,
                      ),
                      child: _practiceTitle(snap.requireData[index]),
                    ),
                    if (index < snap.requireData.length - 1) _practiceDivider(),
                  ],
                ],
              );
            },
          ),
      ],
    ),
  );
}
