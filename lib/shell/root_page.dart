import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../core/colors.dart';
import '../core/layout/app_pane_layout.dart';
import '../core/navigation/app_navigation.dart';
import 'announcement/announcement_controller.dart';
import 'announcement/announcement_overlay.dart';
import 'update/update_controller.dart';

/// 按窗口宽度展示一个或两个分支，各导航器始终留在同一个 Stack 槽位。
class RootPage extends StatefulWidget {
  const RootPage({
    super.key,
    required this.navigationShell,
    required this.navigation,
    required this.children,
    this.updates,
    this.announcements,
  });

  final StatefulNavigationShell navigationShell;
  final AppNavigationController navigation;
  final List<Widget> children;

  /// 宽屏全局通知入口与首页共用的控制器。
  final UpdateController? updates;
  final AnnouncementController? announcements;

  @override
  State<RootPage> createState() => _RootPageState();
}

class _RootPageState extends State<RootPage> {
  final _lastRects = <int, Rect>{};

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_recordInputFocus);
  }

  void _recordInputFocus() {
    final focus = FocusManager.instance.primaryFocus;
    final focusContext = focus?.context;
    if (focusContext == null || !focusContext.mounted) return;
    // 只记录真实输入焦点，忽略预加载导航器自动取得的 FocusScope 焦点。
    if (focusContext.widget is! EditableText &&
        focusContext.findAncestorWidgetOfExactType<EditableText>() == null) {
      return;
    }
    final scope = AppNavigationScope.readOf(focusContext);
    if (scope == null || scope.navigation != widget.navigation) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !focusContext.mounted ||
          FocusManager.instance.primaryFocus != focus) {
        return;
      }
      widget.navigation.interact(scope.branch);
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_recordInputFocus);
    super.dispose();
  }

  static const _phoneItems = <_TabItem>[
    _TabItem(Icons.home_outlined, Icons.home, '首页', 0),
    _TabItem(Icons.school_outlined, Icons.school, '学习', 1),
    _TabItem(Icons.person_outline, Icons.person, '我的', 2),
  ];
  static const _wideItems = <_TabItem>[
    _TabItem(Icons.dashboard_outlined, Icons.dashboard, '首页+学习', 0),
    _TabItem(Icons.person_outline, Icons.person, '我的', 2),
  ];

  @override
  Widget build(BuildContext context) {
    return BackButtonListener(
      onBackButtonPressed: widget.navigation.handleBack,
      child: ListenableBuilder(
        listenable: widget.navigation,
        builder: (context, _) => LayoutBuilder(
          builder: (context, constraints) {
            final palette = AppPalette.of(context);
            final size = constraints.biggest;
            final textScaler = MediaQuery.textScalerOf(context);
            final layout = AppPaneLayout.resolveGeometry(
              size: size,
              viewPadding: MediaQuery.viewPaddingOf(context),
              displayFeatures: MediaQuery.displayFeaturesOf(context),
            );
            final navigation = widget.navigation;
            final current = navigation.updateLayout(wide: layout.wide);
            final combined = layout.wide && current != 2;
            Widget tabButton(_TabItem item) => _TabButton(
              item: item,
              selected: layout.wide
                  ? (item.branch == 2) == (current == 2)
                  : item.branch == current,
              onTap: () => navigation.showBranch(item.branch),
            );
            final region = current == 2
                ? layout.windowRegion
                : combined
                ? layout.region
                : layout.singleRegion;
            final barHeight = math
                .max(56.0, 30 + textScaler.scale(10))
                .clamp(0.0, region.height);
            final safeRects = <int, Rect>{
              if (combined) ...{
                0: layout.home!,
                1: layout.study!,
              } else
                current: region,
            };
            // 面板背景延伸到系统栏下方，内容避让交给面板内的系统内边距。
            final singleRect = layout.toWindowEdges(region, size);
            final rects = <int, Rect>{
              for (final entry in safeRects.entries)
                entry.key: layout.toWindowEdges(entry.value, size),
            };
            _lastRects.addAll(rects);
            // 底栏背景同样延伸到导航栏和两侧系统栏下方，按钮留在安全区内。
            final barLeft = region.left <= layout.windowRegion.left
                ? 0.0
                : region.left;
            final barRight = region.right >= layout.windowRegion.right
                ? size.width
                : region.right;
            final barSlotHeight = size.height - region.bottom + barHeight;
            final barFillHeight = region.bottom >= layout.windowRegion.bottom
                ? barSlotHeight
                : barHeight;
            Widget paneBar(int index) => SizedBox(
              height: barSlotHeight,
              child: Material(
                color: palette.surface,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border(top: BorderSide(color: palette.divider)),
                  ),
                  child: SafeArea(
                    top: false,
                    bottom: false,
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: SizedBox(
                        height: barHeight,
                        child: Row(
                          children: [
                            for (final item
                                in combined && index < 2
                                    ? [_wideItems[index]]
                                    : layout.wide
                                    ? _wideItems
                                    : _phoneItems)
                              Expanded(child: tabButton(item)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            );
            final barBackground = IgnorePointer(
              child: Stack(
                children: [
                  Positioned(
                    left: barLeft,
                    top: 0,
                    width: barRight - barLeft,
                    height: barFillHeight,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: palette.surface,
                        border: Border(top: BorderSide(color: palette.divider)),
                      ),
                    ),
                  ),
                ],
              ),
            );
            final scaffold = Scaffold(
              resizeToAvoidBottomInset: false,
              extendBody: true,
              backgroundColor: palette.pageBg,
              body: Stack(
                children: [
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: barSlotHeight,
                    child: barBackground,
                  ),
                  for (var index = 0; index < widget.children.length; index++)
                    _pane(
                      index,
                      rects[index] ?? _lastRects[index] ?? singleRect,
                      size,
                      visible: rects.containsKey(index),
                      wide: layout.wide,
                      bottomBar: paneBar(index),
                    ),
                  if (combined &&
                      !(navigation.branchNavigatorKeys[1].currentState
                              ?.canPop() ??
                          false))
                    Positioned(
                      left: safeRects[1]!.right - kMinInteractiveDimension,
                      top: safeRects[1]!.top,
                      width: kMinInteractiveDimension,
                      height: kToolbarHeight,
                      child: Center(
                        // 全局入口不改变活动栏，弹层也由根导航器统一管理。
                        child: AnnouncementBell(
                          updates: widget.updates ?? UpdateController.instance,
                          controller: widget.announcements,
                        ),
                      ),
                    ),
                ],
              ),
              // 全局提示只避让仍有底栏可见的面板，详情退场期间沿用详情布局。
              bottomNavigationBar:
                  safeRects.keys.any(
                    (index) => !navigation.hasVisibleDetails(index),
                  )
                  ? SizedBox(height: barSlotHeight)
                  : null,
            );
            // 面板切换只改变可见性，也要通知根路由更新系统返回登记。
            // 仅有可见详情、内部保护或弹层时接管，耗尽后立即恢复系统退出。
            return PopScope(canPop: !navigation.canHandleBack, child: scaffold);
          },
        ),
      ),
    );
  }

  Widget _pane(
    int index,
    Rect rect,
    Size windowSize, {
    required bool visible,
    required bool wide,
    required Widget bottomBar,
  }) => Positioned.fromRect(
    key: ValueKey('app-pane-$index'),
    rect: rect,
    child: AppNavigationScope(
      navigation: widget.navigation,
      branch: index,
      visible: visible,
      wide: wide,
      child: Offstage(
        offstage: !visible,
        child: TickerMode(
          enabled: visible,
          child: FocusScope(
            canRequestFocus: visible,
            onKeyEvent: (_, event) {
              widget.navigation.interact(index);
              return KeyEventResult.ignored;
            },
            child: Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: (_) => widget.navigation.interact(index),
              child: _PaneMediaQuery(
                rect: rect,
                windowSize: windowSize,
                child: ClipRect(
                  child: NotificationListener<NavigationNotification>(
                    // 隐藏分支的返回通知不能改写 Android 当前窗口的返回登记。
                    onNotification: (_) => !visible,
                    child: _BranchRootFrame(
                      bottomBar: bottomBar,
                      child: widget.children[index],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// 完整窗口配置的订阅留在面板内，键盘变化不触发根壳几何重算。
class _PaneMediaQuery extends StatelessWidget {
  const _PaneMediaQuery({
    required this.rect,
    required this.windowSize,
    required this.child,
  });

  final Rect rect;
  final Size windowSize;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    return MediaQuery(
      data: AppPaneLayout.mediaForRect(
        media.copyWith(
          size: windowSize,
          // extendBody 为全局提示保留的底栏高度不属于页面系统安全区。
          padding: media.padding.copyWith(
            bottom: math.min(media.padding.bottom, media.viewPadding.bottom),
          ),
        ),
        rect,
      ),
      child: child,
    );
  }
}

/// 底栏固定属于分支根页，详情路由从上方覆盖整个面板。
class AppBranchRootPage extends StatelessWidget {
  const AppBranchRootPage({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Scaffold(
    resizeToAvoidBottomInset: false,
    body: child,
    bottomNavigationBar: context
        .dependOnInheritedWidgetOfExactType<_BranchRootFrame>()!
        .bottomBar,
  );
}

class _BranchRootFrame extends InheritedWidget {
  const _BranchRootFrame({required this.bottomBar, required super.child});

  final Widget bottomBar;

  @override
  bool updateShouldNotify(_BranchRootFrame oldWidget) =>
      bottomBar != oldWidget.bottomBar;
}

class _TabItem {
  const _TabItem(this.icon, this.activeIcon, this.label, this.branch);

  final IconData icon;
  final IconData activeIcon;
  final String label;
  final int branch;
}

class _TabButton extends StatelessWidget {
  const _TabButton({
    required this.item,
    required this.selected,
    required this.onTap,
  });

  final _TabItem item;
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
