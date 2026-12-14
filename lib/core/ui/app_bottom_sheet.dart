import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

const double _kDefaultScrollControlDisabledMaxHeightRatio = 9.0 / 16.0;

/// 显示模态底部弹层。
///
/// 参数与 [showModalBottomSheet] 保持一致，内部使用 [AppModalBottomSheetRoute]。
/// 半屏弹层不接入 Android 预测性返回跟手缩放，系统返回按标准路径直接关闭弹层；
/// 同时在系统截屏、失焦或触控取消打断拖拽时自动恢复弹层状态，避免卡在半拖位置。
Future<T?> showAppModalBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  Color? backgroundColor,
  String? barrierLabel,
  double? elevation,
  ShapeBorder? shape,
  Clip? clipBehavior,
  BoxConstraints? constraints,
  Color? barrierColor,
  bool isScrollControlled = false,
  double scrollControlDisabledMaxHeightRatio =
      _kDefaultScrollControlDisabledMaxHeightRatio,
  bool useRootNavigator = false,
  bool isDismissible = true,
  bool enableDrag = true,
  bool? showDragHandle,
  bool useSafeArea = false,
  RouteSettings? routeSettings,
  AnimationController? transitionAnimationController,
  Offset? anchorPoint,
  AnimationStyle? sheetAnimationStyle,
  bool? requestFocus,
}) {
  assert(debugCheckHasMediaQuery(context));
  assert(debugCheckHasMaterialLocalizations(context));

  final navigator = Navigator.of(context, rootNavigator: useRootNavigator);
  final localizations = MaterialLocalizations.of(context);
  return navigator.push(
    AppModalBottomSheetRoute<T>(
      builder: builder,
      capturedThemes: InheritedTheme.capture(
        from: context,
        to: navigator.context,
      ),
      isScrollControlled: isScrollControlled,
      scrollControlDisabledMaxHeightRatio: scrollControlDisabledMaxHeightRatio,
      barrierLabel: barrierLabel ?? localizations.scrimLabel,
      barrierOnTapHint: localizations.scrimOnTapHint(
        localizations.bottomSheetLabel,
      ),
      backgroundColor: backgroundColor,
      elevation: elevation,
      shape: shape,
      clipBehavior: clipBehavior,
      constraints: constraints,
      isDismissible: isDismissible,
      modalBarrierColor:
          barrierColor ?? Theme.of(context).bottomSheetTheme.modalBarrierColor,
      enableDrag: enableDrag,
      showDragHandle: showDragHandle,
      settings: routeSettings,
      transitionAnimationController: transitionAnimationController,
      anchorPoint: anchorPoint,
      useSafeArea: useSafeArea,
      sheetAnimationStyle: sheetAnimationStyle,
      requestFocus: requestFocus,
    ),
  );
}

/// 统一模态底部弹层路由。
///
/// 不接管 Android 预测性返回手势，并在三指截屏、系统浮层打断、应用失焦或上层
/// 路由遮挡后恢复可能停留在半途的拖拽动画，防止半屏窗口卡住。
class AppModalBottomSheetRoute<T> extends ModalBottomSheetRoute<T> {
  AppModalBottomSheetRoute({
    required super.builder,
    super.capturedThemes,
    super.barrierLabel,
    super.barrierOnTapHint,
    super.backgroundColor,
    super.elevation,
    super.shape,
    super.clipBehavior,
    super.constraints,
    super.modalBarrierColor,
    super.isDismissible = true,
    super.enableDrag = true,
    super.showDragHandle,
    required super.isScrollControlled,
    super.scrollControlDisabledMaxHeightRatio =
        _kDefaultScrollControlDisabledMaxHeightRatio,
    super.settings,
    super.transitionAnimationController,
    super.anchorPoint,
    super.useSafeArea = false,
    super.sheetAnimationStyle,
    super.requestFocus,
  });

