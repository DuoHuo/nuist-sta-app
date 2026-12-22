import 'package:flutter/material.dart';

import '../../core/app_manifest.dart';
import '../../core/navigation/app_navigation.dart';
import 'timetable_controller.dart';
import 'timetable_schedule_event.dart';
import 'timetable_schedule_event_layout.dart';
import 'timetable_theme.dart';
import 'timetable_exam_summary.dart';
export 'timetable_exam_summary.dart';

/// 课表考试在主页的直观入口（issue #30）：列出今天起往后的考试（整行最多显示 [TimetableSettings.homeMaxExams] 场，半宽最多显示 2 场，标题仍显示近期总场次并可跳转全部考试列表）。
/// 数据直接复用 [TimetableController.scheduleEvents]（课表同步时已从教务拉取），
/// 不重复请求，点击整张卡片进入考试安排列表。
///
/// 无近期考试时仍保留空态引导卡片（不自动隐藏）；若不需要展示可在「整理首页」中隐藏。

/// 主页「考试安排」卡片。
class TimetableExamsCard extends StatefulWidget {
  const TimetableExamsCard({
    super.key,
    this.now,
    this.size = HomeCardSize.full,
  });

  /// 测试用：替换「现在」；为空时取当前时间。
  @visibleForTesting
  final DateTime Function()? now;

  /// 当前渲染尺寸。
  final HomeCardSize size;

  @override
  State<TimetableExamsCard> createState() => _TimetableExamsCardState();
}

