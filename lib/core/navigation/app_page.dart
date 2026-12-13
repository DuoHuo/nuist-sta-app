import 'package:flutter/material.dart';

import 'app_navigation.dart';

/// 普通 Material 页面，保留主题转场并只让返回目标栏接受页面手势。
class AppPage<T> extends MaterialPage<T> {
  const AppPage({
    required super.child,
    super.key,
    super.name,
    super.arguments,
    super.restorationId,
    super.maintainState,
    super.fullscreenDialog,
    super.allowSnapshotting,
    super.canPop,
    super.onPopInvoked,
    this.navigation,
    this.isShellRoot = false,
    this.directLaunch = false,
  });

  final AppNavigationController? navigation;

  /// 壳根页的嵌套返回由协调器处理，隐藏分支不能阻止系统退出。
  final bool isShellRoot;

  /// 系统入口直接展示内容，同时保留退出转场与所属栏的预测性返回。
  final bool directLaunch;

  @override
  Route<T> createRoute(BuildContext context) => _AppPageBasedRoute<T>(this);
}

/// 直接 Navigator.push 的页面也沿用同一返回协调，独立宿主不受影响。
class AppPageRoute<T> extends MaterialPageRoute<T> with _CoordinatedBack<T> {
  AppPageRoute({
    required super.builder,
    super.settings,
    super.requestFocus,
    super.maintainState,
    super.fullscreenDialog,
    super.allowSnapshotting,
    super.barrierDismissible,
  });

  @override
  AppNavigationController? get navigation =>
      AppNavigationScope.readOf(navigator!.context)?.navigation;
}

class _AppPageBasedRoute<T> extends PageRoute<T>
    with MaterialRouteTransitionMixin<T>, _CoordinatedBack<T> {
  _AppPageBasedRoute(AppPage<T> page)
    : super(settings: page, allowSnapshotting: page.allowSnapshotting);

  AppPage<T> get _page => settings as AppPage<T>;

  @override
  AppNavigationController? get navigation =>
      _page.navigation ??
      AppNavigationScope.readOf(navigator!.context)?.navigation;

  @override
  Widget buildContent(BuildContext context) => _page.child;

  @override
  bool get maintainState => _page.maintainState;

  @override
  bool get fullscreenDialog => _page.fullscreenDialog;

  @override
  Duration get transitionDuration =>
      _page.directLaunch ? Duration.zero : super.transitionDuration;

  @override
  TickerFuture didPush() {
    final result = super.didPush();
    if (_page.directLaunch) {
      // 入场已完成（transitionDuration 为 zero），将 controller.duration
      // 恢复为标准转场时长，确保后续取消预测性返回手势时平滑回弹。
      // 返回时长不单独覆盖，与普通页面一样跟随「动画速率」。
      controller?.duration = super.transitionDuration;
    }
    return result;
  }

  @override
  RoutePopDisposition get popDisposition {
    // go_router 为所有常驻分支登记 PopScope，包括隐藏的详情栈。
    // 根路由按可见栈登记平台返回能力，不能让预加载分支取消 Android 回调。
    // BackButtonListener 处理可见栏；可见栈耗尽后才交给系统退出。
    // 业务表单和全局弹层仍使用各自路由的 PopScope，不经过此例外。
    if (_page.isShellRoot && isFirst) {
      return navigation?.canHandleBack == true
          ? RoutePopDisposition.doNotPop
          : RoutePopDisposition.bubble;
    }
    return super.popDisposition;
  }
}

/// 将正在退场的协调路由动画推进至结束，避免分支切到后台后冻结半退场帧。
void finishExitingRouteAnimation(Route<dynamic> route) {
  if (route is _CoordinatedBack) {
    route._finishExitingAnimation();
  }
}

mixin _CoordinatedBack<T> on PageRoute<T> {
  AppNavigationController? get navigation;

  void _finishExitingAnimation() {
    final c = controller;
    if (c != null && c.status == AnimationStatus.reverse) {
      c.value = c.lowerBound;
    }
  }

  @override
  bool get popGestureEnabled =>
      super.popGestureEnabled && (navigation?.isBackTarget(navigator!) ?? true);

  @override
  void handleCancelBackGesture() {
    // 手势中被新页面盖住时，框架不会恢复非当前路由的控制器。
    // 保留在栈里的页面必须恢复完整状态；已弹出的路由继续正常退场。
    if (!isCurrent && isActive) controller?.value = 1;
    super.handleCancelBackGesture();
  }

  @override
  void handleStartBackGesture({double progress = 0.0}) {
    navigation?.beginGesture(navigator!);
    super.handleStartBackGesture(progress: progress);
  }
}
