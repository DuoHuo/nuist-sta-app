part of '../timetable_exams_page.dart';

/// Windows 「考试安排」全屏页（exam-schedule 小程序的 entry）。
class WindowsTimetableExamsPage extends _TimetableExamsPageInput {
  const WindowsTimetableExamsPage({super.key, super.now});

  @override
  State<WindowsTimetableExamsPage> createState() =>
      _WindowsTimetableExamsPageViewState();
}

class _WindowsTimetableExamsPageViewState
    extends _TimetableExamsPageState<WindowsTimetableExamsPage> {
  @override
  Widget build(BuildContext context) {
    if (AppNavigation.isVisibleOf(context) &&
        (ModalRoute.isCurrentOf(context) ?? true)) {
      _changeAlertCoordinator.schedule();
    }
    final colors = TimetableTheme.colorsOf(context);
    final miuixTheme = MiuixThemeData.of(Theme.of(context).brightness);
    return MiuixTheme(
      data: miuixTheme,
      child: MiuixPopupScope(
        establishRoot: true,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Scaffold(
              resizeToAvoidBottomInset: false,
              backgroundColor: colors.pageBg,
              appBar: AppBar(
                backgroundColor: colors.pageBg,
                foregroundColor: colors.titleText,
                elevation: 0,
                scrolledUnderElevation: 0,
                title: const Text('考试安排'),
                actions: [
                  IconButton(
                    key: const Key('exams_page_add_button'),
                    icon: const Icon(Icons.add),
                    tooltip: '添加考试',
                    onPressed: _addManualExam,
                  ),
                  IconButton(
                    key: const Key('exams_page_settings_button'),
                    icon: const Icon(Icons.settings_outlined),
                    tooltip: '考试安排设置',
                    onPressed: _openExamSettings,
                  ),
                ],
              ),
              body: ListenableBuilder(
                listenable: _controller,
                builder: (context, _) {
                  final now = _today();
                  final upcoming = upcomingExams(_controller, today: now);
                  final past = pastExams(_controller, today: now);
                  final markedDone = _controller.markedDoneUnscheduledExams;
                  final unscheduled = _controller.unscheduledExamCourses;
                  final pastTotal = past.length + markedDone.length;

                  if (upcoming.isEmpty &&
                      pastTotal == 0 &&
                      unscheduled.isEmpty) {
                    return Center(
                      child: Text(
                        _controller.portalBound ? '本学期暂无考试安排' : '登录教务后自动显示考试安排',
                        style: TimetableTheme.bodyStyle(color: colors.hint),
                      ),
                    );
                  }

                  return WindowsDetail.split(
                    context,
                    available: true,
                    sidebar: WindowsDetail.summary(
                      context,
                      '考试概览',
                      Column(
                        children: [
                          for (final entry in {
                            '即将到来': upcoming.length,
                            '已结束': pastTotal,
                            '时间待定': unscheduled.length,
                          }.entries)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(entry.key),
                              trailing: Text('${entry.value} 场'),
                            ),
                        ],
                      ),
                    ),
                    body: CustomScrollView(
                      slivers: [
                        const SliverPadding(padding: EdgeInsets.only(top: 8)),
                        if (upcoming.isNotEmpty) ...[
                          SliverPadding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            sliver: SliverToBoxAdapter(
                              child: _SectionHeader(
                                text: '即将到来（${upcoming.length}）',
                              ),
                            ),
                          ),
                          SliverPadding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            sliver: SliverList.builder(
                              itemCount: upcoming.length,
                              itemBuilder: (context, index) {
                                final e = upcoming[index];
                                return TimetableUpcomingExamCard(
                                  controller: _controller,
                                  event: e,
                                  today: now,
                                  onTap: () => _tapExamRow(e),
                                  onLongPress: () => _openExamDetail(e),
                                );
                              },
                            ),
                          ),
                        ],
                        if (pastTotal > 0) ...[
                          SliverPadding(
                            padding: EdgeInsets.fromLTRB(
                              16,
                              upcoming.isNotEmpty ? 8 : 0,
                              16,
                              0,
                            ),
                            sliver: SliverToBoxAdapter(
                              child: _CollapsibleSectionHeader(
                                toggleKey: const Key('exams_page_past_toggle'),
                                text: '已结束（$pastTotal）',
                                expanded: _pastExpanded,
                                onTap: () => setState(
                                  () => _pastExpanded = !_pastExpanded,
                                ),
                              ),
                            ),
                          ),
                          if (_pastExpanded)
                            SliverPadding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              sliver: SliverToBoxAdapter(
                                child: _GroupedSurfaceCard(
                                  children: [
                                    for (final e in past)
                                      _PastExamRow(
                                        controller: _controller,
                                        event: e,
                                        onTap: () => _tapExamRow(e),
                                        onLongPress: () => _openExamDetail(e),
                                      ),
                                    for (final c in markedDone)
                                      _MarkedDoneCourseRow(
                                        course: c,
                                        onTap: () => _openMarkedDoneActions(c),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                        if (unscheduled.isNotEmpty) ...[
                          SliverPadding(
                            padding: EdgeInsets.fromLTRB(
                              16,
                              upcoming.isNotEmpty || pastTotal > 0 ? 8 : 0,
                              16,
                              0,
                            ),
                            sliver: SliverToBoxAdapter(
                              child: _CollapsibleSectionHeader(
                                toggleKey: const Key(
                                  'exams_page_unscheduled_toggle',
                                ),
                                text: '考试时间待定（${unscheduled.length}）',
                                expanded: _unscheduledExpanded,
                                onTap: () => setState(
                                  () => _unscheduledExpanded =
                                      !_unscheduledExpanded,
                                ),
                              ),
                            ),
                          ),
                          if (_unscheduledExpanded)
                            SliverPadding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              sliver: SliverToBoxAdapter(
                                child: _GroupedSurfaceCard(
                                  children: [
                                    for (final c in unscheduled)
                                      _UnscheduledCourseRow(
                                        course: c,
                                        onTap: () => _openUnscheduledActions(c),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                        SliverPadding(
                          padding: EdgeInsets.only(
                            bottom: 24 + MediaQuery.paddingOf(context).bottom,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            // 退场期间立即放行点击，确保刚回收弹窗后连续点列表项零延迟响应。
            IgnorePointer(
              ignoring: !_hasActiveOverlay,
              child: const MiuixPopupHost(),
            ),
            // 详情与「考试时间待定」各用一个抽屉实例：Miuix 抽屉按「上次布局的高度」
            // 计算入场位移且晚一帧才更新，两类内容共用一个实例时，从矮的切到高的
            // 第一帧会露出半截再跳回去。分开后每个实例只记自己那类内容的高度。
            _buildSheet(
              kind: _ExamSheetKind.detail,
              miuixTheme: miuixTheme,
              onDismissFinished: () => _detailEventId = null,
              child: _buildDetailContent(),
            ),
            _buildSheet(
              kind: _ExamSheetKind.unscheduled,
              miuixTheme: miuixTheme,
              // 「考试时间待定」用 Miuix 原生标题行；考试详情自带带操作按钮的标题行。
              title: _unscheduledCourse?.courseName,
              onDismissFinished: () => _unscheduledCourse = null,
              child: _buildUnscheduledContent(),
            ),
          ],
        ),
      ),
    );
  }
}