  /// 若弹层仍处于活跃状态、未在退场且动画停在半拖位置，则恢复至完全展开。
  void _recoverStuckDrag() {
    final c = controller;
    if (c == null || !isActive || !isCurrent) return;
    if (c.status == AnimationStatus.reverse) return;
    if (!c.isAnimating && c.value < c.upperBound) {
      c.forward();
    }
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final base = super.buildTransitions(
      context,
      animation,
      secondaryAnimation,
      child,
    );
    return _BottomSheetInteractionGuard(route: this, child: base);
  }
}

/// 防止半屏弹层在三指下滑截屏、系统浮层失焦或被上层路由打断后卡在半拖态。
class _BottomSheetInteractionGuard extends StatefulWidget {
  const _BottomSheetInteractionGuard({
    required this.route,
    required this.child,
  });

  final AppModalBottomSheetRoute<dynamic> route;
  final Widget child;

  @override
  State<_BottomSheetInteractionGuard> createState() =>
      _BottomSheetInteractionGuardState();
}

class _BottomSheetInteractionGuardState
    extends State<_BottomSheetInteractionGuard>
    with WidgetsBindingObserver {
  final Set<int> _activePointers = <int>{};
  bool _recoveryScheduled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.route.secondaryAnimation?.addStatusListener(_onSecondaryStatus);
  }

  @override
  void didUpdateWidget(_BottomSheetInteractionGuard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.route != widget.route) {
      oldWidget.route.secondaryAnimation?.removeStatusListener(
        _onSecondaryStatus,
      );
      widget.route.secondaryAnimation?.addStatusListener(_onSecondaryStatus);
    }
  }

  @override
  void dispose() {
    widget.route.secondaryAnimation?.removeStatusListener(_onSecondaryStatus);
    WidgetsBinding.instance.removeObserver(this);
    _activePointers.clear();
    super.dispose();
  }

  void _onSecondaryStatus(AnimationStatus status) {
    if (status == AnimationStatus.forward) {
      // 被上层弹层或页面覆盖时取消遗留触点，避免底层拖拽识别器悬挂。
      _cancelActivePointers();
    } else if (status == AnimationStatus.dismissed) {
      // 上层覆盖消失回到当前半屏时，恢复可能被中断的拖拽进度。
      _scheduleRecovery();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      // 系统截屏浮层、通知栏或切后台可能吞掉多指 ACTION_UP/ACTION_CANCEL，
      // 主动取消滞留触点，避免 BottomSheet 的垂直拖拽识别器一直卡在 accepted 态。
      _cancelActivePointers();
      _scheduleRecovery();
    } else if (state == AppLifecycleState.resumed) {
      _scheduleRecovery();
    }
  }

  void _cancelActivePointers() {
    if (_activePointers.isEmpty) return;
    final pointers = List<int>.of(_activePointers);
    _activePointers.clear();
    // cancelPointer 采用队头插入（LIFO）；倒序入队可让最早落下的触点先取消、
    // 最新落下的触点（无速度样本）最后取消，避免多指截屏被误判为高速下滑关闭。
    for (final pointer in pointers.reversed) {
      GestureBinding.instance.cancelPointer(pointer);
    }
  }

  void _scheduleRecovery() {
    if (_recoveryScheduled || !mounted) return;
    _recoveryScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _recoveryScheduled = false;
      if (!mounted) return;
      widget.route._recoverStuckDrag();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) {
        _activePointers.add(event.pointer);
        if (_activePointers.length >= 3) {
          // 三指触控（典型为 Android 三指下滑截屏）不驱动半屏拖拽，
          // 立即取消当前触点并安排恢复，防止半屏被拖到半截卡住或误关。
          _cancelActivePointers();
          _scheduleRecovery();
        }
      },
      onPointerUp: (event) => _activePointers.remove(event.pointer),
      onPointerCancel: (event) {
        _activePointers.remove(event.pointer);
        if (_activePointers.isEmpty) {
          _scheduleRecovery();
        }
      },
      child: widget.child,
    );
  }
}
