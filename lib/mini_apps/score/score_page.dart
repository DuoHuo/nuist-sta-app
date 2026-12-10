import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_select.dart';
import '../../core/auth/student_academic_info.dart';
import '../../core/colors.dart';
import '../../core/navigation/app_navigation.dart';
import '../../core/time_format.dart';
import 'score_card.dart' show kScoreColor;
import 'score_controller.dart';
import 'score_models.dart';

/// 成绩详情页，支持按学期查看课程成绩以及按批次查看体测成绩。
class ScorePage extends StatefulWidget {
  const ScorePage({super.key, this.controller});

  /// 可注入独立状态；默认与学习页共享成绩数据。
  final ScoreController? controller;

  @override
  State<ScorePage> createState() => _ScorePageState();
}

class _ScorePageState extends State<ScorePage> {
  late final _controller = widget.controller ?? ScoreController.instance;
  Object? _selection;
  Future<String?>? _fitnessTerm;

  @override
  void initState() {
    super.initState();
    unawaited(_controller.ensureStarted());
  }

  void _select(Object value) {
    final fitness = value == _ScoreOption.fitness;
    setState(() {
      _selection = value;
      if (fitness) _fitnessTerm = _readCurrentTerm();
    });
    if (fitness) {
      unawaited(_controller.ensureFitnessLoaded());
    }
  }

  Future<String?> _readCurrentTerm() async {
    final source = StudentAcademics.source;
    if (source == null) return null;
    final local = await source.readLocal();
    if (local.currentTerm != null) return local.currentTerm;
    if (mounted &&
        local.portalBound &&
        source is StudentAcademicProfileSource) {
      return (await source.refreshProfile()).currentTerm;
    }
    return null;
  }

