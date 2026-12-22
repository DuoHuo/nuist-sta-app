import 'package:flutter/material.dart';

import '../../../core/layout/desktop_study_row.dart';
import '../../../core/layout/windows_study_binding.dart';
import '../innovation_credit_controller.dart';

/// Windows 学业概览入口，直接观察共享控制器。
class WindowsInnovationCreditCard extends StatelessWidget {
  const WindowsInnovationCreditCard({super.key});

  @override
  Widget build(BuildContext context) {
    final c = InnovationCreditController.instance;
    return WindowsStudyBinding(
      listenable: c,
      start: c.ensureStarted,
      loadCache: c.ensureCacheLoaded,
      builder: (context) {
        final credit = c.credit;

        return DesktopStudyRow(
          icon: Icons.school_outlined,
          title: '双创学分',
          location: '/apps/innovation-credit',
          value: credit == null
              ? null
              : credit.total.isEmpty
              ? '查看详情'
              : '${credit.total} 学分',
          bound: c.portalBound,
          loading: c.loading,
          error: c.error,
          retry: c.refresh,
        );
      },
    );
  }
}
