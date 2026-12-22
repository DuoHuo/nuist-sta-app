part of '../pu_page.dart';

/// Windows PU 个人活动列表与账号管理。
class WindowsPuPage extends _PuPageInput {
  const WindowsPuPage({super.key});

  @override
  State<WindowsPuPage> createState() => _WindowsPuPageViewState();
}

class _WindowsPuPageViewState extends _PuPageState<WindowsPuPage> {
  Widget _activity(PuActivity item) => _WindowsActivityCard(
    key: ValueKey(item),
    item: item,
    status: rowStatuses[item],
    onTap: () => _openActivity(item),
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
      body: WindowsDetail.split(
        context,
        available: signed,
        sidebar: WindowsDetail.summary(
          context,
          '第二课堂学时',
          ValueListenableBuilder(
            valueListenable: PuController.instance.hours,
            builder: (context, hours, _) => PuHoursMetrics(hours: hours),
          ),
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
                                (MediaQuery.textScalerOf(context).scale(14) /
                                        14)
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
                                    _activity(rows[index]),
                              );
                            }
                            return SliverList.builder(
                              itemCount: rows.length,
                              itemBuilder: (_, index) => Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: _activity(rows[index]),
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
      ),
    );
  }
}

/// 桌面网格和窄窗使用同一张活动卡，保留活动时间、地点和学时。
class _WindowsActivityCard extends StatelessWidget {
  const _WindowsActivityCard({
    super.key,
    required this.item,
    required this.status,
    required this.onTap,
  });
  final PuActivity item;
  final PuActivityStatus? status;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final hours = item.hours;
    final place = (item.address ?? '').trim();
    final range = formatPuActivityRange(item.startTime, item.endTime);
    Widget line(IconData icon, String text) => Row(
      children: [
        Icon(icon, size: 15, color: p.hint),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: p.labelText, fontSize: 12),
          ),
        ),
      ],
    );
    return Material(
      color: p.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: p.divider),
      ),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      item.name ?? '活动',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: p.titleText,
                        fontWeight: FontWeight.w600,
                        fontSize: 15,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(Icons.chevron_right, size: 18, color: p.chevron),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  if (status != null)
                    Text(
                      status!.label,
                      style: TextStyle(
                        color: puStatusStyle(p, status!).foreground,
                        fontSize: 12,
                      ),
                    ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      item.category ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: p.hint, fontSize: 12),
                    ),
                  ),
                  if (hours != null)
                    Text(
                      '$hours 学时',
                      style: TextStyle(color: puAccent(p), fontSize: 12),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              if (range.isNotEmpty) line(Icons.schedule, range),
              if (place.isNotEmpty) ...[
                const SizedBox(height: 4),
                line(Icons.place_outlined, place),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
