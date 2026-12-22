part of '../pu_page.dart';

/// PU 个人活动列表与账号管理。
class PuPage extends _PuPageInput {
  const PuPage({super.key});

  @override
  State<PuPage> createState() => _PuPageViewState();
}

class _PuPageViewState extends _PuPageState<PuPage> {
  Widget _activity(PuActivity row, {required bool grid}) => _ActivityCard(
    key: ValueKey(row),
    activity: row,
    grid: grid,
    status: rowStatuses[row],
    onTap: () => _openActivity(row),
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
            IconButton(
              tooltip: 'PU 账号与设置',
              icon: const Icon(Icons.manage_accounts_outlined),
              onPressed: busy ? null : _accountSheet,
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
              padding: EdgeInsets.fromLTRB(
                16,
                12,
                16,
                24 + MediaQuery.paddingOf(context).bottom,
              ),
              sliver: SliverMainAxisGroup(
                slivers: [
                  if (signed) ...[
                    SliverToBoxAdapter(child: _buildFilterRow(palette)),
                    const SliverToBoxAdapter(child: SizedBox(height: 8)),
                    if (busy && rows.isEmpty)
                      SliverToBoxAdapter(
                        child: _stateCard(
                          palette,
                          iconWidget: SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: puAccent(palette),
                            ),
                          ),
                          title: '正在获取活动列表…',
                          subtitle: '数据来自第二课堂 PU',
                        ),
                      )
                    else if (message.isNotEmpty && rows.isEmpty)
                      SliverToBoxAdapter(
                        child: _stateCard(
                          palette,
                          iconWidget: Icon(
                            Icons.error_outline,
                            size: 20,
                            color: palette.danger,
                          ),
                          title: '加载失败',
                          subtitle: message,
                          actionLabel: '重试',
                          onAction: () => _query(manual: true),
                        ),
                      )
                    else if (rows.isEmpty)
                      SliverToBoxAdapter(
                        child: _stateCard(
                          palette,
                          iconWidget: Icon(
                            Icons.inbox_outlined,
                            size: 20,
                            color: palette.hint,
                          ),
                          title: status == null
                              ? '暂无活动'
                              : '暂无${status!.label}的活动',
                          subtitle: '下拉可刷新最新活动记录',
                        ),
                      )
                    else ...[
                      if (message.isNotEmpty)
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: _stateCard(
                              palette,
                              iconWidget: Icon(
                                Icons.error_outline,
                                size: 18,
                                color: palette.danger,
                              ),
                              title: message,
                              actionLabel: '重试',
                              onAction: () => _query(manual: true),
                            ),
                          ),
                        ),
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
                          if (constraints.crossAxisExtent >= 680 &&
                              columns >= 2) {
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
                          }
                          return SliverList.builder(
                            itemCount: rows.length,
                            itemBuilder: (_, index) => Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: _activity(rows[index], grid: false),
                            ),
                          );
                        },
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActivityCard extends StatelessWidget {
  const _ActivityCard({
    super.key,
    required this.activity,
    this.grid = false,
    required this.status,
    required this.onTap,
  });

  final PuActivity activity;
  final bool grid;
  final PuActivityStatus? status;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    if (grid) {
      return PuDesktopGridCard(
        activity: activity,
        status: status,
        onTap: onTap,
      );
    }
    final palette = AppPalette.of(context);
    final accent = puAccent(palette);
    final category = activity.category;
    final hours = activity.hours;
    final address = (activity.address ?? '').trim();
    final hasMetaRow = category != null || address.isNotEmpty;

    Widget statusBadge(PuActivityStatus value) {
      final style = puStatusStyle(palette, value);
      return DecoratedBox(
        decoration: BoxDecoration(
          color: style.background,
          borderRadius: BorderRadius.circular(5),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Text(
            value.label,
            style: TextStyle(
              fontSize: 11,
              height: 1.15,
              color: style.foreground,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      );
    }

    Widget categoryBadge(String label) {
      final style = puCategoryStyle(palette);
      return DecoratedBox(
        decoration: BoxDecoration(
          color: style.background,
          borderRadius: BorderRadius.circular(5),
          border: Border.all(color: style.border, width: 0.6),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              height: 1.15,
              color: style.foreground,
            ),
          ),
        ),
      );
    }

    return Material(
      color: palette.surface,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      activity.name ?? '活动',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        color: palette.titleText,
                        fontWeight: FontWeight.w600,
                        height: 1.25,
                      ),
                    ),
                  ),
                  if (status case final value?) ...[
                    const SizedBox(width: 8),
                    statusBadge(value),
                  ],
                ],
              ),
              const SizedBox(height: 5),
              Row(
                children: [
                  Icon(Icons.schedule_outlined, size: 13, color: palette.hint),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      formatPuActivityRange(
                        activity.startTime,
                        activity.endTime,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.2,
                        color: palette.hint,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  if (hours != null) ...[
                    const SizedBox(width: 8),
                    Text(
                      '$hours 学时',
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.2,
                        fontWeight: FontWeight.w600,
                        color: accent,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ],
              ),
              if (hasMetaRow) ...[
                const SizedBox(height: 4),
                Row(
                  children: [
                    if (category != null) categoryBadge(category),
                    if (category != null && address.isNotEmpty)
                      const SizedBox(width: 6),
                    if (address.isNotEmpty) ...[
                      Icon(
                        Icons.location_on_outlined,
                        size: 13,
                        color: palette.hint,
                      ),
                      const SizedBox(width: 3),
                      Expanded(
                        child: Text(
                          address,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            height: 1.2,
                            color: palette.labelText,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
