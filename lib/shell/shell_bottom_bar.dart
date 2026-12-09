import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/colors.dart';
import '../core/navigation/app_navigation.dart';

/// 底部导航栏页签定义。
class ShellTabItem {
  const ShellTabItem(this.icon, this.activeIcon, this.label, this.branch);

  final IconData icon;
  final IconData activeIcon;
  final String label;
  final int branch;
}

/// 窄屏（手机）底部页签列表。
const kPhoneShellTabs = <ShellTabItem>[
  ShellTabItem(Icons.home_outlined, Icons.home, '首页', 0),
  ShellTabItem(Icons.school_outlined, Icons.school, '学习', 1),
  ShellTabItem(Icons.person_outline, Icons.person, '我的', 2),
];

/// 宽屏双栏底部页签列表。
const kWideShellTabs = <ShellTabItem>[
  ShellTabItem(Icons.dashboard_outlined, Icons.dashboard, '首页+学习', 0),
  ShellTabItem(Icons.person_outline, Icons.person, '我的', 2),
];

/// 按文字缩放计算底部导航栏内容区高度（不含系统底部安全区）。
double shellBottomBarHeight(TextScaler textScaler, double maxHeight) =>
    math.max(56.0, 30 + textScaler.scale(10)).clamp(0.0, maxHeight);

/// 底部导航栏单个页签按钮。
class ShellTabButton extends StatelessWidget {
  const ShellTabButton({
    super.key,
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final ShellTabItem item;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final color = selected ? palette.accent : palette.tabInactive;
    return Semantics(
      button: true,
      selected: selected,
      label: item.label,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(selected ? item.activeIcon : item.icon, color: color),
            const SizedBox(height: 2),
            Text(item.label, style: TextStyle(color: color, fontSize: 10)),
          ],
        ),
      ),
    );
  }
}

/// 窄屏根页签底部导航栏。
///
/// 挂载在首页、学习、我的各自 Route 0 `Scaffold.bottomNavigationBar` 上，
/// 并直接订阅路由的 `secondaryAnimation` 在退出详情页时从底部平滑弹出。
class ShellBottomBar extends StatelessWidget {
  const ShellBottomBar({super.key});

  /// 仅在窄屏且处于壳分支上下文中返回底栏；宽屏或独立测试环境返回 `null`。
  static Widget? maybeForRootTab(BuildContext context) {
    final scope = AppNavigationScope.maybeOf(context);
    if (scope == null || scope.wide) return null;
    return const ShellBottomBar();
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppNavigationScope.maybeOf(context);
    if (scope == null || scope.wide) return const SizedBox.shrink();
    final palette = AppPalette.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    final viewPadding = MediaQuery.viewPaddingOf(context);
    final size = MediaQuery.sizeOf(context);
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final availableHeight = math.max(
      0.0,
      size.height - viewPadding.top - viewPadding.bottom,
    );
    final barHeight = shellBottomBarHeight(textScaler, availableHeight);

    final bar = Material(
      color: palette.surface,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: palette.divider)),
        ),
        child: Padding(
          padding: EdgeInsets.only(
            left: viewPadding.left,
            right: viewPadding.right,
            bottom: viewPadding.bottom,
          ),
          child: SizedBox(
            height: barHeight,
            child: Row(
              children: [
                for (final item in kPhoneShellTabs)
                  Expanded(
                    child: ShellTabButton(
                      item: item,
                      selected: item.branch == scope.branch,
                      onTap: () => scope.navigation.showBranch(item.branch),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );

    final secondaryAnimation = ModalRoute.of(context)?.secondaryAnimation;
    if (disableAnimations || secondaryAnimation == null) {
      return bar;
    }

    // 仅以单一连续函数 easeInCubic(t) 映射位移比例：
    // 返回时 (1 -> 0) 等价于 easeOutCubic 快速弹出并柔和落位，
    // 手势中途取消或提交也不会因状态切换产生曲线跳变。
    return ClipRect(
      child: AnimatedBuilder(
        animation: secondaryAnimation,
        child: bar,
        builder: (context, child) {
          final t = secondaryAnimation.value.clamp(0.0, 1.0);
          final dy = Curves.easeInCubic.transform(t);
          return FractionalTranslation(
            translation: Offset(0, dy),
            child: child,
          );
        },
      ),
    );
  }
}
