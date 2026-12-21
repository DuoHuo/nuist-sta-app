import 'package:flutter/widgets.dart';

/// 学习页卡片的紧凑展示上下文，避免子卡片直接耦合全局桌面标志。
class StudyCardDensityScope extends InheritedWidget {
  const StudyCardDensityScope({
    super.key,
    required this.compact,
    required super.child,
  });

  /// 当前容器是否要求以紧凑概览样式渲染卡片。
  final bool compact;

  /// 查询当前上下文是否处于紧凑学习概览容器内。
  static bool isCompact(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<StudyCardDensityScope>()
          ?.compact ??
      false;

  @override
  bool updateShouldNotify(StudyCardDensityScope oldWidget) =>
      compact != oldWidget.compact;
}
