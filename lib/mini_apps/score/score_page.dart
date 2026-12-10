import 'package:flutter/material.dart';

import '../../core/navigation/app_navigation.dart';
import '../../core/app_select.dart';
import '../../core/colors.dart';
import '../../core/time_format.dart';
import 'score_card.dart' show kScoreColor;
import 'score_controller.dart';
import 'score_models.dart';

/// 成绩详情页：最近学期默认置顶，支持按学期查看全部课程成绩。
class ScorePage extends StatefulWidget {
  const ScorePage({super.key, this.controller});

  /// 可注入独立状态；默认与学习页共享成绩数据。
  final ScoreController? controller;

  @override
  State<ScorePage> createState() => _ScorePageState();
}

class _ScorePageState extends State<ScorePage> {
  late final _controller = widget.controller ?? ScoreController.instance;
  String? _selectedTerm;

  @override
  void initState() {
    super.initState();
    _controller.ensureStarted();
  }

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
          if (!c.portalBound) {
            return _StateCard(
              icon: Icons.link_off,
              title: '未绑定统一门户',
              subtitle: '成绩查询需要教务系统登录，请先到「我的 → 绑定统一门户」完成绑定。',
              onTap: () => AppNavigation.push(context, '/portal-bind'),
            );
          }
          if (report == null) {
            return _StateCard(
              icon: Icons.assessment_outlined,
              title: c.loading ? '正在获取成绩…' : '暂无成绩数据',
              subtitle: c.error ?? '数据来自教务系统。',
              isError: !c.loading && c.error != null,
              onTap: c.loading ? null : c.refresh,
            );
          }

          final terms = report.terms;
          final term = terms.contains(_selectedTerm)
              ? _selectedTerm
              : report.latestTerm;
          final records = report.recordsFor(term);
          final summary = report.summaryFor(term);
          return RefreshIndicator(
            onRefresh: c.refresh,
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      children: [
                        _OverviewCard(
                          controller: c,
                          report: report,
                          summary: summary,
                          term: term,
                        ),
                        if (terms.length > 1) ...[
                          const SizedBox(height: 12),
                          _TermPicker(
                            terms: terms,
                            selected: term,
                            onChanged: (value) =>
                                setState(() => _selectedTerm = value),
                          ),
                        ],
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
                  sliver: _CourseSection(records: records),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _OverviewCard extends StatelessWidget {
  const _OverviewCard({
    required this.controller,
    required this.report,
    required this.summary,
    required this.term,
  });

  final ScoreController controller;
  final ScoreReport report;
  final ScoreTermSummary summary;
  final String? term;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return _Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.assessment_outlined,
                  size: 20,
                  color: kScoreColor,
                ),
                const SizedBox(width: 6),
                Text(
                  '成绩概览',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: palette.titleText,
                  ),
                ),
                const Spacer(),
                Text(
                  formatShortTime(report.fetchedAt),
                  style: TextStyle(fontSize: 11, color: palette.hint),
                ),
                SizedBox(
                  width: 32,
                  height: 32,
                  // 子页面是用户手动刷新：只在手动刷新期间显示加载动画（作者意见）。
                  child: controller.manualRefreshing
                      ? const Center(
                          child: SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      : IconButton(
                          padding: EdgeInsets.zero,
                          iconSize: 18,
                          color: kScoreColor,
                          icon: const Icon(Icons.refresh),
                          onPressed: controller.refresh,
                        ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              term ?? '全部成绩',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w700,
                color: palette.titleText,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _Metric(label: '课程', value: '${summary.total} 门'),
                ),
                Expanded(
                  child: _Metric(label: '平均分', value: _average(summary)),
                ),
                Expanded(
                  child: _Metric(label: '通过', value: '${summary.passed} 门'),
                ),
                Expanded(
                  child: _Metric(label: '学分', value: summary.creditsText),
                ),
              ],
            ),
            if (controller.error != null) ...[
              const SizedBox(height: 10),
              Text(
                controller.error!,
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

  static String _average(ScoreTermSummary summary) {
    final value = summary.averageScore;
    return value == null ? '--' : value.toStringAsFixed(1);
  }
}

class _TermPicker extends StatelessWidget {
  const _TermPicker({
    required this.terms,
    required this.selected,
    required this.onChanged,
  });

  final List<String> terms;
  final String? selected;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) => AppSelectField<String>(
    label: '学期',
    showLabel: true,
    value: selected,
    options: [
      for (final term in terms) AppSelectOption(value: term, label: term),
    ],
    onChanged: onChanged,
  );
}

class _CourseSection extends StatelessWidget {
  const _CourseSection({required this.records});

  final List<ScoreRecord> records;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    if (records.isEmpty) {
      return SliverToBoxAdapter(
        child: _Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              '这个学期还没有成绩记录',
              style: TextStyle(fontSize: 13, color: palette.hint),
            ),
          ),
        ),
      );
    }
    // 卡片背景由 sliver 统一绘制，课程行只在接近视口时构建和布局。
    return DecoratedSliver(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(12),
      ),
      sliver: SliverList.builder(
        itemCount: records.length + 1,
        itemBuilder: (context, index) {
          if (index == 0) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text(
                '课程成绩',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: palette.titleText,
                ),
              ),
            );
          }
          return Column(
            children: [
              _CourseTile(record: records[index - 1]),
              if (index < records.length)
                Padding(
                  padding: const EdgeInsets.only(left: 16),
                  child: Divider(height: 1, color: palette.rowDivider),
                )
              else
                const SizedBox(height: 4),
            ],
          );
        },
      ),
    );
  }
}

