import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_select.dart';
import '../../core/colors.dart';
import '../../core/layout/adaptive_card_grid.dart';
import '../../core/navigation/app_navigation.dart';
import '../../core/radii.dart';
import '../../core/refresh/refresh_feedback.dart';
import 'academic_monitor_controller.dart';
import 'academic_monitor_models.dart';

enum _ModuleFilter { all, met, unmet }

/// 学业概览详情页（教务「个人学业监测报告」）：展示培养方案总览、可折叠
/// 多级课程模块树及分学期学分与绩点汇总。
class AcademicMonitorPage extends StatefulWidget {
  const AcademicMonitorPage({super.key, this.controller});

  /// 可注入独立状态；默认使用模块共享单例。
  final AcademicMonitorController? controller;

  @override
  State<AcademicMonitorPage> createState() => _AcademicMonitorPageState();
}

class _AcademicMonitorPageState extends State<AcademicMonitorPage> {
  late final _controller =
      widget.controller ?? AcademicMonitorController.instance;
  _ModuleFilter _filter = _ModuleFilter.all;
  final Set<String> _expandedIds = <String>{};

  @override
  void initState() {
    super.initState();
    unawaited(_controller.ensureStarted());
  }

  void _toggleNode(String id) {
    setState(() {
      if (!_expandedIds.add(id)) {
        _expandedIds.remove(id);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final c = _controller;
        final report = c.report;
        final bottomPadding = 24.0 + MediaQuery.paddingOf(context).bottom;
        return Scaffold(
          backgroundColor: palette.pageBg,
          appBar: AppBar(
            title: const Text('学业监测'),
            actions: [
              if (c.portalBound)
                IconButton(
                  tooltip: '重新计算并刷新',
                  onPressed: c.loading || c.recalculating
                      ? null
                      : () => refreshWithFeedback(context, c.recalculate),
                  icon: c.recalculating
                      ? SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: palette.accent,
                          ),
                        )
                      : const Icon(Icons.refresh),
                ),
            ],
          ),
          body: _buildBody(context, c, report, bottomPadding),
        );
      },
    );
  }

  Widget _buildBody(
    BuildContext context,
    AcademicMonitorController c,
    AcademicMonitorReport? report,
    double bottomPadding,
  ) {
    final palette = AppPalette.of(context);
    if (!c.portalBound) {
      return ListView(
        padding: EdgeInsets.fromLTRB(16, 12, 16, bottomPadding),
        children: [
          _StateCard(
            icon: Icons.link_off,
            title: '未绑定统一门户',
            subtitle: '学业监测需要教务系统登录，请先到「我的 → 绑定统一门户」完成绑定。',
            action: '去绑定',
            onTap: () => AppNavigation.push(context, '/portal-bind'),
          ),
        ],
      );
    }

    if (report == null) {
      return ListView(
        padding: EdgeInsets.fromLTRB(16, 12, 16, bottomPadding),
        children: [
          _StateCard(
            icon: Icons.school_outlined,
            title: c.recalculating
                ? (c.recalculateHint ?? '正在重算学业数据…')
                : c.loading
                ? '正在获取学业监测报告…'
                : '暂无学业监测数据',
            subtitle: c.error ?? '数据来自教务系统个人学业监测报告。',
            isError: !c.loading && c.error != null,
            action: c.loading ? null : '重试',
            onTap: c.loading
                ? null
                : () => refreshWithFeedback(context, c.refresh),
          ),
        ],
      );
    }

    final modules = report.root.children
        .where(
          (node) => switch (_filter) {
            _ModuleFilter.all => true,
            _ModuleFilter.met => node.isMet,
            _ModuleFilter.unmet => !node.isMet,
          },
        )
        .toList(growable: false);

    return RefreshIndicator(
      onRefresh: () => refreshWithFeedback(context, c.refresh),
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(16, 12, 16, bottomPadding),
            sliver: SliverList.list(
              children: [
                if (c.recalculating && c.recalculateHint != null) ...[
                  _NoticeBanner(
                    icon: Icons.hourglass_top_rounded,
                    text: c.recalculateHint!,
                    isError: false,
                  ),
                  const SizedBox(height: 12),
                ],
                if (c.error != null) ...[
                  _NoticeBanner(
                    icon: Icons.error_outline,
                    text: c.error!,
                    isError: true,
                  ),
                  const SizedBox(height: 12),
                ],
                _SummaryCard(
                  report: report,
                  onProgramSelected: (code) => unawaited(
                    refreshWithFeedback(context, () => c.switchProgram(code)),
                  ),
                ),
                const SizedBox(height: 16),
                _SectionHeader(
                  title: '课程模块',
                  trailing:
                      '${report.metModuleCount}/${report.totalModuleCount} 达标',
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 38,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: _ModuleFilter.values.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 8),
                    itemBuilder: (_, index) => _buildFilterChip(
                      palette: palette,
                      option: _ModuleFilter.values[index],
                      report: report,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                if (modules.isEmpty)
                  const _StateCard(
                    icon: Icons.check_circle_outline,
                    title: '当前筛选下没有模块',
                    subtitle: '切换筛选条件可查看全部培养方案模块。',
                  )
                else
                  for (var i = 0; i < modules.length; i++) ...[
                    _ModuleCard(
                      node: modules[i],
                      expandedIds: _expandedIds,
                      onToggle: _toggleNode,
                    ),
                    if (i != modules.length - 1) const SizedBox(height: 10),
                  ],
                if (report.termCredits.isNotEmpty) ...[
                  const SizedBox(height: 20),
                  const _SectionHeader(title: '分学期学分与绩点'),
                  const SizedBox(height: 8),
                  _TermCreditsCard(terms: report.termCredits),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterChip({
    required AppPalette palette,
    required _ModuleFilter option,
    required AcademicMonitorReport report,
  }) {
    final selected = _filter == option;
    final label = switch (option) {
      _ModuleFilter.all => '全部 (${report.totalModuleCount})',
      _ModuleFilter.met => '已达标 (${report.metModuleCount})',
      _ModuleFilter.unmet =>
        '未达标 (${report.totalModuleCount - report.metModuleCount})',
    };
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      selectedColor: palette.accent,
      backgroundColor: palette.surface,
      labelStyle: TextStyle(
        color: selected ? Colors.white : palette.labelText,
        fontSize: 12,
        fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
      ),
      side: BorderSide(color: selected ? palette.accent : palette.divider),
      onSelected: (_) => setState(() => _filter = option),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.report, required this.onProgramSelected});

  final AcademicMonitorReport report;
  final ValueChanged<String> onProgramSelected;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final percent = (report.progress * 100).round();
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppRadii.of(context).card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (report.programs.length > 1)
            AppSelectField<String>(
              label: '培养方案',
              value: report.programCode,
              searchable: false,
              options: [
                for (final program in report.programs)
                  AppSelectOption(value: program.code, label: program.name),
              ],
              onChanged: onProgramSelected,
            )
          else
            Text(
              report.programName,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: palette.titleText,
              ),
            ),
          if (report.expectedGraduationDate != null) ...[
            const SizedBox(height: 6),
            Text(
              '预计毕业：${report.expectedGraduationDate}',
              style: TextStyle(fontSize: 12.5, color: palette.labelText),
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: Text(
                  '方案内进度 $percent%',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: palette.titleText,
                  ),
                ),
              ),
              Text(
                '${formatMonitorCredits(report.programCompletedCredits)} / ${formatMonitorCredits(report.requiredCredits)} 学分',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: palette.accent,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: report.progress,
              minHeight: 6,
              backgroundColor: palette.rowDivider,
              color: palette.accent,
            ),
          ),
          const SizedBox(height: 14),
          AdaptiveCardGrid(
            maxColumns: 4,
            minItemWidth: MediaQuery.textScalerOf(context).scale(68),
            children: [
              _SummaryMetric(
                label: '要求学分',
                value: formatMonitorCredits(report.requiredCredits),
              ),
              _SummaryMetric(
                label: '方案内已修',
                value: formatMonitorCredits(report.programCompletedCredits),
              ),
              _SummaryMetric(
                label: '计入要求',
                value: formatMonitorCredits(report.programTakenCredits),
              ),
              _SummaryMetric(
                label: '已选学分',
                value: formatMonitorCredits(report.selectedCredits),
              ),
            ],
          ),
          if (report.outOfProgramCredits > 0) ...[
            const SizedBox(height: 10),
            Text(
              '方案外已获学分：${formatMonitorCredits(report.outOfProgramCredits)}（总学分 ${formatMonitorCredits(report.totalCompletedCredits)}）',
              style: TextStyle(fontSize: 12, color: palette.labelText),
            ),
          ],
          if (report.calculatedTime != null) ...[
            const SizedBox(height: 12),
            Divider(height: 1, color: palette.rowDivider),
            const SizedBox(height: 8),
            Text(
              '数据计算于 ${report.calculatedTime}',
              style: TextStyle(fontSize: 11, color: palette.hint),
            ),
          ],
        ],
      ),
    );
  }
}

