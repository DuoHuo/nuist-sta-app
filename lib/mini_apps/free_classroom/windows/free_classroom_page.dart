part of '../free_classroom_page.dart';

/// Windows 空教室查询页。
class WindowsFreeClassroomPage extends _FreeClassroomPageInput {
  const WindowsFreeClassroomPage({super.key});

  @override
  State<WindowsFreeClassroomPage> createState() =>
      _WindowsFreeClassroomPageViewState();
}

class _WindowsFreeClassroomPageViewState
    extends _FreeClassroomPageState<WindowsFreeClassroomPage> {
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
    final filters = _FilterCard(
      controller: c,
      onPickBuilding: _pickBuilding,
      onPickType: _pickType,
      onPickSeats: _pickSeats,
    );
    return WindowsDetail.split(
      context,
      available: true,
      sidebar: filters,
      body: RefreshIndicator(
        onRefresh: () => c.query(force: true),
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            if (!WindowsDetail.enabled(context))
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: filters,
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
              child: SizedBox(
                height: 24 + MediaQuery.paddingOf(context).bottom,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
