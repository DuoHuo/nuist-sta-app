import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:go_router/go_router.dart';

import '../core/app_registry.dart';
import '../core/colors.dart';
import '../core/layout/app_pane_layout.dart';
import '../core/navigation/app_navigation.dart';
import 'announcement/announcement_controller.dart';
import 'announcement/announcement_overlay.dart';
import 'desktop_toolbar.dart';
import 'update/update_controller.dart';

/// 按窗口宽度展示一个或两个分支，各导航器始终留在同一个 Stack 槽位。
class RootPage extends StatefulWidget {
  const RootPage({
    super.key,
    required this.navigationShell,
    required this.registry,
    required this.navigation,
    required this.children,
    this.updates,
    this.announcements,
  });

  final StatefulNavigationShell navigationShell;
  final AppRegistry registry;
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
  final _lastBarSpecs = <int, _BranchBarSpec>{};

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
    if (scope == null ||
        scope.navigation != widget.navigation ||
        !widget.navigation.needsInteraction(scope.branch)) {
      return;
    }
    void apply() {
      if (!mounted ||
          !focusContext.mounted ||
          FocusManager.instance.primaryFocus != focus) {
        return;
      }
      final currentScope = AppNavigationScope.readOf(focusContext);
      if (currentScope == null ||
          currentScope.navigation != widget.navigation ||
          !widget.navigation.needsInteraction(currentScope.branch)) {
        return;
      }
      widget.navigation.interact(currentScope.branch);
    }

