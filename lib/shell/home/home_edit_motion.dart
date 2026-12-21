import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 首页编辑态共享抖动时间源：单驱动时钟，驱动全页所有卡片以各自微差频率轻摆。
class HomeWiggleScope extends StatefulWidget {
  const HomeWiggleScope({super.key, required this.active, required this.child});

  final bool active;
  final Widget child;

  static _HomeWiggleData? _maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_HomeWiggleData>();

  @override
  State<HomeWiggleScope> createState() => _HomeWiggleScopeState();
}

class _HomeWiggleScopeState extends State<HomeWiggleScope>
    with TickerProviderStateMixin {
  /// 长周期线性时钟（60s 循环），配合每张卡片不同的整数圈数实现“非同步呼吸错落”，
  /// 避免所有卡片按同一节拍机械同频晃动（参考 iOS SpringBoard / HyperOS 桌面编辑）。
  late final AnimationController _clock;
  late final AnimationController _envelope;

  @override
  void initState() {
    super.initState();
    _clock = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 60),
    );
    _envelope = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
      reverseDuration: const Duration(milliseconds: 160),
    )..addStatusListener(_onEnvelopeStatus);
    if (widget.active) {
      _clock.repeat();
      _envelope.value = 1;
    }
  }

  @override
  void didUpdateWidget(covariant HomeWiggleScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active == oldWidget.active) return;
    if (widget.active) {
      if (!_clock.isAnimating) _clock.repeat();
      _envelope.forward();
    } else {
      _envelope.reverse();
    }
  }

  void _onEnvelopeStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && _clock.isAnimating) {
      _clock.stop();
    }
  }

  @override
  void dispose() {
    _envelope.removeStatusListener(_onEnvelopeStatus);
    _envelope.dispose();
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _HomeWiggleData(
      active: widget.active,
      clock: _clock,
      envelope: _envelope,
      child: widget.child,
    );
  }
}

class _HomeWiggleData extends InheritedWidget {
  const _HomeWiggleData({
    required this.active,
    required this.clock,
    required this.envelope,
    required super.child,
  });

  final bool active;
  final AnimationController clock;
  final AnimationController envelope;

  @override
  bool updateShouldNotify(covariant _HomeWiggleData oldWidget) =>
      active != oldWidget.active ||
      clock != oldWidget.clock ||
      envelope != oldWidget.envelope;
}

/// 业界通行的桌面编辑轻摆容器（参考 iOS SpringBoard / HyperOS 桌面整理）：
///
/// 1. 进入编辑态时轻微收敛缩放（约 `0.988`），给四周留出呼吸感，起拖抬起时更有层次；
/// 2. 每张卡片按 [itemId] 分配略有不同的整数频率（周期约 `265ms~305ms`）与独立初相，
///    呈现自然错落的微幅摆动，彻底消除同频机械抽搐；
/// 3. 摆幅随组件宽度自适应：大卡片极轻（约 `±0.28°`）、半宽卡片克制（约 `±0.58°`）、
///    宫格图标灵动（约 `±1.25°`），并仅在窄元素上叠加极轻微的独立频率浮沉。
class HomeWiggleBox extends StatelessWidget {
  const HomeWiggleBox({
    super.key,
    required this.itemId,
    required this.child,
    this.paused = false,
    this.fallbackWidth = 160,
    this.edgeDisplacement = 1.65,
    this.restingScale = 0.988,
  });

  final String itemId;
  final Widget child;
  final bool paused;
  final double fallbackWidth;
  final double edgeDisplacement;
  final double restingScale;

  /// 60 秒内的整数完整振荡圈数（对应周期 265ms ~ 306ms），保证循环首尾无缝衔接且各卡不同频。
  static const _cyclesPerMinute = <int>[196, 203, 211, 218, 223, 227];

  static int _hash(String id) {
    var hash = 0x811C9DC5;
    for (final code in id.codeUnits) {
      hash ^= code;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return hash;
  }

  @override
  Widget build(BuildContext context) {
    final data = HomeWiggleScope._maybeOf(context);
    if (data == null ||
        paused ||
        MediaQuery.disableAnimationsOf(context) ||
        (!data.active && data.envelope.isDismissed)) {
      return child;
    }

    final h = _hash(itemId);
    final rotCycles = _cyclesPerMinute[h % _cyclesPerMinute.length];
    final bobCycles = _cyclesPerMinute[(h ~/ 7 + 2) % _cyclesPerMinute.length];
    final rotPhase = ((h >> 4) % 360) * math.pi / 180;
    final bobPhase = ((h >> 12) % 360) * math.pi / 180;
    final listenable = Listenable.merge([data.clock, data.envelope]);

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.hasBoundedWidth && constraints.maxWidth > 0
            ? constraints.maxWidth
            : fallbackWidth;
        // 按宽度反比计算最大弧度：340dp → ~0.0049rad(0.28°)，160dp → ~0.0103rad(0.59°)，72dp → ~0.022rad(1.26°)。
        final maxAngle = (edgeDisplacement / width).clamp(0.0038, 0.022);
        // 宽卡片不做垂直位移，只在小卡片/图标上加极微弱的异频浮沉。
        final bobAmp = width > 220 ? 0.0 : 0.35;

        return AnimatedBuilder(
          animation: listenable,
          child: child,
          builder: (context, inner) {
            final env = Curves.easeOutCubic.transform(data.envelope.value);
            if (env <= 0.001) return inner!;
            final t = data.clock.value;
            final angle =
                math.sin(t * rotCycles * 2 * math.pi + rotPhase) *
                maxAngle *
                env;
            final dy = bobAmp == 0
                ? 0.0
                : math.sin(t * bobCycles * 2 * math.pi + bobPhase) *
                      bobAmp *
                      env;
            final scale = 1.0 - (1.0 - restingScale) * env;
            final matrix = Matrix4.identity()
              ..translateByDouble(0.0, dy, 0.0, 1.0)
              ..rotateZ(angle)
              ..scaleByDouble(scale, scale, 1.0, 1.0);
            return Transform(
              alignment: Alignment.center,
              transform: matrix,
              child: inner,
            );
          },
        );
      },
    );
  }
}

