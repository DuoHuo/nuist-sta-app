import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_navigation.dart';

/// 页面短距离转场，以及预测性返回的缩小预览与平滑退出。
class AppPageTransitionsBuilder extends PageTransitionsBuilder {
  const AppPageTransitionsBuilder({
    required this.duration,
    required this.predictiveBack,
  });

  /// 保留用户设置的动画速率，700ms 为默认速率基准。
  final Duration duration;

  /// 是否接受 Android 预测性返回。
  final bool predictiveBack;

  Duration _scaled(int milliseconds) => Duration(
    microseconds:
        (milliseconds *
                1000 *
                duration.inMicroseconds /
                Durations.extralong1.inMicroseconds)
            .round(),
  );

  @override
  Duration get transitionDuration => _scaled(150);

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => _ScaleBackTransition(
    route: route,
    animation: animation,
    transitions: this,
    child: child,
  );
}

enum _Phase { idle, dragging, canceling, committing }

class _ScaleBackTransition extends StatefulWidget {
  const _ScaleBackTransition({
    required this.route,
    required this.animation,
    required this.transitions,
    required this.child,
  });

  final PageRoute<dynamic> route;
  final Animation<double> animation;
  final AppPageTransitionsBuilder transitions;
  final Widget child;

  @override
  State<_ScaleBackTransition> createState() => _ScaleBackTransitionState();
}

