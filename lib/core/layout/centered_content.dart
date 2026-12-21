import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// 单栏表单/设置页在宽屏下的统一居中最大宽度与边距工具。
abstract final class AppContentWidth {
  /// 单栏设置、个人资料、关于等页面的默认最大内容宽度。
  static const double narrowMaxWidth = 680.0;

  /// 根据容器可用宽度计算对称水平内边距，保持滚动条贴近窗口右边缘。
  static double horizontalInset(
    double availableWidth, {
    double maxWidth = narrowMaxWidth,
    double minInset = 16.0,
  }) => math.max(minInset, (availableWidth - maxWidth) / 2);
}

/// 按父容器约束为单栏滚动列表提供统一居中最大宽度的构造器。
class CenteredListScope extends StatelessWidget {
  const CenteredListScope({
    super.key,
    required this.builder,
    this.maxWidth = AppContentWidth.narrowMaxWidth,
    this.minHorizontalPadding = 16.0,
  });

  final double maxWidth;
  final double minHorizontalPadding;
  final Widget Function(BuildContext context, double horizontalPadding) builder;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => builder(
      context,
      AppContentWidth.horizontalInset(
        constraints.maxWidth,
        maxWidth: maxWidth,
        minInset: minHorizontalPadding,
      ),
    ),
  );
}
