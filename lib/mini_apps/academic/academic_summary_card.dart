import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/colors.dart';
import '../../core/layout/adaptive_card_grid.dart';
import '../../core/layout/study_card_density.dart';
import '../../core/navigation/app_navigation.dart';
import '../../core/radii.dart';
import '../../core/refresh/refresh_feedback.dart';
import 'academic_controller.dart';
import 'academic_models.dart';

/// 学习页的「学业概览」卡片：顶部标题，中间三个主要指标（平均绩点 / GPA /
/// 平均分），然后是学分进度条，底部四个次要指标，整卡可点击进入学业监测详情。
///
/// 未绑定门户 / 从未拉到数据时只显示一行提示，不撑出空表格。
class AcademicSummaryCard extends StatefulWidget {
  const AcademicSummaryCard({super.key, this.controller});

  /// 宿主可注入独立状态，默认使用学习页共享实例。
  final AcademicController? controller;

  @override
  State<AcademicSummaryCard> createState() => _AcademicSummaryCardState();
}

class _AcademicSummaryCardState extends State<AcademicSummaryCard> {
  bool _expanded = false;
  late final _controller = widget.controller ?? AcademicController.instance;
  bool _cacheLoadRequested = false;
  bool _startRequested = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_startRequested) return;
    if (AppNavigation.isVisibleOf(context)) {
      _startRequested = true;
      _cacheLoadRequested = true;
      unawaited(_controller.ensureStarted());
    } else if (!_cacheLoadRequested) {
      _cacheLoadRequested = true;
      unawaited(_controller.ensureCacheLoaded());
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final compact = StudyCardDensityScope.isCompact(context);
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final c = _controller;
        final summary = c.summary;
        final error = c.error;

        final Widget body;
        if (!c.portalBound) {
          body = _Placeholder(
            text: '请先绑定统一门户',
            action: '去绑定',
            onTap: () => AppNavigation.push(context, '/portal-bind'),
          );
        } else if (summary == null) {
          body = _Placeholder(
            text: c.loading ? '正在获取学业数据…' : (error ?? '暂无数据'),
            action: c.loading ? null : '重试',
            onTap: () => refreshWithFeedback(context, c.refresh),
            isError: !c.loading && error != null,
          );
        } else if (compact && !_expanded) {
          body = Padding(
            padding: const EdgeInsets.only(top: 12),
            child: AdaptiveCardGrid(
              maxColumns: 3,
              minItemWidth: MediaQuery.textScalerOf(context).scale(78),
              children: [
                _Metric(label: '平均绩点', value: summary.averageGradePoint),
                _Metric(label: '已修学分', value: summary.earnedCredits),
                _Metric(label: '班级排名', value: summary.classRank),
              ],
            ),
          );
        } else {
          body = AcademicSummaryBody(summary: summary);
        }

        final radius = BorderRadius.circular(AppRadii.of(context).card);
        return InkWell(
          onTap: c.portalBound
              ? () => AppNavigation.push(context, '/apps/academic')
              : null,
          borderRadius: radius,
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 14),
            decoration: BoxDecoration(
              color: palette.surface,
              borderRadius: radius,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    if (!compact) ...[
                      Icon(Icons.school, size: 18, color: palette.accent),
                      const SizedBox(width: 4),
                    ],
                    Text(
                      '学业概览',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: palette.titleText,
                      ),
                    ),
                    const Spacer(),
                    if (compact && c.portalBound && summary != null)
                      TextButton(
                        onPressed: () => setState(() => _expanded = !_expanded),
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(_expanded ? '收起' : '全部指标'),
                      ),
                    // 学习页不再显示刷新时间与刷新按钮（作者意见：全部删去）。
                    const SizedBox(height: 32),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      body,
                      if (c.portalBound && summary != null) ...[
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '查看详情',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: palette.labelText,
                                ),
                              ),
                            ),
                            Icon(Icons.chevron_right, color: palette.chevron),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 有数据时的卡片主体，公开仅为方便 widget 测试直接渲染。
@visibleForTesting
class AcademicSummaryBody extends StatelessWidget {
  /// 用一条学业概览数据构造。
  const AcademicSummaryBody({super.key, required this.summary});

  final AcademicSummary summary;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final s = summary;
    // 永远是确定值：新生数据全空 / 全 0 时为 0，不能传 null 让进度条无限转圈。
    final progress = s.creditProgressRatio;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        AdaptiveCardGrid(
          maxColumns: 3,
          minItemWidth: MediaQuery.textScalerOf(context).scale(70),
          children: [
            _Metric(label: '平均绩点', value: s.averageGradePoint),
            _Metric(label: 'GPA', value: s.gpa),
            _Metric(label: '平均分', value: s.averageScore),
          ],
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Text(
              '学分进度',
              style: TextStyle(fontSize: 12, color: palette.labelText),
            ),
            Text(
              '已获 ${_orDash(s.earnedCredits)} / 应修 ${_orDash(s.requiredCredits)}'
              '　${s.creditProgressText}',
              style: TextStyle(fontSize: 12, color: palette.labelText),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 6,
            backgroundColor: palette.rowDivider,
            color: palette.accent,
          ),
        ),
        const SizedBox(height: 14),
        Divider(height: 1, color: palette.rowDivider),
        const SizedBox(height: 10),
        AdaptiveCardGrid(
          maxColumns: 2,
          minItemWidth: MediaQuery.textScalerOf(context).scale(110),
          children: [
            _Stat(label: '班级排名', value: s.classRank),
            _Stat(label: '专业排名', value: s.majorRank),
            _Stat(label: '课程通过率', value: s.passRateText),
            _Stat(label: '学分加权平均分', value: s.weightedAverageScore),
          ],
        ),
      ],
    );
  }

  static String _orDash(String v) => v.isEmpty ? '--' : v;
}

/// 大号主要指标：数值在上，标签在下。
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
          value.isEmpty ? '--' : value,
          style: TextStyle(
            fontSize: 26,
            fontWeight: FontWeight.w700,
            color: palette.titleText,
            height: 1.1,
          ),
        ),
        const SizedBox(height: 2),
        Text(label, style: TextStyle(fontSize: 12, color: palette.labelText)),
      ],
    );
  }
}

/// 次要指标纵向展示，长标签与完整排名不争抢同一行。
class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 12, color: palette.labelText)),
        const SizedBox(height: 3),
        Text(
          value.isEmpty ? '--' : value,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: palette.titleText,
          ),
        ),
      ],
    );
  }
}

class _Placeholder extends StatelessWidget {
  const _Placeholder({
    required this.text,
    required this.onTap,
    this.action,
    this.isError = false,
  });

  final String text;
  final String? action;
  final VoidCallback onTap;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 14,
                color: isError
                    ? Theme.of(context).colorScheme.error
                    : palette.hint,
              ),
            ),
          ),
          if (action != null)
            TextButton(
              onPressed: onTap,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(action!),
            ),
        ],
      ),
    );
  }
}

/// 刷新图标按钮，加载中原位换成小转圈，占位尺寸不变。
