import 'package:flutter/material.dart';

import '../../../core/layout/desktop_study_row.dart';
import '../../../core/layout/windows_study_binding.dart';
import '../score_controller.dart';

/// Windows 学业概览入口，直接观察共享控制器。
class WindowsScoreCard extends StatelessWidget {
  const WindowsScoreCard({super.key});

  @override
  Widget build(BuildContext context) {
    final c = ScoreController.instance;
    return WindowsStudyBinding(
      listenable: c,
      start: c.ensureStarted,
      loadCache: c.ensureCacheLoaded,
      builder: (context) {
        final report = c.report;
        final latest = report?.latestTerm;
        final summary = report?.summaryFor(latest);

        return DesktopStudyRow(
          icon: Icons.receipt_long_outlined,
          title: '成绩查询',
          location: '/apps/scores',
          value: summary == null ? null : '${summary.total} 门',
          bound: c.portalBound,
          loading: c.loading,
          error: c.error,
          retry: c.refresh,
        );
      },
    );
  }
}
