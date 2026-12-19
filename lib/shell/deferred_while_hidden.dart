import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// 所在页面不可见时延后构建内容，可见后立即构建，之后不再收起。
///
/// 冷启动直接进入课表时，首页作为返回落点在下层构建；「学习」页签也会在
/// 后台预加载。两者的卡片会启动各自的读盘和刷新，与前台页面的首帧及转场
/// 抢占界面线程。这里通过 [TickerMode.getValuesNotifier] 监听页面可见性：
/// - 初始可见时直接构建，不建立任何 [TickerMode] 依赖；
/// - 初始不可见时挂可解绑监听，用户提前切入页签时同帧构建并立即解绑；
/// - 持续不可见时等待 [delay] 后，在无前台动画回调时错峰构建，并设置
///   有界重试上限避免被持续性加载动画永久饿死。
class DeferredWhileHidden extends StatefulWidget {
  const DeferredWhileHidden({
    super.key,
    required this.delay,
    required this.builder,
  });

  /// 页面一直不可见时，推迟构建的时长。
  final Duration delay;

  final WidgetBuilder builder;

  @override
  State<DeferredWhileHidden> createState() => _DeferredWhileHiddenState();
}

class _DeferredWhileHiddenState extends State<DeferredWhileHidden> {
  static const Duration _idleRetryInterval = Duration(milliseconds: 100);
  static const Duration _maxIdleWait = Duration(milliseconds: 800);
  static const Duration _staggerStep = Duration(milliseconds: 50);

  static final Set<_DeferredWhileHiddenState> _pending = {};
  static Timer? _staggerCooldown;

  bool _built = false;
  Duration _idleWaitElapsed = Duration.zero;
  ValueListenable<TickerModeData>? _tickerModeNotifier;
  Timer? _timer;

  static void _armStaggerCooldown() {
    if (_pending.isEmpty) return;
    _staggerCooldown?.cancel();
    _staggerCooldown = Timer(_staggerStep, () {
      _staggerCooldown = null;
    });
  }

  static void _releaseStaggerIfIdle() {
    if (_pending.isEmpty) {
      _staggerCooldown?.cancel();
      _staggerCooldown = null;
    }
  }

  @override
  void activate() {
    super.activate();
    if (!_built) _syncTickerModeNotifier();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_built) return;
    final notifier = TickerMode.getValuesNotifier(context);
    if (notifier.value.enabled) {
      _cancelAndDetach();
      _built = true;
      return;
    }
    _attachTickerModeNotifier(notifier);
    _pending.add(this);
    _timer ??= Timer(widget.delay, _tryBuildWhenIdle);
  }

  void _syncTickerModeNotifier() {
    final notifier = TickerMode.getValuesNotifier(context);
    if (notifier.value.enabled) {
      _completeBuild(stagger: false);
      return;
    }
    _attachTickerModeNotifier(notifier);
  }

  void _attachTickerModeNotifier(ValueListenable<TickerModeData> notifier) {
    if (identical(_tickerModeNotifier, notifier)) return;
    _tickerModeNotifier?.removeListener(_onTickerModeChanged);
    _tickerModeNotifier = notifier;
    notifier.addListener(_onTickerModeChanged);
  }

  void _detachTickerModeNotifier() {
    _tickerModeNotifier?.removeListener(_onTickerModeChanged);
    _tickerModeNotifier = null;
  }

  void _cancelAndDetach() {
    _timer?.cancel();
    _timer = null;
    _detachTickerModeNotifier();
    _pending.remove(this);
    _releaseStaggerIfIdle();
  }

  void _onTickerModeChanged() {
    if (!mounted || _built) return;
    if (_tickerModeNotifier?.value.enabled == true) {
      _completeBuild(stagger: false);
    }
  }

  void _tryBuildWhenIdle() {
    _timer = null;
    if (!mounted || _built) return;
    // 有动画或滚动物理模拟在进行时，以短间隔 Timer 避让，不做逐帧空转，
    // 并以 _maxIdleWait 封顶防止被持续进度指示器永久阻塞。
    if (SchedulerBinding.instance.transientCallbackCount > 0 &&
        _idleWaitElapsed < _maxIdleWait) {
      _idleWaitElapsed += _idleRetryInterval;
      _timer = Timer(_idleRetryInterval, _tryBuildWhenIdle);
      return;
    }
    // 多个隐藏卡片在动画结束后同时到期时，错开到不同帧构建避免惊群。
    if (_staggerCooldown != null) {
      _timer = Timer(_staggerStep, _tryBuildWhenIdle);
      return;
    }
    _completeBuild(stagger: true);
  }

  void _completeBuild({required bool stagger}) {
    _cancelAndDetach();
    if (stagger) _armStaggerCooldown();
    if (!mounted || _built) return;
    setState(() => _built = true);
  }

  @override
  void dispose() {
    _cancelAndDetach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _built ? widget.builder(context) : const SizedBox.shrink();
}
