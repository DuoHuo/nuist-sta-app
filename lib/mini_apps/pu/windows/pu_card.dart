import 'package:flutter/material.dart';

import '../../../core/colors.dart';
import '../../../core/navigation/app_navigation.dart';
import '../../../core/navigation/app_page.dart';
import '../../../core/refresh/silent_refresh.dart';
import '../pu_controller.dart';
import '../pu_hours_metrics.dart';
import '../pu_hours_page.dart';
import '../pu_login_page.dart';
import '../pu_theme.dart';

/// 学习页的 PU 学时卡片。
class WindowsPuStudyCard extends StatefulWidget {
  const WindowsPuStudyCard({super.key});

  @override
  State<WindowsPuStudyCard> createState() => _WindowsPuStudyCardState();
}

class _WindowsPuStudyCardState extends State<WindowsPuStudyCard> {
  late final loaded = PuController.instance.ensureStarted();
  bool started = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!started && AppNavigation.isVisibleOf(context)) {
      started = true;
      SilentRefresh.run(
        'pu.study',
        action: PuController.instance.refreshHours,
        rethrowNonNetwork: false,
      );
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<void>(
    future: loaded,
    builder: (context, _) => ListenableBuilder(
      listenable: Listenable.merge([
        PuController.instance.session,
        PuController.instance.hours,
      ]),
      builder: (context, _) {
        final palette = AppPalette.of(context);
        final session = PuController.instance.session.value;
        final hours = PuController.instance.hours.value;
        return Material(
          color: palette.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: palette.divider),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            splashFactory: NoSplash.splashFactory,
            highlightColor: Colors.transparent,
            onTap: session == null
                ? () => openPuLogin(context)
                : () => Navigator.of(context).push<void>(
                    AppPageRoute(
                      builder: (_) => WindowsPuHoursPage(session: session),
                    ),
                  ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.school_outlined,
                        size: 18,
                        color: puAccent(palette),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          '第二课堂 PU',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                            color: palette.titleText,
                          ),
                        ),
                      ),
                      const SizedBox(height: 32),
                    ],
                  ),
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (session == null) ...[
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '登录 PU 查看学时',
                                  style: TextStyle(
                                    fontSize: 13,
                                    color: palette.hint,
                                  ),
                                ),
                              ),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                                child: Text(
                                  '去登录',
                                  style: Theme.of(context).textTheme.labelLarge
                                      ?.copyWith(color: palette.accent),
                                ),
                              ),
                            ],
                          ),
                        ] else ...[
                          const SizedBox(height: 12),
                          PuHoursMetrics(hours: hours),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Text(
                                '查看明细',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: palette.labelText,
                                ),
                              ),
                              const Spacer(),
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
          ),
        );
      },
    ),
  );
}