    final phase = SchedulerBinding.instance.schedulerPhase;
    if (phase == SchedulerPhase.idle ||
        phase == SchedulerPhase.postFrameCallbacks) {
      scheduleMicrotask(apply);
    } else {
      // 当前已在帧执行管线中，帧尾自然触发，无需额外 scheduleFrame()。
      WidgetsBinding.instance.addPostFrameCallback((_) => apply());
    }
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
              enableDesktop:
                  !kIsWeb && defaultTargetPlatform == TargetPlatform.windows,
              size: size,
              viewPadding: MediaQuery.viewPaddingOf(context),
              displayFeatures: MediaQuery.displayFeaturesOf(context),
            );
            final navigation = widget.navigation;
            final desktopChrome = layout.desktopChrome;
            final current = navigation.updateLayout(
              wide: layout.wide,
              desktopChrome: desktopChrome,
            );
            final combined =
                layout.wide &&
                navigation.isVisible(0) &&
                navigation.isVisible(1);
            final toolbarHeight = desktopChrome
                ? DesktopToolbar.heightOf(context, overview: combined)
                : 0.0;
            final selectedBranch = layout.wide
                ? (current == 2 ? 2 : 0)
                : current;
            final region = desktopChrome || combined
                ? layout.region
                : current == 2
                ? layout.windowRegion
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
            final effectiveToolbarHeight = desktopChrome
                ? math.min(toolbarHeight, layout.windowRegion.height)
                : 0.0;
            Rect paneRect(Rect rect) => desktopChrome
                ? Rect.fromLTRB(
                    rect.left,
                    math.min(rect.bottom, rect.top + effectiveToolbarHeight),
                    rect.right,
                    rect.bottom,
                  )
                : layout.toWindowEdges(rect, size);
            final singleRect = paneRect(region);
            final rects = <int, Rect>{
              for (final entry in safeRects.entries)
                entry.key: paneRect(entry.value),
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
            _BranchBarSpec barSpecFor(
              int index,
              Rect paneRect, {
              required bool visible,
            }) {
              final next = _BranchBarSpec(
                branch: index,
                wide: layout.wide,
                combined: combined,
                selectedBranch: selectedBranch,
                barHeight: barHeight,
                barSlotHeight: barSlotHeight,
              );
              if (visible) {
                _lastBarSpecs[index] = next;
                return next;
              }
              final cached = _lastBarSpecs[index];
              if (cached != null && cached.barSlotHeight <= paneRect.height) {
                return cached;
              }
              _lastBarSpecs[index] = next;
              return next;
            }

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
                  if (!desktopChrome)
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
                      rects[index] ??
                          (desktopChrome
                              ? singleRect
                              : _lastRects[index] ?? singleRect),
                      size,
                      visible: rects.containsKey(index),
                      wide: layout.wide,
                      desktopChrome: desktopChrome,
                      barSpec: barSpecFor(
                        index,
                        rects[index] ?? _lastRects[index] ?? singleRect,
                        visible: rects.containsKey(index),
                      ),
                    ),
                  if (desktopChrome)
                    Positioned(
                      left: layout.windowRegion.left,
                      top: layout.windowRegion.top,
                      right: size.width - layout.windowRegion.right,
                      height: effectiveToolbarHeight,
                      child: ClipRect(
                        child: OverflowBox(
                          alignment: Alignment.topCenter,
                          minHeight: toolbarHeight,
                          maxHeight: toolbarHeight,
                          child: DesktopToolbar(
                            registry: widget.registry,
                            navigation: navigation,
                            current: current,
                            wide: layout.wide,
                            overview: combined,
                            updates:
                                widget.updates ?? UpdateController.instance,
                            announcements: widget.announcements,
                          ),
                        ),
                      ),
                    ),
                  if (!desktopChrome &&
                      combined &&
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
                  !desktopChrome &&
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
    required bool desktopChrome,
    required _BranchBarSpec barSpec,
  }) => Positioned.fromRect(
    key: ValueKey('app-pane-$index'),
    rect: rect,
    child: AppNavigationScope(
      navigation: widget.navigation,
      branch: index,
      visible: visible,
      wide: wide,
      desktopChrome: desktopChrome,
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
                    // 隐藏分支的返回通知不能改写 Android 当前窗口的返回登记；
                    // 可见分支内 PopScope 变化时同步外层返回接管状态。
                    onNotification: (_) {
                      if (!visible) return true;
                      widget.navigation.syncBackRegistration();
                      return false;
                    },
                    child: _BranchRootFrame(
                      spec: barSpec,
                      navigation: widget.navigation,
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
    bottomNavigationBar: AppNavigationScope.desktopChromeOf(context)
        ? null
        : const _BranchBottomBar(),
  );
}

/// 单个面板底栏的不可变配置值对象，仅在真实展示变化时触发底栏重建。
@immutable
class _BranchBarSpec {
  const _BranchBarSpec({
    required this.branch,
    required this.wide,
    required this.combined,
    required this.selectedBranch,
    required this.barHeight,
    required this.barSlotHeight,
  });

  final int branch;
  final bool wide;
  final bool combined;
  final int selectedBranch;
  final double barHeight;
  final double barSlotHeight;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _BranchBarSpec &&
          branch == other.branch &&
          wide == other.wide &&
          combined == other.combined &&
          selectedBranch == other.selectedBranch &&
          barHeight == other.barHeight &&
          barSlotHeight == other.barSlotHeight;

  @override
  int get hashCode => Object.hash(
    branch,
    wide,
    combined,
    selectedBranch,
    barHeight,
    barSlotHeight,
  );
}

class _BranchRootFrame extends InheritedWidget {
  const _BranchRootFrame({
    required this.spec,
    required this.navigation,
    required super.child,
  });

  final _BranchBarSpec spec;
  final AppNavigationController navigation;

  @override
  bool updateShouldNotify(_BranchRootFrame oldWidget) =>
      spec != oldWidget.spec || navigation != oldWidget.navigation;
}

class _BranchBottomBar extends StatelessWidget {
  const _BranchBottomBar();

  @override
  Widget build(BuildContext context) {
    final frame = context
        .dependOnInheritedWidgetOfExactType<_BranchRootFrame>()!;
    final spec = frame.spec;
    final navigation = frame.navigation;
    final palette = AppPalette.of(context);
    final items = spec.combined && spec.branch < 2
        ? [_RootPageState._wideItems[spec.branch]]
        : spec.wide
        ? _RootPageState._wideItems
        : _RootPageState._phoneItems;
    return SizedBox(
      height: spec.barSlotHeight,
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
                height: spec.barHeight,
                child: Row(
                  children: [
                    for (final item in items)
                      Expanded(
                        child: _TabButton(
                          item: item,
                          selected: item.branch == spec.selectedBranch,
                          onTap: () => navigation.showBranch(item.branch),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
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
