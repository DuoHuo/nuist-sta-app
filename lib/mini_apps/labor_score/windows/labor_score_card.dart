import 'package:flutter/material.dart';

import '../../../core/layout/desktop_study_row.dart';
import '../../../core/layout/windows_study_binding.dart';
import '../labor_score_controller.dart';

/// Windows 学业概览入口，直接观察共享控制器。
class WindowsLaborScoreCard extends StatelessWidget {
  const WindowsLaborScoreCard({super.key});

  @override
  Widget build(BuildContext context) {
    final c = LaborScoreController.instance;
    return WindowsStudyBinding(
      listenable: c,
      start: c.ensureStarted,
      loadCache: c.ensureCacheLoaded,
      builder: (context) {
        final score = c.score;

        final total = score?.official?.total ?? '';
        return DesktopStudyRow(
          icon: Icons.monitor_heart_outlined,
          title: '劳动积分',
          location: '/apps/labor-score',
          value: score == null
              ? null
              : total.isEmpty
              ? '尚未核算'
              : '$total 分',
          bound: c.portalBound,
          loading: c.loading,
          error: c.error,
          retry: c.refresh,
        );
      },
    );
  }
}
