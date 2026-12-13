import 'package:flutter/material.dart';

import '../../core/colors.dart';
import 'pu_controller.dart';
import 'pu_models.dart';
import '../../core/navigation/app_navigation.dart';
import '../../core/navigation/app_page.dart';
import '../../core/refresh/silent_refresh.dart';
import '../../core/schedule/pu_calendar.dart';
import 'pu_login_page.dart';
import 'pu_hours_page.dart';
import 'pu_hours_metrics.dart';

/// 学习页的 PU 学时与近期活动卡片。
class PuStudyCard extends StatefulWidget {
  const PuStudyCard({super.key});
  @override
  State<PuStudyCard> createState() => _PuStudyCardState();
}

class _PuStudyCardState extends State<PuStudyCard> {
  late final loaded = PuController.instance.ensureStarted();
  bool started = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!started && AppNavigation.isVisibleOf(context)) {
      started = true;
      SilentRefresh.run(
        'pu.study',
        action: PuController.instance.refreshAll,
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
        PuController.instance.activityGroups,
      ]),
      builder: (context, _) {
        final palette = AppPalette.of(context);
        final campusNow = puCampusTime();
        PuCalendarEntry? recent;
        for (final item in PuController.instance.upcomingEntries) {
          if (item.end.isAfter(campusNow) &&
              (recent == null || item.start.isBefore(recent.start))) {
            recent = item;
          }
        }
        final session = PuController.instance.session.value;
        final hours = PuController.instance.hours.value;
        return Material(
          color: palette.surface,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: session == null
                ? null
                : () => Navigator.of(context).push<void>(
                    AppPageRoute(builder: (_) => PuHoursPage(session: session)),
                  ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.school_outlined,
                        size: 18,
                        color: Colors.deepOrange,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          '第二课堂 PU',
                          style: TextStyle(
                            fontSize: 15,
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
                              TextButton(
                                onPressed: () => openPuLogin(context),
                                style: TextButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                  minimumSize: Size.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                child: const Text('去登录'),
                              ),
                            ],
                          ),
                        ] else ...[
                          const SizedBox(height: 8),
                          Text(
                            '全部学时',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: palette.titleText,
                            ),
                          ),
                          const SizedBox(height: 12),
                          PuHoursMetrics(hours: hours),
                          if (recent != null) ...[
                            const SizedBox(height: 10),
                            Text(
                              '最近活动　${recent.title}',
                              style: TextStyle(
                                fontSize: 13,
                                color: palette.titleText,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${recent.start.month}月${recent.start.day}日 ${recent.start.hour.toString().padLeft(2, '0')}:${recent.start.minute.toString().padLeft(2, '0')}${recent.address.isEmpty ? '' : '　${recent.address}'}',
                              style: TextStyle(
                                fontSize: 11,
                                color: palette.hint,
                              ),
                            ),
                          ],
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