class _TimetableExamsCardState extends State<TimetableExamsCard>
    with ExamTimeRefresh<TimetableExamsCard> {
  final _controller = TimetableController.instance;

  @override
  TimetableController get examController => _controller;

  @override
  DateTime examNow() => widget.now?.call() ?? _controller.now;

  @override
  void initState() {
    super.initState();
    _controller.ensureStarted();
  }

  void _openExams() => AppNavigation.push(context, '/apps/exam-schedule');

  @override
  Widget build(BuildContext context) {
    final compact = widget.size == HomeCardSize.compact;
    final textScaler = MediaQuery.textScalerOf(context);
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final now = examNow();
        final exams = upcomingExams(_controller, today: now);
        final colors = TimetableTheme.colorsOf(context);
        final radius = BorderRadius.circular(TimetableTheme.cardRadius);

        if (compact) {
          return Material(
            color: colors.surface,
            borderRadius: radius,
            child: InkWell(
              key: const Key('exams_card_tap'),
              onTap: _openExams,
              splashFactory: NoSplash.splashFactory,
              overlayColor: const WidgetStatePropertyAll(Colors.transparent),
              borderRadius: radius,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Header(count: exams.length, compact: true),
                    const SizedBox(height: 10),
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          if (exams.isEmpty) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.start,
                              children: [
                                Text(
                                  '近期暂无考试',
                                  key: const Key('exams_card_empty'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w500,
                                    color: colors.labelText,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  _controller.portalBound
                                      ? '教务同步后自动显示'
                                      : '登录教务后自动同步',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    height: 1.35,
                                    color: colors.hint,
                                  ),
                                ),
                              ],
                            );
                          }
                          if (exams.length == 1) {
                            return Align(
                              alignment: Alignment.topLeft,
                              child: _CompactSingleExamRow(
                                controller: _controller,
                                event: exams.first,
                                today: now,
                              ),
                            );
                          }
                          final singleRowHeight =
                              textScaler.scale(12.5) * 1.2 +
                              2 +
                              textScaler.scale(11) * 1.2 +
                              4;
                          final maxCount =
                              constraints.maxHeight >= singleRowHeight * 3 + 16
                              ? 3
                              : constraints.maxHeight >= singleRowHeight * 2 + 8
                              ? 2
                              : 1;
                          final visibleExams = exams.take(maxCount).toList();
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.start,
                            children: [
                              for (var i = 0; i < visibleExams.length; i++) ...[
                                if (i > 0) const SizedBox(height: 8),
                                _CompactExamRow(
                                  controller: _controller,
                                  event: visibleExams[i],
                                  today: now,
                                ),
                              ],
                            ],
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      exams.isEmpty
                          ? (_controller.portalBound ? '查看全部考试' : '去登录教务')
                          : '近期 ${exams.length} 场',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: exams.isEmpty && !_controller.portalBound
                            ? colors.accent
                            : colors.hint,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        final visibleExams = exams.take(_controller.settings.homeMaxExams);

        return Material(
          color: colors.surface,
          borderRadius: radius,
          child: InkWell(
            key: const Key('exams_card_tap'),
            onTap: _openExams,
            splashFactory: NoSplash.splashFactory,
            overlayColor: const WidgetStatePropertyAll(Colors.transparent),
            borderRadius: radius,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                TimetableTheme.cardPaddingH,
                TimetableTheme.cardPaddingV,
                TimetableTheme.cardPaddingH,
                10,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _Header(count: exams.length),
                  const SizedBox(height: 6),
                  if (exams.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(0, 4, 0, 2),
                      child: Text(
                        _controller.portalBound
                            ? '近期暂无考试 · 点击查看全部考试或设置'
                            : '近期暂无考试 · 登录教务后自动同步',
                        key: const Key('exams_card_empty'),
                        style: TimetableTheme.bodyStyle(color: colors.hint),
                      ),
                    )
                  else
                    for (final e in visibleExams)
                      _ExamRow(controller: _controller, event: e, today: now),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 卡片标题行：图标 + 「考试安排」+ 数量 + 箭头（点击进考试列表页）。
class _Header extends StatelessWidget {
  const _Header({required this.count, this.compact = false});

  final int count;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    return Row(
      children: [
        Icon(
          Icons.event_note_outlined,
          size: compact ? 16 : 18,
          color: colors.accent,
        ),
        SizedBox(width: compact ? 5 : 6),
        Expanded(
          child: compact
              ? Text(
                  '考试安排',
                  key: const Key('exams_card_title'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: colors.titleText,
                  ),
                )
              : Wrap(
                  spacing: 8,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '考试安排',
                      key: const Key('exams_card_title'),
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: colors.titleText,
                      ),
                    ),
                    Text(
                      count > 0 ? '近期 $count 场' : '暂无',
                      key: const Key('exams_card_count'),
                      style: TimetableTheme.microStyle(color: colors.hint),
                    ),
                  ],
                ),
        ),
        Icon(
          Icons.chevron_right,
          color: colors.chevron,
          size: compact ? 16 : 20,
        ),
      ],
    );
  }
}

/// 半宽 1:1 仅有一场考试时的完整条目：沿用满宽无底色竖条风格，完整展示科目、倒计时、时间与考场座位。
class _CompactSingleExamRow extends StatelessWidget {
  const _CompactSingleExamRow({
    required this.controller,
    required this.event,
    required this.today,
  });

  final TimetableController controller;
  final ScheduleEvent event;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    final accent = scheduleAccentOnWhite(
      controller,
      event,
      dark: colors.isDark,
    );
    final done = !event.endAt.isAfter(today);
    final meta = controller.examDisplayMetaOf(event);
    final seatLabel = formatExamSeatLabel(meta?.seatNumber ?? '');
    final roomInfo = [
      if (event.location.isNotEmpty) event.location,
      if (seatLabel.isNotEmpty) seatLabel,
    ].join(' · ');

    return Stack(
      key: Key('exams_card_row_${event.id}'),
      children: [
        Positioned(
          left: 0,
          top: 2,
          bottom: 2,
          width: 3,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: done ? colors.divider : accent,
              borderRadius: BorderRadius.circular(1.5),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 9),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                event.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  height: 1.25,
                  color: done ? colors.hint : colors.titleText,
                ),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${event.date.month.toString().padLeft(2, '0')}-${event.date.day.toString().padLeft(2, '0')} ${event.start.format()}',
                      key: const Key('exams_card_row_time'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: done ? colors.hint : colors.labelText,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  ExamCountdownBadge(
                    key: Key('exams_card_countdown_${event.id}'),
                    today: today,
                    date: event.date,
                    examAccent: accent,
                    subduedWeight: true,
                  ),
                ],
              ),
              if (roomInfo.isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(
                  roomInfo,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: colors.hint),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// 半宽模式下的紧凑考试行：课程名单行省略 + 紧急度胶囊/日期时间（省略座位与备注）。
class _CompactExamRow extends StatelessWidget {
  const _CompactExamRow({
    required this.controller,
    required this.event,
    required this.today,
  });

  final TimetableController controller;
  final ScheduleEvent event;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    final accent = scheduleAccentOnWhite(
      controller,
      event,
      dark: colors.isDark,
    );
    final done = !event.endAt.isAfter(today);
    final fg = done ? colors.hint : colors.titleText;
    final subStyle = TextStyle(
      fontSize: 11,
      color: done ? colors.hint : colors.labelText,
    );

    return Stack(
      key: Key('exams_card_row_${event.id}'),
      children: [
        Positioned(
          left: 0,
          top: 2,
          bottom: 2,
          width: 3,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: done ? colors.divider : accent,
              borderRadius: BorderRadius.circular(1.5),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(left: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                event.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  height: 1.25,
                  color: fg,
                ),
              ),
              const SizedBox(height: 2),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${event.date.month.toString().padLeft(2, '0')}-${event.date.day.toString().padLeft(2, '0')} ${event.start.format()}',
                      key: const Key('exams_card_row_time'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: subStyle,
                    ),
                  ),
                  const SizedBox(width: 4),
                  ExamCountdownBadge(
                    key: Key('exams_card_countdown_${event.id}'),
                    today: today,
                    date: event.date,
                    examAccent: accent,
                    subduedWeight: true,
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 一场考试的一行：左侧 3dp 色条 + 课程名与右上倒计时 / 日期时间 / 仅教室名与右对齐座位号。
class _ExamRow extends StatelessWidget {
  const _ExamRow({
    required this.controller,
    required this.event,
    required this.today,
  });

  final TimetableController controller;
  final ScheduleEvent event;
  final DateTime today;

  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    final accent = scheduleAccentOnWhite(
      controller,
      event,
      dark: colors.isDark,
    );
    final done = !event.endAt.isAfter(today);
    final fg = done ? colors.hint : colors.titleText;
    final subStyle = TimetableTheme.microStyle(
      color: done ? colors.hint : colors.labelText,
    );
    final meta = controller.examDisplayMetaOf(event);
    final seatLabel = formatExamSeatLabel(meta?.seatNumber ?? '');
    final hasRoomOrSeat = event.location.isNotEmpty || seatLabel.isNotEmpty;

    return Padding(
      key: Key('exams_card_row_${event.id}'),
      // 与课程行一致：项内上下 8、项间距 2。
      padding: const EdgeInsets.fromLTRB(0, 8, 0, 2),
      // 色条随内容高度伸缩（单遍 Stack 布局，避免 IntrinsicHeight 双遍测量）：
      // 左侧 3dp 色条（上下各缩进 2dp）+ 8dp 间距 = 11dp，右侧内容随换行增高。
      child: Stack(
        children: [
          Positioned(
            left: 0,
            top: 2,
            bottom: 2,
            width: 3,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: done ? colors.divider : accent,
                borderRadius: BorderRadius.circular(1.5),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 11),
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minWidth: double.infinity,
                minHeight: 40,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Text(
                          event.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            height: 1.2,
                            color: fg,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      ExamCountdownBadge(
                        key: Key('exams_card_countdown_${event.id}'),
                        today: today,
                        date: event.date,
                        examAccent: accent,
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${scheduleDateText(event.date)}  ${scheduleTimeText(event)}',
                    key: const Key('exams_card_row_time'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: subStyle,
                  ),
                  if (hasRoomOrSeat) ...[
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Expanded(
                          child: event.location.isNotEmpty
                              ? Text(
                                  event.location,
                                  key: const Key('exams_card_row_location'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: subStyle,
                                )
                              : const SizedBox.shrink(),
                        ),
                        if (seatLabel.isNotEmpty) ...[
                          const SizedBox(width: 8),
                          Text(
                            seatLabel,
                            key: Key('exams_card_seat_${event.id}'),
                            style: subStyle,
                          ),
                        ],
                      ],
                    ),
                  ],
                  if (event.note.trim().isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      event.note.trim(),
                      key: const Key('exams_card_row_note'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TimetableTheme.microStyle(color: colors.hint),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
