import 'dart:ui' show Color;

import 'timetable_colors.dart';
import 'timetable_theme.dart';
import 'timetable_controller.dart';
import 'timetable_models.dart';

/// UI 侧课程色号入口（0-based，全局防重与相邻避撞）。
int courseColorIndex(TimetableController controller, Course course) =>
    controller.colorIndexOf(course);

/// 当前激活的课表色卡定义（内置预设或用户自定义色卡）。
CoursePaletteDefinition coursePaletteFor(TimetableController controller) =>
    controller.activePalette;

/// 课程在当前明暗下的（底色, 文字色）——周视图 / 首页 / 外观 / 选色预览的**唯一**入口：
/// 自选颜色与自动色卡统一由浅色实时换算明暗色对。
CourseColorPair coursePairFor(
  TimetableController controller,
  Course course, {
  bool dark = false,
}) {
  final user = controller.userColorOf(course);
  if (user != null) {
    return TimetableTheme.userCoursePair(Color(user), dark: dark);
  }
  return TimetableTheme.resolveCoursePair(
    controller.colorIndexOf(course),
    controller.activePalette,
    dark: dark,
  );
}

/// 课程原始浅色底色：选色器用它初始化，避免将深色显示色再次换算。
Color courseRawColorFor(TimetableController controller, Course course) {
  final user = controller.userColorOf(course);
  if (user != null) return Color(user);
  return Color(
    controller.activePalette.argbAt(controller.colorIndexOf(course)),
  );
}

/// 当前设置里的内置配色方案枚举（自定义色卡时回退为默认枚举）。
CoursePaletteScheme coursePaletteSchemeFor(TimetableController controller) =>
    coursePaletteSchemeOf(controller.settings.paletteScheme);
