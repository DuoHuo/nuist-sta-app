part of '../free_classroom_page.dart';

/// 空教室查询页。
///
/// 整页是一个 CustomScrollView：
/// - 筛选卡（教学楼 → 日期 → 分区 / 楼层 → 类型 / 座位）随内容一起滚走；
/// - 时段表头钉在顶部：五个格子既是「查哪几节」的开关，也是下面每行五个
///   状态格的列标题；
/// - 教室列表分三段：所选时段全部空闲、部分空闲、全部占用，每段都能折叠，
///   全部占用的默认收着放在最底下；点一行看逐节详情。
class FreeClassroomPage extends _FreeClassroomPageInput {
  const FreeClassroomPage({super.key});

  @override
  State<FreeClassroomPage> createState() => _FreeClassroomPageViewState();
}

class _FreeClassroomPageViewState
    extends _FreeClassroomPageState<FreeClassroomPage> {
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final c = _controller;
        return Scaffold(
          backgroundColor: AppPalette.of(context).pageBg,
          appBar: AppBar(
            title: const Text('空教室'),
            actions: [
              if (c.portalBound && c.building != null)
                _RefreshAction(
                  loading: c.loading,
                  onPressed: () => c.query(force: true),
                ),
            ],
          ),
          body: c.portalBound
              ? _buildBody(context, c)
              : _PortalGuide(onTap: _goBindPortal),
        );
      },
    );
  }

  Widget _buildBody(BuildContext context, FreeClassroomController c) {
    final day = c.result;
    final matches = c.matches();
    final available = matches.where((m) => !m.fullyBusy).length;
    // 表头和每行的状态格宽度：屏幕越宽格子越大，但教室名那列至少留够。
    final rowWidth = MediaQuery.sizeOf(context).width - 32 - 24;
    final n = day?.groups.length ?? 5;
    final cellWidth = ((rowWidth - _kNameMinWidth - _kCellGap * (n - 1)) / n)
        .clamp(28.0, 40.0);
    return RefreshIndicator(
      onRefresh: () => c.query(force: true),
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: _FilterCard(
                controller: c,
                onPickBuilding: _pickBuilding,
                onPickType: _pickType,
                onPickSeats: _pickSeats,
              ),
            ),
          ),
          if (day == null)
            SliverFillRemaining(
              hasScrollBody: false,
              child: _StateView(controller: c, onPickBuilding: _pickBuilding),
            )
          else ...[
            const SliverToBoxAdapter(child: SizedBox(height: 12)),
            SliverPersistentHeader(
              pinned: true,
              delegate: _PeriodHeaderDelegate(
                controller: c,
                day: day,
                matched: available,
                cellWidth: cellWidth,
              ),
            ),
            if (matches.isEmpty)
              SliverToBoxAdapter(child: _EmptyResult(day: day))
            else
              _RoomList(
                controller: c,
                day: day,
                matches: matches,
                cellWidth: cellWidth,
                collapsed: _collapsed,
                onToggleSection: _toggleSection,
                onRoomTap: (room) => _showRoomDetail(room, day),
              ),
            const SliverToBoxAdapter(child: _Footer()),
          ],
          SliverToBoxAdapter(
            child: SizedBox(height: 24 + MediaQuery.paddingOf(context).bottom),
          ),
        ],
      ),
    );
  }
}