class _ScaleBackTransitionState extends State<_ScaleBackTransition>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const _distance = 56.0;
  static const _lazyStart = 0.015;
  static const _previewCurve = Cubic(0, 0, 0, 1);
  static const _settleCurve = Cubic(0.23, 1, 0.32, 1);

  late final AnimationController _settle = AnimationController(vsync: this)
    ..addStatusListener(_onSettleStatus);
  _Phase _phase = _Phase.idle;
  bool _ownsGesture = false;
  double _previewX = 0;
  double _pivotY = 0;
  SwipeEdge _edge = SwipeEdge.left;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.animation.addStatusListener(_onRouteStatus);
    widget.route.secondaryAnimation!.addStatusListener(_onCoverStatus);
  }

  void _onCoverStatus(AnimationStatus status) {
    if (status != AnimationStatus.forward || !_ownsGesture) return;
    // 新页面会关闭旧页的 TickerMode。先结束旧手势，不能依赖被暂停的收尾动画。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !widget.route.isCurrent) {
        _releaseInterruptedGesture();
        setState(() {});
      }
    });
  }

  @override
  void didUpdateWidget(_ScaleBackTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation) {
      oldWidget.animation.removeStatusListener(_onRouteStatus);
      widget.animation.addStatusListener(_onRouteStatus);
    }
  }

  void _setPreview(PredictiveBackEvent event) {
    final progress = ((event.progress - _lazyStart) / (1 - _lazyStart)).clamp(
      0.0,
      1.0,
    );
    _previewX = _distance * _previewCurve.transform(progress);
  }

  @override
  bool handleStartBackGesture(PredictiveBackEvent event) {
    // Binding 每次 start 都替换接收者。保留已拥有的会话，不能漏掉后续结束通知；
    // 收尾期间消费新事件，避免 Binding 把它作为普通返回再弹出一层。
    if (_ownsGesture) return true;
    final route = widget.route;
    if (!widget.transitions.predictiveBack ||
        event.isButtonEvent ||
        !route.isCurrent ||
        !route.popGestureEnabled) {
      return false;
    }
    final navigator = route.navigator!;
    final navigation = AppNavigationScope.readOf(navigator.context)?.navigation;
    if (navigation != null && !navigation.isBackTarget(navigator)) return false;

    // BackGestureChannel 原样传递 Android BackEvent 的物理像素。
    // 必须先换成逻辑坐标，再转为当前面板的局部坐标。
    final box = context.findRenderObject()! as RenderBox;
    final position = event.touchOffset! / View.of(context).devicePixelRatio;
    _pivotY = box.globalToLocal(position).dy;
    _edge = event.swipeEdge;
    _setPreview(event);
    _ownsGesture = true;
    _phase = _Phase.dragging;
    // 路由仅负责露出下层和维护 Navigator 手势会话，视觉进度由事件驱动。
    // 固定在动画内部，不让系统的 0/1 进度提前结束或卸载路由。
    route.handleStartBackGesture(progress: 0.5);
    setState(() {});
    return true;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent event) {
    if (_phase != _Phase.dragging) return;
    setState(() => _setPreview(event));
  }

  @override
  void handleCancelBackGesture() => _startSettle(commit: false);

  @override
  void handleCommitBackGesture() => _startSettle(
    commit:
        widget.route.isCurrent &&
        widget.route.popDisposition == RoutePopDisposition.pop,
  );

  void _startSettle({required bool commit}) {
    if (_phase != _Phase.dragging) return;
    setState(() => _phase = commit ? _Phase.committing : _Phase.canceling);
    // 没有产生预览位移的返回采用较短的收尾时长。
    final milliseconds = _previewX > 0
        ? (commit ? 380 : 320)
        : (commit ? 200 : 120);
    _settle.duration = widget.transitions._scaled(milliseconds);
    _settle.forward(from: 0);
  }

  void _onSettleStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed || !_ownsGesture) return;
    final commit =
        _phase == _Phase.committing &&
        widget.route.isCurrent &&
        widget.route.popDisposition == RoutePopDisposition.pop;
    _ownsGesture = false;
    setState(() => _phase = _Phase.idle);
    // 滑出完成后才移除页面，路由不再播放第二段视觉动画，
    // 公开的 Commit/Cancel 方法成对释放 Navigator 与分支冻结状态。
    widget.route.handleUpdateBackGestureProgress(progress: commit ? 0 : 1);
    if (commit) {
      widget.route.handleCommitBackGesture();
    } else {
      widget.route.handleCancelBackGesture();
    }
  }

  void _onRouteStatus(AnimationStatus status) {
    // 外部 pop/remove 不属于预测性收尾，由路由原有退场负责结束会话。
    if (!_ownsGesture ||
        (status != AnimationStatus.reverse &&
            status != AnimationStatus.dismissed)) {
      return;
    }
    // didPop 发出 reverse 时，Navigator 可能尚未把路由标为非当前页。
    // 此刻调用 Cancel 会把正在 pop 的控制器重新 forward，阻止正常退场。
    _phase = _Phase.idle;
    _settle.stop();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !widget.route.isCurrent) {
        _releaseInterruptedGesture();
        setState(() {});
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 预测性返回拖拽中被系统截屏、浮层或切后台打断时，系统可能不再补发
    // cancelBackGesture。主动释放手势计数与路由进度，防止导航器永久锁死。
    if (_ownsGesture &&
        _phase == _Phase.dragging &&
        (state == AppLifecycleState.inactive ||
            state == AppLifecycleState.paused ||
            state == AppLifecycleState.hidden)) {
      _releaseInterruptedGesture(snapToComplete: true);
      if (mounted) setState(() {});
    }
  }

  void _releaseInterruptedGesture({bool snapToComplete = false}) {
    if (!_ownsGesture) return;
    _ownsGesture = false;
    _phase = _Phase.idle;
    _settle.stop();
    if (snapToComplete) {
      widget.route.handleUpdateBackGestureProgress(progress: 1);
    }
    widget.route.handleCancelBackGesture();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.animation.removeStatusListener(_onRouteStatus);
    widget.route.secondaryAnimation!.removeStatusListener(_onCoverStatus);
    if (_ownsGesture) {
      // 页面移除后已不能再调用路由动画方法。解绑期间框架锁定组件树，
      // 在帧末归还本页唯一的手势计数，避免通知 Navigator 时触发非法重建。
      final navigator = widget.route.navigator!;
      _ownsGesture = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (navigator.mounted) navigator.didStopUserGesture();
      });
    }
    _settle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => AnimatedBuilder(
      animation: Listenable.merge([widget.animation, _settle]),
      child: widget.child,
      builder: (context, child) {
        if (_phase == _Phase.idle) {
          final reverse = widget.animation.status == AnimationStatus.reverse;
          final progress = reverse
              ? 1 - widget.animation.value
              : widget.animation.value;
          final eased = Curves.easeOutCubic.transform(progress);
          return Opacity(
            opacity: reverse ? 1 - eased : eased,
            child: Transform.translate(
              offset: Offset(48 * (reverse ? eased : 1 - eased), 0),
              child: child,
            ),
          );
        }
        final width = constraints.maxWidth;
        final t = _settleCurve.transform(_settle.value);
        final committing = _phase == _Phase.committing;
        final innerX = _phase == _Phase.dragging
            ? _previewX
            : _previewX + ((committing ? width : 0) - _previewX) * t;
        final containerX = _phase == _Phase.dragging
            ? _previewX
            : _previewX +
                  ((committing ? width + _distance : 0) - _previewX) * t;
        final scale = 1 - 0.1 * (innerX / _distance).clamp(0.0, 1.0);
        final pivotX = innerX + (_edge == SwipeEdge.left ? width - 82 : 82);
        // 对应 Canvas.translate(-dx)、围绕 pivot 缩放、子容器平移的合成。
        final dx =
            -innerX.clamp(0.0, _distance) +
            (1 - scale) * pivotX +
            scale * containerX;
        return Transform.translate(
          offset: Offset(dx, (1 - scale) * _pivotY),
          child: Transform.scale(
            scale: scale,
            alignment: Alignment.topLeft,
            child: ClipRRect(
              borderRadius:
                  MediaQuery.displayCornerRadiiOf(context) ?? BorderRadius.zero,
              child: child,
            ),
          ),
        );
      },
    ),
  );
}