class _CourseTile extends StatelessWidget {
  const _CourseTile({required this.record});

  final ScoreRecord record;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final color = record.failed
        ? palette.danger
        : record.passed
        ? palette.success
        : palette.warning;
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
                  record.displayCourseName,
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
                  _details(record),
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
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                record.score.isEmpty ? '--' : record.score,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: color,
                ),
              ),
              if (record.passStatus.isNotEmpty)
                Text(
                  record.passStatus,
                  style: TextStyle(fontSize: 11, color: color),
                ),
            ],
          ),
        ],
      ),
    );
  }

  static String _details(ScoreRecord record) {
    final values = <String>[];
    if (record.credit.isNotEmpty) values.add('${record.creditText} 学分');
    if (record.gradePoint.isNotEmpty) values.add('绩点 ${record.gradePoint}');
    if (record.courseCode.isNotEmpty) values.add(record.courseCode);
    if (record.examType.isNotEmpty) values.add(record.examType);
    if (record.retakeType.isNotEmpty) values.add(record.retakeType);
    if (record.usualScore.isNotEmpty || record.finalScore.isNotEmpty) {
      final usual = record.usualScore.isEmpty ? '--' : record.usualScore;
      final finalScore = record.finalScore.isEmpty ? '--' : record.finalScore;
      values.add('平时 $usual · 期末 $finalScore');
    }
    return values.isEmpty ? '暂无课程附加信息' : values.join(' · ');
  }
}

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: palette.titleText,
            height: 1.1,
          ),
        ),
        const SizedBox(height: 3),
        Text(label, style: TextStyle(fontSize: 11, color: palette.labelText)),
      ],
    );
  }
}

class _StateCard extends StatelessWidget {
  const _StateCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.isError = false,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool isError;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        12,
        16,
        24 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        _Card(
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: (isError ? palette.danger : kScoreColor)
                          .withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      icon,
                      color: isError ? palette.danger : kScoreColor,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: palette.titleText,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          subtitle,
                          style: TextStyle(
                            fontSize: 12,
                            color: isError
                                ? Theme.of(context).colorScheme.error
                                : palette.hint,
                            height: 1.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (onTap != null)
                    Icon(Icons.chevron_right, color: palette.chevron),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(12),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}
