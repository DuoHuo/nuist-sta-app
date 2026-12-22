part of '../score_page.dart';

/// 成绩详情页，支持按学期查看课程成绩以及按批次查看体测成绩。
class ScorePage extends _ScorePageInput {
  const ScorePage({super.key, super.controller});

  @override
  State<ScorePage> createState() => _ScorePageViewState();
}

class _ScorePageViewState extends _ScorePageState<ScorePage> {
  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Scaffold(
      backgroundColor: palette.pageBg,
      appBar: AppBar(title: const Text('成绩查询')),
      body: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          final c = _controller;
          final report = c.report;
          final bottomPadding = 24.0 + MediaQuery.paddingOf(context).bottom;
          if (!c.portalBound) {
            return ListView(
              padding: EdgeInsets.fromLTRB(16, 12, 16, bottomPadding),
              children: [
                _StateCard(
                  icon: Icons.link_off,
                  title: '未绑定统一门户',
                  subtitle: '成绩查询需要教务系统登录，请先到「我的 → 绑定统一门户」完成绑定。',
                  onTap: () => AppNavigation.push(context, '/portal-bind'),
                ),
              ],
            );
          }

          final terms = report?.terms ?? const <String>[];
          final selection = _selection;
          final showFitness = selection == _ScoreOption.fitness;
          final term = selection is String && terms.contains(selection)
              ? selection
              : report?.latestTerm;
          final Widget content;
          if (showFitness) {
            content = _FitnessSection(controller: c);
          } else if (report == null) {
            content = SliverToBoxAdapter(
              child: _StateCard(
                icon: Icons.assessment_outlined,
                title: c.loading ? '正在获取成绩…' : '暂无成绩数据',
                subtitle: c.error ?? '数据来自教务系统。',
                isError: !c.loading && c.error != null,
                onTap: c.loading
                    ? null
                    : () => refreshWithFeedback(context, c.refresh),
              ),
            );
          } else {
            content = _CourseSection(records: report.recordsFor(term));
          }
          return RefreshIndicator(
            onRefresh: () => refreshWithFeedback(
              context,
              showFitness ? c.refreshFitness : c.refresh,
            ),
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      children: [
                        if (report != null) ...[
                          _OverviewCard(
                            controller: c,
                            report: report,
                            summary: report.summaryFor(
                              showFitness ? report.latestTerm : term,
                            ),
                            term: showFitness ? report.latestTerm : term,
                          ),
                          const SizedBox(height: 12),
                        ],
                        _TermPicker(
                          terms: terms,
                          selected: showFitness
                              ? _ScoreOption.fitness
                              : term ?? _ScoreOption.allCourses,
                          onChanged: _select,
                        ),
                      ],
                    ),
                  ),
                ),
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, bottomPadding),
                  sliver: content,
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