class _SummaryMetric extends StatelessWidget {
  const _SummaryMetric({required this.label, required this.value});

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
            fontSize: 18,
            fontWeight: FontWeight.w700,
            color: palette.titleText,
          ),
        ),
        const SizedBox(height: 2),
        Text(label, style: TextStyle(fontSize: 12, color: palette.hint)),
      ],
    );
  }
}

class _ModuleCard extends StatelessWidget {
  const _ModuleCard({
    required this.node,
    required this.expandedIds,
    required this.onToggle,
  });

  final MonitorModuleNode node;
  final Set<String> expandedIds;
  final ValueChanged<String> onToggle;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppRadii.of(context).card),
      ),
      clipBehavior: Clip.antiAlias,
      child: _ModuleNodeTile(
        node: node,
        depth: 0,
        expandedIds: expandedIds,
        onToggle: onToggle,
      ),
    );
  }
}

class _ModuleNodeTile extends StatelessWidget {
  const _ModuleNodeTile({
    required this.node,
    required this.depth,
    required this.expandedIds,
    required this.onToggle,
  });

  final MonitorModuleNode node;
  final int depth;
  final Set<String> expandedIds;
  final ValueChanged<String> onToggle;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final keyId = node.id.isNotEmpty ? node.id : '$depth:${node.name}';
    final isExpandable = node.hasChildren || node.hasCourses;
    final expanded = isExpandable && expandedIds.contains(keyId);
    final creditColor = node.isMet ? palette.success : palette.labelText;
    final badgeColor = node.isMet ? palette.success : palette.hint;
    final leftIndent = 14.0 + depth * 12.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: isExpandable ? () => onToggle(keyId) : null,
          child: Padding(
            padding: EdgeInsets.fromLTRB(leftIndent, 12, 14, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1, right: 6),
                  child: Icon(
                    isExpandable
                        ? (expanded
                              ? Icons.keyboard_arrow_down
                              : Icons.keyboard_arrow_right)
                        : Icons.remove,
                    size: 18,
                    color: palette.hint,
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        node.name,
                        style: TextStyle(
                          fontSize: depth == 0 ? 15 : 14,
                          fontWeight: depth == 0
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: palette.titleText,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 10,
                        runSpacing: 2,
                        children: [
                          Text(
                            '要求 ${formatMonitorCredits(node.creditsRequired)} · 计入 ${formatMonitorCredits(node.creditsTaken)}',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: node.isMet
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                              color: creditColor,
                            ),
                          ),
                          if (node.creditsEarned > node.creditsTaken)
                            Text(
                              '实获 ${formatMonitorCredits(node.creditsEarned)}',
                              style: TextStyle(
                                fontSize: 12,
                                color: palette.hint,
                              ),
                            ),
                          if (node.creditsSelection > 0)
                            Text(
                              '已选 ${formatMonitorCredits(node.creditsSelection)}',
                              style: TextStyle(
                                fontSize: 12,
                                color: palette.accent,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  node.isMet
                      ? '达标'
                      : '差 ${formatMonitorCredits(node.shortage)}',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: node.isMet ? FontWeight.w600 : FontWeight.w500,
                    color: badgeColor,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (expanded) ...[
          Divider(height: 1, color: palette.rowDivider),
          for (var i = 0; i < node.children.length; i++) ...[
            _ModuleNodeTile(
              node: node.children[i],
              depth: depth + 1,
              expandedIds: expandedIds,
              onToggle: onToggle,
            ),
            if (i != node.children.length - 1 || node.hasCourses)
              Divider(
                height: 1,
                indent: leftIndent + 12,
                color: palette.rowDivider,
              ),
          ],
          for (var i = 0; i < node.courses.length; i++) ...[
            _CourseRow(course: node.courses[i], leftIndent: leftIndent + 18),
            if (i != node.courses.length - 1)
              Divider(
                height: 1,
                indent: leftIndent + 18,
                color: palette.rowDivider,
              ),
          ],
        ],
      ],
    );
  }
}

class _CourseRow extends StatelessWidget {
  const _CourseRow({required this.course, required this.leftIndent});

  final MonitorCourse course;
  final double leftIndent;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final (badgeColor, badgeText) = switch (course.status) {
      MonitorCourseStatus.passed => (palette.success, course.statusText),
      MonitorCourseStatus.selected => (palette.accent, course.statusText),
      MonitorCourseStatus.unstudied => (palette.hint, course.statusText),
      MonitorCourseStatus.other => (palette.warning, course.statusText),
    };
    final meta = <String>[
      '${formatMonitorCredits(course.credit)} 学分',
      if (course.code.isNotEmpty) course.code,
      if (course.displayTerm != null) course.displayTerm!,
      if (course.isCreditRecognized) course.obtainTypeLabel!,
    ];

    return Padding(
      padding: EdgeInsets.fromLTRB(leftIndent, 10, 14, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  course.name,
                  style: TextStyle(fontSize: 13.5, color: palette.titleText),
                ),
                const SizedBox(height: 3),
                Text(
                  meta.join(' · '),
                  style: TextStyle(fontSize: 11.5, color: palette.hint),
                ),
                if (course.hasReplacement) ...[
                  const SizedBox(height: 2),
                  Text(
                    '替代课程：${course.replacedCourseName ?? course.replacedCourseCode}'
                    '${course.replacedCourseCredit == null ? '' : '（${formatMonitorCredits(course.replacedCourseCredit!)} 学分）'}',
                    style: TextStyle(fontSize: 11.5, color: palette.labelText),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                badgeText,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: badgeColor,
                ),
              ),
              if (course.displayScore != null) ...[
                const SizedBox(height: 2),
                Text(
                  course.displayScore!,
                  style: TextStyle(fontSize: 12, color: palette.labelText),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _TermCreditsCard extends StatelessWidget {
  const _TermCreditsCard({required this.terms});

  final List<MonitorTermCredit> terms;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppRadii.of(context).card),
      ),
      child: Column(
        children: [
          for (var i = 0; i < terms.length; i++) ...[
            _TermRow(term: terms[i]),
            if (i != terms.length - 1)
              Divider(
                height: 1,
                indent: 14,
                endIndent: 14,
                color: palette.rowDivider,
              ),
          ],
        ],
      ),
    );
  }
}

class _TermRow extends StatelessWidget {
  const _TermRow({required this.term});

  final MonitorTermCredit term;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  term.termLabel,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: palette.titleText,
                  ),
                ),
              ),
              Text(
                '已获 ${formatMonitorCredits(term.earnedCredits)} / 已选 ${formatMonitorCredits(term.takenCredits)}',
                style: TextStyle(fontSize: 12, color: palette.labelText),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 12,
            runSpacing: 2,
            children: [
              Text(
                '学期 GPA：${term.gpa == null ? '--' : term.gpa!.toStringAsFixed(2)}',
                style: TextStyle(fontSize: 12, color: palette.hint),
              ),
              Text(
                '累计 GPA：${term.cumulativeGpa == null ? '--' : term.cumulativeGpa!.toStringAsFixed(2)}',
                style: TextStyle(fontSize: 12, color: palette.hint),
              ),
              if (term.actualFailedCredits > 0)
                Text(
                  '不及格 ${formatMonitorCredits(term.actualFailedCredits)}',
                  style: TextStyle(fontSize: 12, color: palette.danger),
                ),
              if (term.ungradedCredits > 0)
                Text(
                  '未录成绩 ${formatMonitorCredits(term.ungradedCredits)}',
                  style: TextStyle(fontSize: 12, color: palette.warning),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, this.trailing});

  final String title;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Row(
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: palette.titleText,
          ),
        ),
        const Spacer(),
        if (trailing != null)
          Text(trailing!, style: TextStyle(fontSize: 12, color: palette.hint)),
      ],
    );
  }
}

class _NoticeBanner extends StatelessWidget {
  const _NoticeBanner({
    required this.icon,
    required this.text,
    required this.isError,
  });

  final IconData icon;
  final String text;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final color = isError ? palette.danger : palette.accent;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(AppRadii.of(context).card),
      ),
      child: Row(
        children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 12.5, color: palette.titleText),
            ),
          ),
        ],
      ),
    );
  }
}

class _StateCard extends StatelessWidget {
  const _StateCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    this.action,
    this.onTap,
    this.isError = false,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String? action;
  final VoidCallback? onTap;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppRadii.of(context).card),
      ),
      child: Column(
        children: [
          Icon(
            icon,
            size: 32,
            color: isError ? palette.danger : palette.accent,
          ),
          const SizedBox(height: 10),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: palette.titleText,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: palette.hint),
          ),
          if (action != null && onTap != null) ...[
            const SizedBox(height: 12),
            FilledButton.tonal(onPressed: onTap, child: Text(action!)),
          ],
        ],
      ),
    );
  }
}