  Future<void> _refreshFitness() {
    setState(() => _fitnessTerm = _readCurrentTerm());
    return _controller.refreshFitness();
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
                onTap: c.loading ? null : c.refresh,
              ),
            );
          } else {
            content = _CourseSection(records: report.recordsFor(term));
          }
          return RefreshIndicator(
            onRefresh: showFitness ? _refreshFitness : c.refresh,
            child: CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      children: [
                        if (showFitness) ...[
                          FutureBuilder<String?>(
                            future: _fitnessTerm,
                            builder: (context, snapshot) {
                              final currentTerm =
                                  snapshot.connectionState ==
                                      ConnectionState.done
                                  ? snapshot.data
                                  : null;
                              return _OverviewCard(
                                controller: c,
                                fetchedAt: report?.fetchedAt,
                                summary: currentTerm == null
                                    ? null
                                    : report?.summaryForAcademicTerm(
                                        currentTerm,
                                      ),
                                title: currentTerm == null
                                    ? '当前学期'
                                    : '$currentTerm学期',
                              );
                            },
                          ),
                          const SizedBox(height: 12),
                        ] else if (report != null) ...[
                          _OverviewCard(
                            controller: c,
                            fetchedAt: report.fetchedAt,
                            summary: report.summaryFor(term),
                            title: term ?? '全部成绩',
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

enum _ScoreOption { fitness, allCourses }

class _OverviewCard extends StatelessWidget {
  const _OverviewCard({
    required this.controller,
    required this.fetchedAt,
    required this.summary,
    required this.title,
  });

  final ScoreController controller;
  final DateTime? fetchedAt;
  final ScoreTermSummary? summary;
  final String title;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final currentSummary = summary;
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
                if (fetchedAt case final time?)
                  Text(
                    formatShortTime(time),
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
              title,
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
                  child: _Metric(
                    label: '课程',
                    value: currentSummary == null
                        ? '--'
                        : '${currentSummary.total} 门',
                  ),
                ),
                Expanded(
                  child: _Metric(
                    label: '平均分',
                    value:
                        currentSummary?.averageScore?.toStringAsFixed(1) ??
                        '--',
                  ),
                ),
                Expanded(
                  child: _Metric(
                    label: '通过',
                    value: currentSummary == null
                        ? '--'
                        : '${currentSummary.passed} 门',
                  ),
                ),
                Expanded(
                  child: _Metric(
                    label: '学分',
                    value: currentSummary?.creditsText ?? '--',
                  ),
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
}

class _TermPicker extends StatelessWidget {
  const _TermPicker({
    required this.terms,
    required this.selected,
    required this.onChanged,
  });

  final List<String> terms;
  final Object selected;
  final ValueChanged<Object> onChanged;

  @override
  Widget build(BuildContext context) => AppSelectField<Object>(
    label: '学期',
    showLabel: true,
    value: selected,
    options: [
      const AppSelectOption(value: _ScoreOption.fitness, label: '体测成绩'),
      if (terms.isEmpty)
        const AppSelectOption(value: _ScoreOption.allCourses, label: '全部成绩'),
      for (final term in terms) AppSelectOption(value: term, label: term),
    ],
    onChanged: onChanged,
  );
}

class _FitnessSection extends StatelessWidget {
  const _FitnessSection({required this.controller});

  final ScoreController controller;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final results = controller.fitnessBatches;
    final batches = results ?? const <FitnessScoreBatch>[];
    final error = controller.fitnessError;
    final Widget? status;
    if (error != null) {
      status = ListTile(
        title: Text(error.message, style: TextStyle(color: palette.danger)),
        subtitle: Text(error.needsBinding ? '前往绑定' : '点击重试'),
        onTap: error.needsBinding
            ? () => AppNavigation.push(context, '/portal-bind')
            : controller.refreshFitness,
      );
    } else if (batches.isEmpty && controller.fitnessLoading) {
      status = const SizedBox(
        height: 76,
        child: Center(
          child: SizedBox.square(
            dimension: 24,
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              semanticsLabel: '正在查询体测成绩',
            ),
          ),
        ),
      );
    } else if (batches.isEmpty) {
      status = ListTile(
        title: Text(
          results == null ? '查询体测成绩' : '暂无体测成绩',
          style: TextStyle(fontSize: 13, color: palette.labelText),
        ),
        onTap: results == null ? controller.refreshFitness : null,
      );
    } else {
      status = null;
    }

    final leadingCount = status == null ? 0 : 1;
    return _ScoreListCard(
      title: '体测成绩',
      rowCount: batches.length + leadingCount,
      rowBuilder: (context, index) {
        if (status != null && index == 0) return status;
        final batch = batches[index - leadingCount];
        return _ScoreTile(
          title: batch.displayTitle,
          values: [
            for (final total in batch.totals) _FitnessTotalValue(total: total),
          ],
        );
      },
    );
  }
}

class _FitnessTotalValue extends StatelessWidget {
  const _FitnessTotalValue({required this.total});

  final String? total;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final passed = FitnessScoreBatch.passed(total);
    return _ScoreValue(
      score: total ?? '—',
      color: switch (passed) {
        true => palette.success,
        false => palette.danger,
        null => palette.labelText,
      },
      semanticsLabel: switch (passed) {
        true => '$total，及格',
        false => '$total，未及格',
        null when total == null => '未公布',
        _ => null,
      },
    );
  }
}

class _CourseSection extends StatelessWidget {
  const _CourseSection({required this.records});

  final List<ScoreRecord> records;

  @override
  Widget build(BuildContext context) {
    if (records.isEmpty) {
      final palette = AppPalette.of(context);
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
    return _ScoreListCard(
      title: '课程成绩',
      rowCount: records.length,
      rowBuilder: (context, index) => _CourseTile(record: records[index]),
    );
  }
}

class _ScoreListCard extends StatelessWidget {
  const _ScoreListCard({
    required this.title,
    required this.rowCount,
    required this.rowBuilder,
  });

  final String title;
  final int rowCount;
  final IndexedWidgetBuilder rowBuilder;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    // 背景统一绘制，成绩行只在接近视口时构建和布局。
    return DecoratedSliver(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(12),
      ),
      sliver: SliverList.builder(
        itemCount: rowCount + 1,
        itemBuilder: (context, index) {
          if (index == 0) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text(
                title,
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
              rowBuilder(context, index - 1),
              if (index < rowCount)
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
    return _ScoreTile(
      title: record.displayCourseName,
      details: _details(record),
      values: [
        _ScoreValue(
          score: record.score.isEmpty ? '--' : record.score,
          color: color,
          caption: record.passStatus.isEmpty ? null : record.passStatus,
        ),
      ],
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

class _ScoreTile extends StatelessWidget {
  const _ScoreTile({required this.title, required this.values, this.details});

  final String title;
  final String? details;
  final List<Widget> values;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        crossAxisAlignment: details == null
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: palette.titleText,
                  ),
                ),
                if (details case final metadata?) ...[
                  const SizedBox(height: 4),
                  Text(
                    metadata,
                    style: TextStyle(
                      fontSize: 11,
                      color: palette.hint,
                      height: 1.4,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 112),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              spacing: 2,
              children: values,
            ),
          ),
        ],
      ),
    );
  }
}

class _ScoreValue extends StatelessWidget {
  const _ScoreValue({
    required this.score,
    required this.color,
    this.caption,
    this.semanticsLabel,
  });

  final String score;
  final Color color;
  final String? caption;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.end,
    children: [
      Text(
        score,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.end,
        semanticsLabel: semanticsLabel,
        style: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w700,
          color: color,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
      if (caption case final subtitle?)
        Text(subtitle, style: TextStyle(fontSize: 11, color: color)),
    ],
  );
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
    this.subtitle,
    this.isError = false,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final bool isError;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final caption = subtitle;
    final color = isError ? palette.danger : kScoreColor;
    return _Card(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: caption == null
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.start,
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: color, size: 22),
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
                    if (caption != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        caption,
                        style: TextStyle(
                          fontSize: 12,
                          color: isError ? palette.danger : palette.hint,
                          height: 1.5,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (onTap != null)
                Icon(Icons.chevron_right, color: palette.chevron),
            ],
          ),
        ),
      ),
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
