part of '../electricity_page.dart';

/// Windows 电费详情页：状态头 → 更换宿舍（原地展开三级下拉）→ 历史图表 → 周期 KPI → 历史明细表。
class WindowsElectricityPage extends _ElectricityPageInput {
  const WindowsElectricityPage({super.key, super.controller});

  @override
  State<WindowsElectricityPage> createState() =>
      _WindowsElectricityPageViewState();
}

class _WindowsElectricityPageViewState
    extends _ElectricityPageState<WindowsElectricityPage> {
  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Scaffold(
      backgroundColor: palette.pageBg,
      appBar: AppBar(title: const Text('宿舍电费')),
      body: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          final c = _controller;
          return WindowsDetail.split(
            context,
            available: true,
            sidebar: _StatusHeader(controller: c, onRefresh: _handleRefresh),
            body: PullToRefresh(
              enabled: c.portalBound && c.room != null,
              onRefresh: _handleRefresh,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(
                  16,
                  12,
                  16,
                  24 + MediaQuery.paddingOf(context).bottom,
                ),
                children: [
                  if (!WindowsDetail.enabled(context)) ...[
                    _StatusHeader(controller: c, onRefresh: _handleRefresh),
                    const SizedBox(height: 12),
                  ],
                  _Card(
                    child: Column(
                      children: [
                        _ActionRow(
                          icon: Icons.home_outlined,
                          label: c.room == null ? '绑定宿舍' : '更换宿舍',
                          hint: '从区域、楼栋、房间列表中选择',
                          expanded: _pickerOpen,
                          onTap: () =>
                              setState(() => _pickerOpen = !_pickerOpen),
                        ),
                        _Expandable(
                          expanded: _pickerOpen,
                          child: Column(
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(left: 16),
                                child: Divider(
                                  height: 1,
                                  color: palette.rowDivider,
                                ),
                              ),
                              RoomPickerPanel(
                                // 换 key 让每次展开都重新拉列表、重新预选。
                                key: ValueKey(_pickerOpen),
                                initial: c.room,
                                onSave: _saveRoom,
                                onCancel: () =>
                                    setState(() => _pickerOpen = false),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (c.room != null) ...[
                    const SizedBox(height: 12),
                    if (!_historyLoaded)
                      const _Card(
                        child: SizedBox(
                          height: 168,
                          child: Center(
                            child: SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          ),
                        ),
                      )
                    else
                      Builder(
                        builder: (context) {
                          final analysis = analyzeElectricityHistory(
                            _readings,
                            range: _range,
                            periodOffset: _periodOffset,
                          );
                          final effectiveSelected = analysis
                              .rowForDate(_selectedDate)
                              ?.date;
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _Card(
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    12,
                                    16,
                                    14,
                                  ),
                                  child: ElectricityHistoryChart(
                                    analysis: analysis,
                                    mode: _chartMode,
                                    onModeChanged: _onModeChanged,
                                    onRangeChanged: _onRangeChanged,
                                    onPrevPeriod: _onPrevPeriod,
                                    onNextPeriod: _onNextPeriod,
                                    selectedDate: effectiveSelected,
                                    onSelectDate: _onSelectDate,
                                  ),
                                ),
                              ),
                              if (analysis.summary.totalHistoryCount > 0) ...[
                                const SizedBox(height: 12),
                                ElectricityStatsSection(
                                  analysis: analysis,
                                  selectedDate: effectiveSelected,
                                  onSelectDate: _onSelectDate,
                                ),
                              ],
                            ],
                          );
                        },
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
}
