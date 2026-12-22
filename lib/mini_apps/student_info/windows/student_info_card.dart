import 'package:flutter/material.dart';

import '../../../core/colors.dart';
import '../../../core/layout/windows_study_binding.dart';
import '../../../core/navigation/app_navigation.dart';
import '../../../core/refresh/refresh_feedback.dart';
import '../../../core/time_format.dart';
import '../student_info_controller.dart';
import '../student_info_models.dart';

/// Windows 学期横幅。
class WindowsStudentInfoCard extends StatelessWidget {
  const WindowsStudentInfoCard({super.key});
  @override
  Widget build(BuildContext context) {
    final c = StudentInfoController.instance;
    return WindowsStudyBinding(
      listenable: c,
      start: c.ensureStarted,
      loadCache: c.ensureCacheLoaded,
      builder: (context) {
        final palette = AppPalette.of(context);
        final info = c.info;
        final error = c.error;
        final calendar = info?.semester;
        if (c.portalBound && calendar != null) {
          return _DesktopSemester(semester: calendar);
        }
        final loading = c.portalBound && c.loading;
        return _SemesterBanner(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '本学期',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Text(
                !c.portalBound
                    ? '请先绑定统一门户'
                    : loading
                    ? '正在获取校历…'
                    : error ?? '暂无校历',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              if (!loading)
                TextButton(
                  onPressed: () => !c.portalBound
                      ? AppNavigation.push(context, '/portal-bind')
                      : refreshWithFeedback(context, c.refresh),
                  style: TextButton.styleFrom(
                    foregroundColor: palette.isDark
                        ? palette.titleText
                        : palette.surface,
                    backgroundColor: palette.surface.withValues(alpha: 0.16),
                  ),
                  child: Text(c.portalBound ? '重试' : '去绑定'),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _SemesterBanner extends StatelessWidget {
  const _SemesterBanner({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final foreground = p.isDark ? p.titleText : p.surface;
    return Container(
      constraints: const BoxConstraints(minHeight: 141),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        gradient: LinearGradient(
          colors: [
            Color.lerp(p.accent, Colors.black, p.isDark ? 0.65 : 0.24)!,
            Color.lerp(p.accent, p.success, 0.32)!,
          ],
        ),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: Align(
              alignment: Alignment.bottomRight,
              child: FractionallySizedBox(
                widthFactor: 0.58,
                child: Image.asset(
                  'assets/images/windows_semester.png',
                  fit: BoxFit.contain,
                  alignment: Alignment.bottomRight,
                  excludeFromSemantics: true,
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 14),
            child: DefaultTextStyle.merge(
              style: TextStyle(color: foreground),
              child: child,
            ),
          ),
        ],
      ),
    );
  }
}

class _DesktopSemester extends StatelessWidget {
  const _DesktopSemester({required this.semester});
  final SemesterInfo semester;

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final now = DateTime.now();
    final s = semester;
    final ended = s.isEnded(now);
    final phase = s.isBeforeStart(now)
        ? '未开学'
        : ended
        ? '假期中'
        : '第 ${s.weekOf(now)} 周';
    final foreground = p.isDark ? p.titleText : p.surface;
    return Tooltip(
      message:
          '学期进度 · ${formatMonthDay(s.start)} – ${formatMonthDay(s.end)} · 共 ${s.maxWeeks} 周',
      child: _SemesterBanner(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('本学期', style: TextStyle(color: foreground, fontSize: 13)),
            const SizedBox(height: 3),
            Text(
              phase,
              style: TextStyle(
                color: foreground,
                fontSize: 23,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 7),
            Text(
              '${s.year} – ${s.year + 1} 学年 · 第 ${s.term} 学期',
              style: TextStyle(color: foreground, fontSize: 13),
            ),
            const SizedBox(height: 12),
            FractionallySizedBox(
              widthFactor: 0.44,
              child: LinearProgressIndicator(
                value: ended ? 1 : s.progressAt(now),
                minHeight: 7,
                borderRadius: BorderRadius.circular(5),
                color: Color.lerp(p.warning, Colors.white, 0.25),
                backgroundColor: foreground.withValues(alpha: 0.32),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
