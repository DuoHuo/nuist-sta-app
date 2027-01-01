import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/colors.dart';
import '../../core/layout/adaptive_card_grid.dart';
import '../../core/layout/desktop_study_row.dart';
import '../../core/layout/study_card_density.dart';
import '../../core/navigation/app_navigation.dart';
import '../../core/refresh/refresh_feedback.dart';
import 'academic_monitor_controller.dart';
import 'academic_monitor_models.dart';

const kAcademicMonitorColor = Color(0xFF00897B);

/// 学习页的学业监测卡片：展示培养方案总学分进度，点击进入详情。
class AcademicMonitorCard extends StatefulWidget {
  const AcademicMonitorCard({super.key, this.controller});

  /// 宿主可注入独立状态，默认与详情页共用实例。
  final AcademicMonitorController? controller;

  @override
  State<AcademicMonitorCard> createState() => _AcademicMonitorCardState();
}

class _AcademicMonitorCardState extends State<AcademicMonitorCard> {
  late final _controller =
      widget.controller ?? AcademicMonitorController.instance;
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
        if (StudyCardDensityScope.isCompact(context)) {
          return DesktopStudyRow(
            title: '学业监测',
            location: '/apps/academic-monitor',
            value: report == null
                ? null
                : '${formatMonitorCredits(report.programCompletedCredits)}/${formatMonitorCredits(report.requiredCredits)} 学分',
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
            text: c.loading ? '正在获取学业监测…' : (c.error ?? '暂无学业监测数据'),
            action: c.loading ? null : '重试',
            onTap: () => refreshWithFeedback(context, c.refresh),
            isError: !c.loading && c.error != null,
          );
        } else {
          body = _MonitorCardBody(report: report);
        }

        return InkWell(
          onTap: c.portalBound
              ? () => AppNavigation.push(context, '/apps/academic-monitor')
              : null,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 14),
            decoration: BoxDecoration(
              color: palette.surface,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.track_changes_outlined,
                      size: 18,
                      color: kAcademicMonitorColor,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '学业监测',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: palette.titleText,
                      ),
                    ),
                    const Spacer(),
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

class _MonitorCardBody extends StatelessWidget {
  const _MonitorCardBody({required this.report});

  final AcademicMonitorReport report;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final percent = (report.progress * 100).round();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.end,
          children: [
            Text(
              '已修 ${formatMonitorCredits(report.programCompletedCredits)} / ${formatMonitorCredits(report.requiredCredits)} 学分',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: palette.titleText,
              ),
            ),
            Text(
              '$percent%',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: kAcademicMonitorColor,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: report.progress,
            minHeight: 6,
            backgroundColor: palette.rowDivider,
            valueColor: const AlwaysStoppedAnimation(kAcademicMonitorColor),
          ),
        ),
        const SizedBox(height: 12),
        AdaptiveCardGrid(
          maxColumns: 3,
          minItemWidth: MediaQuery.textScalerOf(context).scale(68),
          children: [
            _Metric(
              label: '计入要求',
              value: formatMonitorCredits(report.programTakenCredits),
            ),
            _Metric(
              label: '已选学分',
              value: formatMonitorCredits(report.selectedCredits),
            ),
            _Metric(
              label: '达标模块',
              value: '${report.metModuleCount}/${report.totalModuleCount}',
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Text(
              '查看监测详情',
              style: TextStyle(fontSize: 12, color: palette.labelText),
            ),
            const Spacer(),
            Icon(Icons.chevron_right, color: palette.chevron),
          ],
        ),
      ],
    );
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
          ),
        ),
        const SizedBox(height: 2),
        Text(label, style: TextStyle(fontSize: 12, color: palette.hint)),
      ],
    );
  }
}

class _Placeholder extends StatelessWidget {
  const _Placeholder({
    required this.text,
    this.action,
    this.onTap,
    this.isError = false,
  });

  final String text;
  final String? action;
  final VoidCallback? onTap;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 10, bottom: 2),
      child: Row(
        children: [
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 13,
                color: isError ? palette.danger : palette.hint,
              ),
            ),
          ),
          if (action != null && onTap != null)
            TextButton(onPressed: onTap, child: Text(action!)),
        ],
      ),
    );
  }
}
