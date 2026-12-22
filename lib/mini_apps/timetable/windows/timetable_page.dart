part of '../timetable_page.dart';

/// Windows 课表周视图主页：顶栏 + PageView 翻周 + 网格。
class WindowsTimetablePage extends _TimetablePageInput {
  const WindowsTimetablePage({
    super.key,
    super.focusTomorrow,
    super.focusTomorrowToken,
    super.focusNextWeek,
    super.openWidgetSettings,
    super.widgetLaunchRequest,
    super.focusEvent,
    super.weather,
  });

  @override
  State<WindowsTimetablePage> createState() => _WindowsTimetablePageViewState();
}

class _WindowsTimetablePageViewState
    extends _TimetablePageState<WindowsTimetablePage> {
  void _openSettings() {
    Navigator.of(context).push(
      AppPageRoute<void>(
        builder: (_) => WindowsTimetableSettingsPage(controller: _controller),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (AppNavigation.isVisibleOf(context) &&
        (ModalRoute.isCurrentOf(context) ?? true)) {
      _queuePendingChangeAlert();
    }
    final colors = TimetableTheme.colorsOf(context);
    final scaffold = ValueListenableBuilder<TimetableHostState>(
      valueListenable: _host.hostStateListenable,
      builder: (context, hostState, _) {
        final active = _controller;
        final isViewingPrimary = identical(active, _host);
        final topBarListenable = Listenable.merge([
          active.viewingWeekListenable,
          active.syncStateListenable,
          active.scheduleViewListenable,
          _showSyncSuccess,
          if (!isViewingPrimary) _host.syncStateListenable,
        ]);
        final emptyStateListenable = Listenable.merge([
          active.syncStateListenable,
          if (!isViewingPrimary) _host.syncStateListenable,
        ]);
        final pageScaffold = Scaffold(
          // 输入只出现在弹层，键盘升降时保持背景课表的尺寸，避免重排整个周视图。
          resizeToAvoidBottomInset: false,
          backgroundColor: Colors.transparent,
          // 周视图延伸到导航栏下方，底部避让由网格滚动区的末尾留白负责。
          body: SafeArea(
            bottom: false,
            child: !_ready || _pageController == null
                ? const Center(child: CircularProgressIndicator())
                : Column(
                    children: [
                      ListenableBuilder(
                        listenable: topBarListenable,
                        builder: (context, _) {
                          final scheduleLabel =
                              hostState.viewingScheduleName ??
                              active.settings.scheduleName;
                          return _WindowsTopBar(
                            onStepWeek: _stepWeek,
                            totalWeeks: _totalWeeks,
                            week: active.viewingWeek,
                            isCurrent: active.isViewingCurrentWeek,
                            endedCurrentWeek: _termEnded
                                ? active.currentWeek
                                : null,
                            dateLabel: _dateLabel(),
                            scheduleLabel: scheduleLabel,
                            weekPending: active.weekPending,
                            onWeekTap: _openWeekAndSchedulePopup,
                            onSwitchSchedule: _openWeekAndSchedulePopup,
                            weekSelectorOpen: _weekStripOpen,
                            // §14.1：「+」三选一（课程 / 考试 / 其他）；「课程」仍是原手动课表单。
                            onAdd: (buttonContext) => _runWithLocalOverlay(
                              () => showAddEntrySheet(
                                buttonContext,
                                controller: active,
                              ),
                            ),
                            onSync: _manualSync,
                            syncing:
                                active.manualSyncing ||
                                _host.manualSyncing ||
                                active.syncStatus ==
                                    TimetableSyncStatus.syncing ||
                                (hostState.isViewingPrimary &&
                                    _host.syncStatus ==
                                        TimetableSyncStatus.syncing),
                            syncSuccess:
                                isViewingPrimary && _showSyncSuccess.value,
                            syncError: _showSyncErrorDot,
                            onSettings: _openSettings,
                            onExport: _openExport,
                          );
                        },
                      ),
                      Expanded(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            ValueListenableBuilder<TimetableScheduleViewState>(
                              valueListenable: active.scheduleViewListenable,
                              builder: (context, viewState, _) {
                                // 只有日程（考试 / 其他）没有课程时也显示周视图。
                                if (viewState.hasCourses ||
                                    viewState.hasScheduleEvents) {
                                  return _buildWeekPager();
                                }
                                return ListenableBuilder(
                                  listenable: emptyStateListenable,
                                  builder: (context, _) => _EmptyState(
                                    loggedIn: _host.portalBound,
                                    loading: active.loading || _host.loading,
                                    isImported: hostState.viewingIsImported,
                                    hasOtherSchedules:
                                        hostState.scheduleCount > 1,
                                    onLogin: _openLogin,
                                    onImport: _openImport,
                                    onSwitchSchedule: _openWeekAndSchedulePopup,
                                  ),
                                );
                              },
                            ),
                            Positioned(
                              left: 12,
                              right: 12,
                              top: 8,
                              child: WeatherAlertBanner(controller: _weather),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
          ),
        );
        return ValueListenableBuilder<TimetableAppearanceState>(
          valueListenable: active.appearanceListenable,
          child: pageScaffold,
          builder: (context, _, child) {
            final bgSpec = TimetableTheme.resolveBackground(
              brightness: colors.brightness,
              settings: active.settings,
              palette: active.activePalette,
            );
            return TimetableBackgroundScope(
              spec: bgSpec,
              child: AnnotatedRegion<SystemUiOverlayStyle>(
                value: bgSpec.systemBarStyle,
                child: DecoratedBox(
                  key: const Key('timetable_background_box'),
                  decoration: bgSpec.backgroundDecoration,
                  child: child,
                ),
              ),
            );
          },
        );
      },
    );
    return PopScope<void>(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _clearViewingWeek();
      },
      child: scaffold,
    );
  }
}

class _WindowsTopBar extends StatelessWidget {
  const _WindowsTopBar({
    required this.onStepWeek,
    required this.totalWeeks,
    required this.week,
    required this.isCurrent,
    this.endedCurrentWeek,
    required this.dateLabel,
    required this.scheduleLabel,
    this.weekPending = false,
    this.syncing = false,
    this.syncSuccess = false,
    this.syncError = false,
    required this.onWeekTap,
    required this.onSwitchSchedule,
    required this.weekSelectorOpen,
    required this.onAdd,
    required this.onSync,
    required this.onSettings,
    required this.onExport,
  });

  final int week;
  final ValueChanged<int> onStepWeek;
  final int totalWeeks;
  final bool isCurrent;

  /// 本周已超出学期总周数时为本周周次（显示「课程已结束」，不显示「非本周」）。
  final int? endedCurrentWeek;
  final String dateLabel;
  final String scheduleLabel;
  final bool weekPending;
  final bool syncing;

  /// 静默刷新成功后短暂显示「√」反馈。
  final bool syncSuccess;

  /// AS-1：上次自动同步失败（同步图标右上角画圆点，读屏「同步，上次同步失败」）。
  final bool syncError;
  final VoidCallback onWeekTap;
  final VoidCallback onSwitchSchedule;
  final bool weekSelectorOpen;
  final void Function(BuildContext anchorContext) onAdd;
  final VoidCallback onSync;
  final VoidCallback onSettings;
  final VoidCallback onExport;

  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    final bgSpec = TimetableBackgroundScope.maybeOf(context);
    final titleColor = bgSpec?.titleText ?? colors.titleText;
    final hintColor = bgSpec?.hint ?? colors.hint;
    // 最小高度而非固定高度：大字号下可增高，不裁切。
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: TimetableTheme.appBarHeight),
      // 右侧图标按钮自带 12dp 留白，外边距只留 4dp，与左侧文字视觉对齐并让出标题宽度。
      child: Padding(
        padding: const EdgeInsets.only(left: 8, right: 4),
        child: Row(
          children: [
            BackButton(color: titleColor),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  InkWell(
                    onTap: onWeekTap,
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 40),
                      padding: const EdgeInsets.fromLTRB(8, 4, 4, 4),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text.rich(
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            TextSpan(
                              style: TimetableTheme.displayStyle(
                                color: titleColor,
                              ),
                              children: [
                                TextSpan(text: '第 $week 周'),
                                WidgetSpan(
                                  alignment: PlaceholderAlignment.middle,
                                  child: Padding(
                                    padding: const EdgeInsets.only(left: 2),
                                    child: AnimatedRotation(
                                      turns: weekSelectorOpen ? 0.5 : 0,
                                      duration: const Duration(
                                        milliseconds: 150,
                                      ),
                                      child: Icon(
                                        Icons.arrow_drop_down,
                                        key: const Key(
                                          'timetable_week_tip_arrow',
                                        ),
                                        size: 16,
                                        color: titleColor,
                                      ),
                                    ),
                                  ),
                                ),
                                if (!isCurrent && endedCurrentWeek == null)
                                  // 辅助标注降一档字号与字重，窄屏四个图标按钮并排时也能完整显示。
                                  TextSpan(
                                    text: '(非本周)',
                                    style:
                                        TimetableTheme.displayStyle(
                                          color: hintColor,
                                        ).copyWith(
                                          fontSize: TimetableTheme.captionSize,
                                          fontWeight: FontWeight.w500,
                                        ),
                                  ),
                              ],
                            ),
                          ),
                          if (endedCurrentWeek != null && !weekPending)
                            GestureDetector(
                              key: const Key(
                                'timetable_schedule_switcher_button',
                              ),
                              behavior: HitTestBehavior.opaque,
                              onTap: onSwitchSchedule,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Flexible(
                                    child: Text(
                                      '$scheduleLabel · 课程已结束',
                                      key: const Key('timetable_term_ended'),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TimetableTheme.microStyle(
                                        color: hintColor,
                                      ),
                                    ),
                                  ),
                                  Icon(
                                    Icons.unfold_more,
                                    size: 12,
                                    color: hintColor,
                                  ),
                                ],
                              ),
                            )
                          else if (weekPending)
                            Text(
                              '周次待同步 · 点此选择',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TimetableTheme.microStyle(
                                color: colors.warning,
                              ),
                            )
                          else
                            GestureDetector(
                              key: const Key(
                                'timetable_schedule_switcher_button',
                              ),
                              behavior: HitTestBehavior.opaque,
                              onTap: onSwitchSchedule,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Flexible(
                                    child: Text(
                                      '$scheduleLabel · $dateLabel',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TimetableTheme.microStyle(
                                        color: hintColor,
                                      ),
                                    ),
                                  ),
                                  Icon(
                                    Icons.unfold_more,
                                    size: 12,
                                    color: hintColor,
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (MediaQuery.sizeOf(context).width >= 520) ...[
              IconButton(
                tooltip: '上一周',
                onPressed: week > 1 ? () => onStepWeek(-1) : null,
                icon: Icon(
                  Icons.chevron_left,
                  color: week > 1 ? titleColor : hintColor,
                ),
              ),
              IconButton(
                tooltip: '下一周',
                onPressed: week < totalWeeks ? () => onStepWeek(1) : null,
                icon: Icon(
                  Icons.chevron_right,
                  color: week < totalWeeks ? titleColor : hintColor,
                ),
              ),
              const SizedBox(width: 16),
            ],
            Builder(
              builder: (buttonContext) => _IconBtn(
                icon: Icons.add,
                onTap: () => onAdd(buttonContext),
                tooltip: '添加',
              ),
            ),
            _IconBtn(
              key: const Key('timetable_export_button'),
              icon: Icons.ios_share,
              onTap: onExport,
              tooltip: '导出到 WakeUp',
            ),
            _SyncActionButton(
              syncing: syncing,
              syncSuccess: syncSuccess,
              syncError: syncError,
              color: titleColor,
              onSync: onSync,
            ),
            _IconBtn(
              key: const Key('timetable_settings_button'),
              icon: Icons.settings_outlined,
              onTap: onSettings,
              tooltip: '设置',
            ),
          ],
        ),
      ),
    );
  }
}
