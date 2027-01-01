import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/colors.dart';
import '../../core/layout/adaptive_card_grid.dart';
import '../../core/layout/desktop_study_row.dart';
import '../../core/layout/study_card_density.dart';
import '../../core/navigation/app_navigation.dart';
import '../../core/radii.dart';
import '../../core/refresh/refresh_feedback.dart';
import 'score_controller.dart';
import 'score_models.dart';

const kScoreColor = Color(0xFF7C4DFF);

/// 学习页的成绩查询卡片：展示最近学期概况，点击进入全部成绩。
class ScoreCard extends StatefulWidget {
  const ScoreCard({super.key, this.controller});

  /// 宿主可注入独立状态，默认与成绩详情共用实例。
  final ScoreController? controller;

  @override
  State<ScoreCard> createState() => _ScoreCardState();
}

class _ScoreCardState extends State<ScoreCard> {
  late final _controller = widget.controller ?? ScoreController.instance;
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
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final c = _controller;
        final report = c.report;
        final latest = report?.latestTerm;
        final summary = report?.summaryFor(latest);
        if (StudyCardDensityScope.isCompact(context)) {
          return DesktopStudyRow(
            title: '成绩查询',
            location: '/apps/scores',
            value: summary == null ? null : '${summary.total} 门',
            bound: c.portalBound,
            loading: c.loading,
            error: c.error,
            retry: c.refresh,
          );
        }
        final Widget body;
        if (!c.portalBound) {
          body = _Placeholder(
            text: '请先绑定统一门户',
            action: '去绑定',
            onTap: () => AppNavigation.push(context, '/portal-bind'),
          );
        } else if (report == null) {
          body = _Placeholder(
            text: c.loading ? '正在获取成绩…' : (c.error ?? '暂无成绩数据'),
            action: c.loading ? null : '重试',
            onTap: () => refreshWithFeedback(context, c.refresh),
            isError: !c.loading && c.error != null,
          );
        } else {
          body = _ScoreBody(term: latest, summary: summary!);
        }

        final radius = BorderRadius.circular(AppRadii.of(context).card);
        return InkWell(
          onTap: c.portalBound
              ? () => AppNavigation.push(context, '/apps/scores')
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
                    const Icon(
                      Icons.assessment_outlined,
                      size: 18,
                      color: kScoreColor,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '成绩查询',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: palette.titleText,
                      ),
                    ),
                    const Spacer(),
                    // 学习页不再显示刷新时间与刷新按钮（作者意见：全部删去）。
                    const SizedBox(height: 32),
                  ],
                ),
                Padding(padding: const EdgeInsets.only(right: 8), child: body),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ScoreBody extends StatelessWidget {
  const _ScoreBody({required this.term, required this.summary});

  final String? term;
  final ScoreTermSummary summary;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Text(
              term ?? '全部成绩',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: palette.titleText,
              ),
            ),
            Text(
              '${summary.total} 门',
              style: TextStyle(fontSize: 12, color: palette.hint),
            ),
          ],
        ),
        const SizedBox(height: 12),
        AdaptiveCardGrid(
          maxColumns: 3,
          minItemWidth: MediaQuery.textScalerOf(context).scale(68),
          children: [
            _Metric(label: '平均分', value: _average(summary)),
            _Metric(label: '通过', value: '${summary.passed} 门'),
            _Metric(label: '学分', value: summary.creditsText),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Text(
              '查看全部成绩',
              style: TextStyle(fontSize: 12, color: palette.labelText),
            ),
            const Spacer(),
            Icon(Icons.chevron_right, color: palette.chevron),
          ],
        ),
      ],
    );
  }

  static String _average(ScoreTermSummary summary) {
    final value = summary.averageScore;
    return value == null ? '--' : value.toStringAsFixed(1);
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
            fontSize: 18,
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
