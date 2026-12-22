import 'package:flutter/material.dart';

import '../../core/colors.dart';
import 'innovation_credit_models.dart';

const kInnovationColor = Color(0xFFFFB400);

/// 成绩评定的展示文案：平台原话「不及格」对还在攒分的学生太刺眼，改成
/// 中性的「未达标」；其余照页面原文显示。
String gradeLabel(InnovationCredit credit) => switch (credit.gradeKind) {
  InnovationStatusKind.rejected => '未达标',
  _ => credit.grade,
};

/// 成绩评定用的颜色：合格绿、未达标灰（只是还没攒够，不是出了什么错）。
///
/// [palette] 由调用方从 `AppPalette.of(context)` 取，保证深色下跟随提亮。
Color gradeColor(InnovationStatusKind? kind, AppPalette palette) =>
    switch (kind) {
      InnovationStatusKind.approved => palette.success,
      InnovationStatusKind.rejected => palette.hint,
      _ => palette.labelText,
    };

/// 条目状态用的颜色：通过绿、审核中橙、驳回红。
///
/// [palette] 由调用方从 `AppPalette.of(context)` 取，保证深色下跟随提亮。
Color statusColor(InnovationStatusKind kind, AppPalette palette) =>
    switch (kind) {
      InnovationStatusKind.approved => palette.success,
      InnovationStatusKind.pending => palette.warning,
      InnovationStatusKind.rejected => palette.danger,
    };