/// FLIP（First-Last-Invert-Play）位置过渡协调器。
///
/// 在布局变更前记录各元素在滚动文档中的绝对位置，变更后下一帧自动计算偏移并
/// 以 `easeOutCubic` 补间到位，让拖拽换位、尺寸切换与增删卡片都顺滑不跳变。
class HomeFlipCoordinator {
  final _entries = <String, _HomeFlipBoxState>{};
  final _captured = <String, Offset>{};
  bool _pendingPlay = false;

  void _register(String id, _HomeFlipBoxState state) {
    _entries[id] = state;
  }

  void _unregister(String id, _HomeFlipBoxState state) {
    if (_entries[id] == state) {
      _entries.remove(id);
    }
  }

  /// 在状态变更前快照所有已挂载元素的文档坐标。
  void capture(double scrollOffset) {
    _captured.clear();
    for (final entry in _entries.entries) {
      final pos = entry.value.currentDocumentPosition(scrollOffset);
      if (pos != null) {
        _captured[entry.key] = pos;
      }
    }
  }

  /// 在 `setState` 之后调度本帧末尾执行 FLIP 位移补间。
  void schedulePlay({
    required double Function() readScrollOffset,
    String? skipId,
  }) {
    if (_pendingPlay || _captured.isEmpty) return;
    _pendingPlay = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pendingPlay = false;
      final scrollOffset = readScrollOffset();
      for (final entry in _entries.entries) {
        if (entry.key == skipId) continue;
        final oldPos = _captured[entry.key];
        if (oldPos == null) continue;
        entry.value.playFrom(oldPos, scrollOffset);
      }
      _captured.clear();
    });
  }

  /// 清理未消费的快照。
  void clear() {
    _captured.clear();
    _pendingPlay = false;
  }
}

/// 参与 FLIP 过渡的包裹容器。
class HomeFlipBox extends StatefulWidget {
  const HomeFlipBox({
    super.key,
    required this.coordinator,
    required this.flipId,
    required this.child,
    this.duration = const Duration(milliseconds: 240),
  });

  final HomeFlipCoordinator coordinator;
  final String flipId;
  final Widget child;
  final Duration duration;

  @override
  State<HomeFlipBox> createState() => _HomeFlipBoxState();
}

class _HomeFlipBoxState extends State<HomeFlipBox>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  Offset _startOffset = Offset.zero;
  Offset _currentOffset = Offset.zero;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: widget.duration)
      ..addListener(_onTick);
    widget.coordinator._register(widget.flipId, this);
  }

  @override
  void didUpdateWidget(covariant HomeFlipBox oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.coordinator != widget.coordinator ||
        oldWidget.flipId != widget.flipId) {
      oldWidget.coordinator._unregister(oldWidget.flipId, this);
      widget.coordinator._register(widget.flipId, this);
    }
  }

  void _onTick() {
    final t = Curves.easeOutCubic.transform(_controller.value);
    _currentOffset = Offset.lerp(_startOffset, Offset.zero, t) ?? Offset.zero;
  }

  Offset? currentDocumentPosition(double scrollOffset) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || !box.attached) return null;
    final global = box.localToGlobal(Offset.zero);
    return Offset(global.dx, global.dy + scrollOffset) + _currentOffset;
  }

  void playFrom(Offset oldDocPos, double scrollOffset) {
    if (!mounted || MediaQuery.disableAnimationsOf(context)) {
      _startOffset = Offset.zero;
      _currentOffset = Offset.zero;
      _controller.stop();
      return;
    }
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || !box.attached) return;
    final global = box.localToGlobal(Offset.zero);
    final newDocPos = Offset(global.dx, global.dy + scrollOffset);
    final delta = oldDocPos - newDocPos;
    if (delta.distance < 0.8) return;
    _startOffset = delta;
    _currentOffset = delta;
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    widget.coordinator._unregister(widget.flipId, this);
    _controller.removeListener(_onTick);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _controller,
        child: widget.child,
        builder: (context, child) {
          if (_currentOffset == Offset.zero && !_controller.isAnimating) {
            return child!;
          }
          return Transform.translate(offset: _currentOffset, child: child);
        },
      ),
    );
  }
}
