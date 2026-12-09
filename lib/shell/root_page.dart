import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../core/colors.dart';
import '../core/layout/app_pane_layout.dart';
import '../core/navigation/app_navigation.dart';
import 'announcement/announcement_controller.dart';
import 'announcement/announcement_overlay.dart';
import 'shell_bottom_bar.dart';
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
            final viewPadding = MediaQuery.viewPaddingOf(context);
            final layout = AppPaneLayout.resolveGeometry(
              size: size,
              viewPadding: viewPadding,
              displayFeatures: MediaQuery.displayFeaturesOf(context),
            );
            final navigation = widget.navigation;
            final current = navigation.updateLayout(wide: layout.wide);
            final combined = layout.wide && current != 2;
            final showWideBar = layout.wide;
            final reserveNarrowSnackBarSpace =
                !layout.wide && !navigation.hasVisibleDetails(current);
            Widget tabButton(ShellTabItem item) => ShellTabButton(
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
            final barHeight = (showWideBar || reserveNarrowSnackBarSpace)
                ? shellBottomBarHeight(textScaler, region.height)
                : 0.0;
            final paneBarHeight = showWideBar ? barHeight : 0.0;
            Rect contentRect(Rect rect) => Rect.fromLTRB(
              rect.left,
              rect.top,
              rect.right,
              math.max(rect.top, rect.bottom - paneBarHeight),
            );
            final safeRects = <int, Rect>{
              if (combined) ...{
                0: contentRect(layout.home!),
                1: contentRect(layout.study!),
              } else
                current: contentRect(region),
            };
            // 面板背景延伸到系统栏下方，内容避让交给面板内的系统内边距。
            final singleRect = layout.toWindowEdges(contentRect(region), size);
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
            final scaffold = Scaffold(
              extendBody: !layout.wide,
              resizeToAvoidBottomInset: false,
              backgroundColor: palette.pageBg,
              body: Stack(
                children: [
                  for (var index = 0; index < widget.children.length; index++)
                    _pane(
                      index,
                      rects[index] ?? _lastRects[index] ?? singleRect,
                      size,
                      visible: rects.containsKey(index),
                      wide: layout.wide,
                      restoreBottomPadding: !layout.wide,
                      windowViewPadding: viewPadding,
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
              // 宽屏直接挂载真实底栏；窄屏无详情时保留透明占位让全局 SnackBar 悬浮在底栏上方。
              bottomNavigationBar: showWideBar
                  ? SizedBox(
                      height: barSlotHeight,
                      child: Stack(
                        children: [
                          Positioned(
                            left: barLeft,
                            top: 0,
                            width: barRight - barLeft,
                            height: barFillHeight,
                            child: Material(
                              color: palette.surface,
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  border: Border(
                                    top: BorderSide(color: palette.divider),
                                  ),
                                ),
                                child: Padding(
                                  padding: EdgeInsets.only(
                                    left: region.left - barLeft,
                                    right: barRight - region.right,
                                  ),
                                  child: Align(
                                    alignment: Alignment.topCenter,
                                    child: SizedBox(
                                      height: barHeight,
                                      child: Row(
                                        children: [
                                          if (combined &&
                                              layout.separatedByHinge) ...[
                                            SizedBox(
                                              width: layout.home!.width,
                                              child: tabButton(
                                                kWideShellTabs[0],
                                              ),
                                            ),
                                            SizedBox(
                                              width:
                                                  layout.study!.left -
                                                  layout.home!.right,
                                            ),
                                            SizedBox(
                                              width: layout.study!.width,
                                              child: tabButton(
                                                kWideShellTabs[1],
                                              ),
                                            ),
                                          ] else
                                            for (final item in kWideShellTabs)
                                              Expanded(child: tabButton(item)),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    )
                  : reserveNarrowSnackBarSpace
                  ? IgnorePointer(child: SizedBox(height: barSlotHeight))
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
    required bool restoreBottomPadding,
    required EdgeInsets windowViewPadding,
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
                restoreBottomPadding: restoreBottomPadding,
                windowViewPadding: windowViewPadding,
                child: ClipRect(
                  child: NotificationListener<NavigationNotification>(
                    // 隐藏分支的返回通知不能改写 Android 当前窗口的返回登记。
                    onNotification: (_) => !visible,
                    child: widget.children[index],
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
    required this.restoreBottomPadding,
    required this.windowViewPadding,
    required this.child,
  });

  final Rect rect;
  final Size windowSize;
  final bool restoreBottomPadding;
  final EdgeInsets windowViewPadding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    var media = MediaQuery.of(context).copyWith(size: windowSize);
    if (restoreBottomPadding) {
      // 窄屏根壳为全局 SnackBar 挂载底部占位时，Scaffold._addIfNonNull 会对 body
      // 执行 removePadding(removeBottom: true)，连带扣掉 viewPadding.bottom。
      // 用根壳外的真实窗口 viewPadding 还原底部安全区，确保底栏与详情页一致且不跳变。
      final bottomViewPadding = windowViewPadding.bottom;
      final bottomPadding = math.max(
        0.0,
        bottomViewPadding - media.viewInsets.bottom,
      );
      media = media.copyWith(
        viewPadding: media.viewPadding.copyWith(bottom: bottomViewPadding),
        padding: media.padding.copyWith(bottom: bottomPadding),
      );
    }
    return MediaQuery(
      data: AppPaneLayout.mediaForRect(media, rect),
      child: child,
    );
  }
}
