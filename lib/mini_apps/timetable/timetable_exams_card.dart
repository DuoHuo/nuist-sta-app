import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/app_manifest.dart';
import '../../core/navigation/app_navigation.dart';
import '../../core/radii.dart';
import 'timetable_controller.dart';
import 'timetable_schedule_event.dart';
import 'timetable_schedule_event_layout.dart';
import 'timetable_theme.dart';

/// 课表考试在主页的直观入口（issue #30）：列出今天起往后的考试（整行最多显示 [TimetableSettings.homeMaxExams] 场，半宽最多显示 2 场，标题仍显示近期总场次并可跳转全部考试列表）。
/// 数据直接复用 [TimetableController.scheduleEvents]（课表同步时已从教务拉取），
/// 不重复请求，点击整张卡片进入考试安排列表。
///
/// 无近期考试时仍保留空态引导卡片（不自动隐藏）；若不需要展示可在「整理首页」中隐藏。

/// [today] 时刻尚未结束的全部考试，按日期升序、同日按开始时间。
/// 独立于课表「显示考试」开关，始终读取已同步的考试。
/// 教务考试与手动 / 课表考试重复时按同一场合并，保留教务条目并补全空字段。
List<ScheduleEvent> upcomingExams(
  TimetableController controller, {
  required DateTime today,
}) => controller.upcomingExamsOn(today);

/// 距今天的天数（today / date 都只取年月日）。date 早于今天返回负数。
int examDaysAway(DateTime today, DateTime date) {
  final t = DateTime(today.year, today.month, today.day);
  final d = DateTime(date.year, date.month, date.day);
  return d.difference(t).inDays;
}

/// 倒计时文案：今天 / 明天 / 后天 / 还有 X 天；已过去 → 「已结束」。
String examCountdownLabel(DateTime today, DateTime date) {
  final n = examDaysAway(today, date);
  if (n < 0) return '已结束';
  if (n == 0) return '今天';
  if (n == 1) return '明天';
  if (n == 2) return '后天';
  return '还有 $n 天';
}

/// 将原始座位号格式化为 `XX号座`；已含「座」字时原样保留，空值返回空串。
String formatExamSeatLabel(String rawSeat) {
  final s = rawSeat.trim();
  if (s.isEmpty) return '';
  if (s.endsWith('座')) return s;
  if (s.endsWith('号')) return '$s座';
  return '$s号座';
}

/// 考试倒计时紧急度标签：
/// - 今天 / 明天：考试色实心胶囊 + 自适应高对比文字
/// - 2–3 天：考试色加粗
/// - 4–7 天：橙色加粗
/// - 其余：中性灰
/// - 已过去：中性灰「已结束」
class ExamCountdownBadge extends StatelessWidget {
  const ExamCountdownBadge({
    super.key,
    required this.today,
    required this.date,
    required this.examAccent,
    this.subduedWeight = false,
  });

  final DateTime today;
  final DateTime date;
  final Color examAccent;

  /// 为 `true` 时降低倒计时文字字重（只用颜色与胶囊底色区分紧急度，不与课程名抢粗重视觉）。
  final bool subduedWeight;

  @override
  Widget build(BuildContext context) {
    final colors = TimetableTheme.colorsOf(context);
    final days = examDaysAway(today, date);
    final label = examCountdownLabel(today, date);
    if (days >= 0 && days <= 1) {
      final fg = TimetableTheme.readableCellText(
        examAccent,
        TimetableTheme.examText,
      );
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: examAccent,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          label,
          maxLines: 1,
          softWrap: false,
          style: TextStyle(
            fontSize: subduedWeight ? 11 : 11.5,
            fontWeight: subduedWeight ? FontWeight.w400 : FontWeight.w600,
            height: 1.15,
            color: fg,
          ),
        ),
      );
    }
    final Color color;
    final FontWeight weight;
    if (days >= 2 && days <= 3) {
      color = TimetableTheme.readableCellText(colors.surface, examAccent);
      weight = subduedWeight ? FontWeight.w400 : FontWeight.w600;
    } else if (days >= 4 && days <= 7) {
      color = TimetableTheme.readableCellText(colors.surface, colors.warning);
      weight = subduedWeight ? FontWeight.w400 : FontWeight.w600;
    } else {
      color = colors.hint;
      weight = subduedWeight ? FontWeight.w300 : FontWeight.w400;
    }
    return Text(
      label,
      maxLines: 1,
      softWrap: false,
      style: TextStyle(
        fontSize: subduedWeight ? 11 : (days > 7 || days < 0 ? 11.5 : 12),
        fontWeight: weight,
        height: 1.15,
        color: color,
      ),
    );
  }
}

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

/// 考试页面在下一场考试结束或跨天时刷新，后台暂停、回前台立即重算。
mixin ExamTimeRefresh<T extends StatefulWidget> on State<T> {
  TimetableController get examController;
  DateTime examNow();

  Timer? _examTimer;
  AppLifecycleListener? _examLifecycle;

  @override
  void initState() {
    super.initState();
    examController.addListener(_scheduleExamRefresh);
    _examLifecycle = AppLifecycleListener(
      onResume: _refreshExamTime,
      onPause: () => _examTimer?.cancel(),
      onHide: () => _examTimer?.cancel(),
    );
    _scheduleExamRefresh();
  }

  void _refreshExamTime() {
    if (!mounted) return;
    setState(() {});
    _scheduleExamRefresh();
  }

  void _scheduleExamRefresh() {
    _examTimer?.cancel();
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle == AppLifecycleState.paused ||
        lifecycle == AppLifecycleState.hidden ||
        lifecycle == AppLifecycleState.detached) {
      return;
    }
    final now = examNow();
    final exams = examController.upcomingExamsOn(now);
    if (exams.isEmpty) return;
    var next = DateTime(now.year, now.month, now.day + 1);
    for (final exam in exams) {
      if (exam.endAt.isBefore(next)) next = exam.endAt;
    }
    _examTimer = Timer(next.difference(now), _refreshExamTime);
  }

  @override
  void dispose() {
    examController.removeListener(_scheduleExamRefresh);
    _examLifecycle?.dispose();
    _examTimer?.cancel();
    super.dispose();
  }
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
        final radius = BorderRadius.circular(AppRadii.of(context).card);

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
