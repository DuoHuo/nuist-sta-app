import 'package:flutter/material.dart';

import '../../core/colors.dart';

// 时间格式化已上收到 core，这里转发一份，电费页面的 import 不用改。
export '../../core/time_format.dart'
    show formatShortTime, formatFullTime, formatMonthDay;

/// 电费小程序自己的配色。
///
/// 浅色取值与设计稿一致（也就是 [AppColors] 的那两个语义色），深色下跟随
/// [AppPalette] 提亮，所以这里只做一层按色板取值的转发：调用方用
/// [ElecColors.of] 拿到一份配色，不必在各处自己判断明暗。
@immutable
class ElecColors {
  const ElecColors._({
    required this.warning,
    required this.warningText,
    required this.danger,
  });

  /// 低电量图标 / 警戒线。
  final Color warning;

  /// 低电量文字语义色：浅色白底上压深以提高文字对比度，深色直接沿用 [warning]。
  final Color warningText;

  /// 已欠费（余额为负）。
  final Color danger;

  /// 按当前色板取电费配色；[palette] 由 `AppPalette.of(context)` 得到。
  factory ElecColors.of(AppPalette palette) => ElecColors._(
    warning: palette.warning,
    warningText: palette.isDark
        ? palette.warning
        : Color.lerp(palette.warning, palette.titleText, 0.32)!,
    danger: palette.danger,
  );
}

/// 「23.45」：最多两位小数，去掉无意义的尾零，并将接近 0 的负零规整为 `0`。
String formatKwh(double kwh) {
  final normalized = kwh.abs() < 0.005 ? 0.0 : kwh;
  final s = normalized.toStringAsFixed(2);
  return s.contains('.') ? s.replaceFirst(RegExp(r'\.?0+$'), '') : s;
}

/// 带符号电量变化：正数形如 `+100` / `+12.5`，负数形如 `-4.5`，零变化为 `0`。
String formatSignedKwh(double delta) {
  if (delta.abs() < 0.005) return '0';
  final body = formatKwh(delta.abs());
  return delta > 0 ? '+$body' : '-$body';
}

/// 中文短星期：`周一`～`周日`。
String formatWeekdayShort(DateTime date) {
  const names = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
  return names[(date.weekday - 1).clamp(0, 6)];
}

/// 「14:32」，同日明细和摘要条展示时刻用。
String formatTimeHm(DateTime time) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(time.hour)}:${two(time.minute)}';
}
