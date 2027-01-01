import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../../core/colors.dart';
import '../../core/home/home_card_layout_store.dart';
import '../../core/radii.dart';

/// 拖拽实体类型。
enum HomeDragKind {
  /// 校园天气区块。
  weatherSection,

  /// 全宽卡片。
  fullCard,

  /// 半宽 1:1 卡片。
  compactCard,

  /// 整个小程序宫格区块。
  gridSection,

  /// 宫格内的单个小程序图标。
  gridItem,
}

/// 正在被拖拽的项目信息。
@immutable
class HomeDragPayload {
  const HomeDragPayload({required this.kind, required this.id});

  final HomeDragKind kind;

  /// 卡片 ID、小程序 ID，或内置区块标识。
  final String id;

  bool get isSectionLevel => kind != HomeDragKind.gridItem;
}

/// 放置目标类型。
sealed class HomeDropTarget {
  const HomeDropTarget();

  String get signature;
}

/// 顶层区块槽位（天气、整行全宽卡片、半宽行或宫格区块）。
final class HomeSectionDropTarget extends HomeDropTarget {
  const HomeSectionDropTarget(this.sectionIndex);

  final int sectionIndex;

  @override
  String get signature => 'sec:$sectionIndex';
}

/// 半宽行中的左/右槽位。
final class HomeHalfSlotDropTarget extends HomeDropTarget {
  const HomeHalfSlotDropTarget(this.sectionIndex, this.side);

  final int sectionIndex;
  final HalfSlotSide side;

  @override
  String get signature => 'half:$sectionIndex:${side.name}';
}

/// 宫格内小程序槽位。
final class HomeGridItemDropTarget extends HomeDropTarget {
  const HomeGridItemDropTarget(this.appId);

  final String appId;

  @override
  String get signature => 'grid:$appId';
}

/// 首页拖拽协调器：
///
/// 采用「起拖快照 + 静态文档坐标命中」模型：
/// 1. 起拖瞬间快照所有区块/半宽槽位/宫格图标的文档坐标，彻底消除换位反馈抖动；
/// 2. 命中阈值灵敏，卡片重叠达到约四分之一即触发避让；
/// 3. 每次避让都基于起拖前的原始布局重新派生，拖回原位、换到其他目标或移出
///    避让区域时，先前避让的卡片会立即通过 FLIP 平滑退回原位；
/// 4. 松手后浮层按实测坐标平滑飞回目标槽位，并支持边缘自动滚动。
class HomeDragCoordinator extends ChangeNotifier {
  HomeDragCoordinator({
    required this.vsync,
    required this.scrollController,
    required this.onDragBegin,
    required this.onApplyPreview,
    required this.onRevertPreview,
    required this.onDragEnd,
  });

  static const weatherSectionId = '__home_weather_section__';
  static const gridSectionId = '__home_grid_section__';

  final TickerProvider vsync;
  final ScrollController scrollController;
  final void Function(HomeDragPayload payload) onDragBegin;
  final bool Function(HomeDragPayload payload, HomeDropTarget target)
  onApplyPreview;
  final bool Function(HomeDragPayload payload) onRevertPreview;
  final void Function(HomeDragPayload payload, {required bool cancelled})
  onDragEnd;

  final _slotKeys = <String, GlobalKey>{};
  final _dropTargets = <String, _RegisteredTarget>{};
  final _baseTargets = <_BaseTargetSnapshot>[];

  HomeDragPayload? _active;
  String? _activeTargetSignature;
  String? _hoveredHalfSlotKey;
  OverlayEntry? _overlayEntry;
  _HomeDragOverlayState? _overlayState;
  Ticker? _autoScrollTicker;
  Duration? _lastScrollTick;
  Offset _lastPointerGlobal = Offset.zero;
  Offset _fingerOffset = Offset.zero;
  Size _dragSize = Size.zero;
  Rect _originDocRect = Rect.zero;
  int? _originSectionIndex;
  String? _originHalfSlotSignature;
  Rect? _baseGridBounds;
  Timer? _swapCooldownTimer;
  bool _swapCooling = false;
  bool _dropping = false;
  bool _disposed = false;

  /// 当前正在拖拽的实体（含松手飞回期间）。
  HomeDragPayload? get active => _active;

  /// 是否正在拖拽（含飞回动画中）。
  bool get isDragging => _active != null;

  /// 当前悬停高亮的半宽空槽键（`<sectionIndex>:<left|right>`）。
  String? get hoveredHalfSlotKey => _hoveredHalfSlotKey;

  /// 是否正在拖拽指定卡片。
  bool isCardDragging(String cardId) =>
      _active != null &&
      (_active!.kind == HomeDragKind.fullCard ||
          _active!.kind == HomeDragKind.compactCard) &&
      _active!.id == cardId;

  bool get isWeatherSectionDragging =>
      _active != null && _active!.kind == HomeDragKind.weatherSection;

  bool get isGridSectionDragging =>
      _active != null && _active!.kind == HomeDragKind.gridSection;

  bool isGridItemDragging(String appId) =>
      _active != null &&
      _active!.kind == HomeDragKind.gridItem &&
      _active!.id == appId;

  /// 生成半宽空槽标识键。
  static String halfSlotKey(int sectionIndex, HalfSlotSide side) =>
      '$sectionIndex:${side.name}';

  /// 登记一个可追踪槽位（用于测量起拖尺寸与松手飞回落点）。
  GlobalKey slotKeyFor(String slotId) =>
      _slotKeys.putIfAbsent(slotId, () => GlobalKey(debugLabel: slotId));

  /// 注册可命中的放置目标。
  void registerTarget(String key, GlobalKey renderKey, HomeDropTarget target) {
    _dropTargets[key] = _RegisteredTarget(renderKey: renderKey, target: target);
  }

  /// 清理已不在当前树中的目标。
  void pruneTargets(Set<String> validKeys) {
    _dropTargets.removeWhere((key, _) => !validKeys.contains(key));
  }

  double get _scrollOffset =>
      scrollController.hasClients ? scrollController.offset : 0.0;

  /// 开始一次拖拽。
  bool startDrag({
    required BuildContext context,
    required HomeDragPayload payload,
    required GlobalKey sourceKey,
    required Offset pointerGlobal,
    required Widget Function(BuildContext context, Size size) feedbackBuilder,
  }) {
    if (_disposed || _active != null) return false;
    final box = sourceKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || !box.attached) return false;
    final overlay = Overlay.of(context, rootOverlay: true);

    final origin = box.localToGlobal(Offset.zero);
    final size = box.size;
    final scrollOffset = _scrollOffset;

    _active = payload;
    _activeTargetSignature = null;
    _dropping = false;
    _hoveredHalfSlotKey = null;
    _dragSize = size;
    _lastPointerGlobal = pointerGlobal;
    _fingerOffset = pointerGlobal - origin;
    _originDocRect = (origin & size).shift(Offset(0, scrollOffset));
    _resetSwapCooldown();

    onDragBegin(payload);
    _captureBaseTargets(scrollOffset);

    final palette = AppPalette.of(context);
    final liftScale = payload.kind == HomeDragKind.gridItem ? 1.12 : 1.03;
    final overlayKey = GlobalKey<_HomeDragOverlayState>();

    _overlayEntry = OverlayEntry(
      builder: (overlayContext) => _HomeDragOverlay(
        key: overlayKey,
        initialTopLeft: origin,
        size: size,
        liftScale: liftScale,
        palette: palette,
        rounded: payload.kind != HomeDragKind.gridItem,
        child: feedbackBuilder(overlayContext, size),
      ),
    );
    overlay.insert(_overlayEntry!);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _overlayState = overlayKey.currentState;
      // 若本次长按同时触发了从常规态进入编辑态，首帧构建后补充捕获编辑态新增的空槽目标。
      if (!_disposed &&
          _active == payload &&
          !_dropping &&
          _activeTargetSignature == null) {
        _captureBaseTargets(_scrollOffset);
      }
    });

    HapticFeedback.mediumImpact();
    _startAutoScroll(context);
    notifyListeners();
    return true;
  }

  /// 快照起拖瞬间全部放置目标的静态文档坐标。
  void _captureBaseTargets(double scrollOffset) {
    _baseTargets.clear();
    _originSectionIndex = null;
    _originHalfSlotSignature = null;
    Rect? gridUnion;

    final originCenter = _originDocRect.center;
    for (final entry in _dropTargets.values) {
      final rect = _rectOf(entry.renderKey);
      if (rect == null) continue;
      final docRect = rect.shift(Offset(0, scrollOffset));
      final target = entry.target;
      _baseTargets.add(_BaseTargetSnapshot(target: target, docRect: docRect));

      switch (target) {
        case HomeSectionDropTarget(:final sectionIndex):
          if (docRect.contains(originCenter)) {
            _originSectionIndex = sectionIndex;
          }
        case HomeHalfSlotDropTarget():
          if (docRect.contains(originCenter)) {
            _originHalfSlotSignature = target.signature;
          }
        case HomeGridItemDropTarget():
          gridUnion = gridUnion == null
              ? docRect
              : gridUnion.expandToInclude(docRect);
      }
    }
    _baseGridBounds = gridUnion?.inflate(26);
  }

  /// 拖拽手指移动。
  void updateDrag(Offset pointerGlobal) {
    if (_disposed || _active == null || _dropping) return;
    _lastPointerGlobal = pointerGlobal;
    final topLeft = pointerGlobal - _fingerOffset;
    _overlayState?.moveTo(topLeft);
    _evaluateHit(topLeft);
  }

  /// 拖拽松手：飞回当前槽位真实位置后移除浮层。
  Future<void> endDrag() async {
    if (_disposed || _active == null || _dropping) return;
    _dropping = true;
    _stopAutoScroll();
    _setHoveredHalfSlot(null);

    final payload = _active!;
    final targetKey = _slotKeys[_slotIdFor(payload)];
    Offset? targetTopLeft;
    final box = targetKey?.currentContext?.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize && box.attached) {
      targetTopLeft = box.localToGlobal(Offset.zero);
    }

    final overlayState = _overlayState;
    if (overlayState != null &&
        targetTopLeft != null &&
        (overlayState.currentPosition - targetTopLeft).distance >= 1.5) {
      await overlayState.flyTo(targetTopLeft);
    }
    if (_disposed) return;
    _cleanupOverlay();
    _baseTargets.clear();
    _activeTargetSignature = null;
    _active = null;
    _dropping = false;
    onDragEnd(payload, cancelled: false);
    notifyListeners();
  }

  /// 强制中止拖拽（退出编辑态、页面失活或手势取消时回滚避让预览）。
  void cancelDrag() {
    if (_active == null && _overlayEntry == null) return;
    final payload = _active;
    _stopAutoScroll();
    _resetSwapCooldown();
    _cleanupOverlay();
    _baseTargets.clear();
    if (payload != null && _activeTargetSignature != null) {
      onRevertPreview(payload);
    }
    _activeTargetSignature = null;
    _active = null;
    _dropping = false;
    _hoveredHalfSlotKey = null;
    if (payload != null) {
      onDragEnd(payload, cancelled: true);
    }
    if (!_disposed) {
      notifyListeners();
    }
  }

  void _cleanupOverlay() {
    _overlayEntry?.remove();
    _overlayEntry = null;
    _overlayState = null;
  }

  String _slotIdFor(HomeDragPayload payload) => switch (payload.kind) {
    HomeDragKind.weatherSection => 'section:$weatherSectionId',
    HomeDragKind.fullCard || HomeDragKind.compactCard => 'card:${payload.id}',
    HomeDragKind.gridSection => 'section:$gridSectionId',
    HomeDragKind.gridItem => 'grid:${payload.id}',
  };

  void _setHoveredHalfSlot(String? next) {
    if (_hoveredHalfSlotKey == next) return;
    _hoveredHalfSlotKey = next;
    notifyListeners();
  }

  void _evaluateHit(Offset overlayTopLeft) {
    final active = _active;
    if (active == null || _baseTargets.isEmpty) return;

    final draggedDoc = (overlayTopLeft & _dragSize).shift(
      Offset(0, _scrollOffset),
    );
    final candidate = _resolveCandidate(active, draggedDoc);
    final nextSig = candidate?.signature;

    // 实时同步半宽空槽高亮状态。
    if (candidate is HomeHalfSlotDropTarget) {
      _setHoveredHalfSlot(halfSlotKey(candidate.sectionIndex, candidate.side));
    } else {
      _setHoveredHalfSlot(null);
    }

    if (nextSig == _activeTargetSignature) return;
    if (_swapCooling) return;

    _activeTargetSignature = nextSig;
    final changed = candidate == null
        ? onRevertPreview(active)
        : onApplyPreview(active, candidate);
    if (changed) {
      _armSwapCooldown(const Duration(milliseconds: 55));
      HapticFeedback.selectionClick();
    }
  }

  /// 基于起拖静态文档坐标计算当前命中的目标；返回 `null` 表示解除避让、应回原位。
  HomeDropTarget? _resolveCandidate(HomeDragPayload active, Rect draggedDoc) {
    // 1. 宫格内单个小程序换位。
    if (active.kind == HomeDragKind.gridItem) {
      final bounds = _baseGridBounds;
      if (bounds != null && !bounds.contains(draggedDoc.center)) {
        return null;
      }
      HomeGridItemDropTarget? best;
      var bestScore = 0.0;
      for (final snap in _baseTargets) {
        final target = snap.target;
        if (target is! HomeGridItemDropTarget) continue;
        final overlap = _overlap2D(draggedDoc, snap.docRect);
        if (overlap.rx < 0.20 || overlap.ry < 0.20) continue;
        var score = overlap.rx * overlap.ry;
        if (target.signature == _activeTargetSignature) score += 0.06;
        if (score > bestScore) {
          bestScore = score;
          best = target;
        }
      }
      if (best == null || best.appId == active.id) return null;
      return best;
    }

    // 2. 半宽卡片优先检测半宽行左/右槽位（灵敏低阈值 24%）。
    if (active.kind == HomeDragKind.compactCard) {
      HomeHalfSlotDropTarget? bestHalf;
      var bestHalfScore = 0.0;
      for (final snap in _baseTargets) {
        final target = snap.target;
        if (target is! HomeHalfSlotDropTarget) continue;
        final overlap = _overlap2D(draggedDoc, snap.docRect);
        if (overlap.rx < 0.24 || overlap.ry < 0.24) continue;
        var score = overlap.rx * overlap.ry;
        if (target.signature == _activeTargetSignature) score += 0.06;
        if (score > bestHalfScore) {
          bestHalfScore = score;
          bestHalf = target;
        }
      }
      if (bestHalf != null) {
        // 拖回自己的原始半宽槽 → 解除避让，所有卡片回原位。
        if (bestHalf.signature == _originHalfSlotSignature) return null;
        return bestHalf;
      }
    }

    // 3. 顶层区块垂直换位（灵敏低阈值：纵向重叠 ≥ 25%、横向重叠 ≥ 20%）。
    HomeSectionDropTarget? bestSection;
    var bestSectionScore = 0.0;
    for (final snap in _baseTargets) {
      final target = snap.target;
      if (target is! HomeSectionDropTarget) continue;
      final overlap = _overlap2D(draggedDoc, snap.docRect);
      if (overlap.rx < 0.20 || overlap.ry < 0.25) continue;
      var score = overlap.ry;
      if (target.signature == _activeTargetSignature) score += 0.06;
      if (score > bestSectionScore) {
        bestSectionScore = score;
        bestSection = target;
      }
    }
    if (bestSection == null ||
        bestSection.sectionIndex == _originSectionIndex) {
      return null;
    }
    return bestSection;
  }

  static ({double rx, double ry}) _overlap2D(Rect a, Rect b) {
    final ox = math.min(a.right, b.right) - math.max(a.left, b.left);
    final oy = math.min(a.bottom, b.bottom) - math.max(a.top, b.top);
    if (ox <= 0 || oy <= 0) return (rx: 0, ry: 0);
    final minW = math.min(a.width, b.width);
    final minH = math.min(a.height, b.height);
    if (minW <= 0 || minH <= 0) return (rx: 0, ry: 0);
    return (rx: (ox / minW).clamp(0.0, 1.0), ry: (oy / minH).clamp(0.0, 1.0));
  }

  void _armSwapCooldown(Duration cooldown) {
    _swapCooldownTimer?.cancel();
    _swapCooling = true;
    _swapCooldownTimer = Timer(cooldown, () {
      _swapCooling = false;
    });
  }

  void _resetSwapCooldown() {
    _swapCooldownTimer?.cancel();
    _swapCooldownTimer = null;
    _swapCooling = false;
  }

  Rect? _rectOf(GlobalKey key) {
    final box = key.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || !box.attached) return null;
    final topLeft = box.localToGlobal(Offset.zero);
    return topLeft & box.size;
  }

  void _startAutoScroll(BuildContext context) {
    _stopAutoScroll();
    final screenSize = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    final topZone = padding.top + 72;
    final bottomZone = screenSize.height - padding.bottom - 96;

    _lastScrollTick = null;
    _autoScrollTicker = vsync.createTicker((elapsed) {
      if (_disposed || _active == null || _dropping) return;
      if (!scrollController.hasClients) return;
      final prev = _lastScrollTick;
      _lastScrollTick = elapsed;
      if (prev == null) return;
      final dt = (elapsed - prev).inMicroseconds / 1e6;
      if (dt <= 0 || dt > 0.1) return;

      final y = _lastPointerGlobal.dy;
      double velocity = 0;
      if (y < topZone) {
        final ratio = ((topZone - y) / 72).clamp(0.0, 1.0);
        velocity = -420 * ratio * ratio;
      } else if (y > bottomZone) {
        final ratio = ((y - bottomZone) / 88).clamp(0.0, 1.0);
        velocity = 420 * ratio * ratio;
      }
      if (velocity.abs() < 1) return;

      final pos = scrollController.position;
      final next = (pos.pixels + velocity * dt).clamp(
        pos.minScrollExtent,
        pos.maxScrollExtent,
      );
      if ((next - pos.pixels).abs() > 0.2) {
        scrollController.jumpTo(next);
        _evaluateHit(_lastPointerGlobal - _fingerOffset);
      }
    })..start();
  }

  void _stopAutoScroll() {
    _autoScrollTicker?.stop();
    _autoScrollTicker?.dispose();
    _autoScrollTicker = null;
    _lastScrollTick = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _stopAutoScroll();
    _resetSwapCooldown();
    _cleanupOverlay();
    super.dispose();
  }
}

class _RegisteredTarget {
  const _RegisteredTarget({required this.renderKey, required this.target});

  final GlobalKey renderKey;
  final HomeDropTarget target;
}

class _BaseTargetSnapshot {
  const _BaseTargetSnapshot({required this.target, required this.docRect});

  final HomeDropTarget target;
  final Rect docRect;
}

/// 拖拽浮层：带起拖抬起缩放、双层柔和阴影，以及松手飞回目标槽位动效。
class _HomeDragOverlay extends StatefulWidget {
  const _HomeDragOverlay({
    super.key,
    required this.initialTopLeft,
    required this.size,
    required this.liftScale,
    required this.palette,
    required this.rounded,
    required this.child,
  });

  final Offset initialTopLeft;
  final Size size;
  final double liftScale;
  final AppPalette palette;
  final bool rounded;
  final Widget child;

  @override
  State<_HomeDragOverlay> createState() => _HomeDragOverlayState();
}

class _HomeDragOverlayState extends State<_HomeDragOverlay>
    with TickerProviderStateMixin {
  late final AnimationController _lift;
  late final AnimationController _fly;
  late Offset _pos;
  Offset _flyFrom = Offset.zero;
  Offset _flyTo = Offset.zero;
  bool _flying = false;

  @override
  void initState() {
    super.initState();
    _pos = widget.initialTopLeft;
    _lift = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 160),
    )..forward();
    _fly = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    );
  }

  Offset get currentPosition => _pos;

  void moveTo(Offset next) {
    if (!mounted || _flying) return;
    setState(() => _pos = next);
  }

  Future<void> flyTo(Offset target) async {
    if (!mounted) return;
    _flying = true;
    _flyFrom = _pos;
    _flyTo = target;
    _lift.reverse();
    await _fly.forward(from: 0);
  }

  @override
  void dispose() {
    _lift.dispose();
    _fly.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = widget.palette.isDark;
    return AnimatedBuilder(
      animation: Listenable.merge([_lift, _fly]),
      child: SizedBox(
        width: widget.size.width,
        height: widget.size.height,
        child: Material(type: MaterialType.transparency, child: widget.child),
      ),
      builder: (context, child) {
        final liftT = Curves.easeOutCubic.transform(_lift.value);
        final scale = 1.0 + (widget.liftScale - 1.0) * liftT;
        final pos = _flying
            ? Offset.lerp(
                _flyFrom,
                _flyTo,
                Curves.easeOutCubic.transform(_fly.value),
              )!
            : _pos;
        final shadowAlpha = (isDark ? 0.42 : 0.14) * liftT;
        final shadowAlpha2 = (isDark ? 0.24 : 0.06) * liftT;
        return Positioned(
          left: pos.dx,
          top: pos.dy,
          width: widget.size.width,
          height: widget.size.height,
          child: IgnorePointer(
            child: Transform.scale(
              scale: scale,
              alignment: Alignment.center,
              child: DecoratedBox(
                decoration: widget.rounded
                    ? BoxDecoration(
                        borderRadius: BorderRadius.circular(
                          AppRadii.of(context).card,
                        ),
                        border: isDark
                            ? Border.all(
                                color: Colors.white.withValues(
                                  alpha: 0.12 * liftT,
                                ),
                              )
                            : null,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: shadowAlpha),
                            blurRadius: 18 * liftT + 2,
                            offset: Offset(0, 8 * liftT),
                          ),
                          BoxShadow(
                            color: Colors.black.withValues(alpha: shadowAlpha2),
                            blurRadius: 6 * liftT + 1,
                            offset: Offset(0, 2 * liftT),
                          ),
                        ],
                      )
                    : const BoxDecoration(),
                child: child,
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 延迟按压起拖手势识别器包装组件。
///
/// 在非编辑态时支持长按（360ms）进入编辑态并直接起拖；
/// 在编辑态时以短延迟（110ms）起拖，使手指快速滑动仍由外层滚动视图正常滚动。
class HomeDragStarter extends StatefulWidget {
  const HomeDragStarter({
    super.key,
    required this.coordinator,
    required this.payload,
    required this.sourceKey,
    required this.editing,
    required this.onEnterEdit,
    required this.feedbackBuilder,
    required this.child,
    this.editDelay = const Duration(milliseconds: 110),
  });

  final HomeDragCoordinator coordinator;
  final HomeDragPayload payload;
  final GlobalKey sourceKey;
  final bool editing;
  final VoidCallback onEnterEdit;
  final Widget Function(BuildContext context, Size size) feedbackBuilder;
  final Widget child;
  final Duration editDelay;

  @override
  State<HomeDragStarter> createState() => _HomeDragStarterState();
}

class _HomeDragStarterState extends State<HomeDragStarter> {
  @override
  Widget build(BuildContext context) {
    final delay = widget.editing
        ? widget.editDelay
        : const Duration(milliseconds: 360);
    return RawGestureDetector(
      behavior: HitTestBehavior.translucent,
      gestures: <Type, GestureRecognizerFactory>{
        _AdaptiveDelayedMultiDragGestureRecognizer:
            GestureRecognizerFactoryWithHandlers<
              _AdaptiveDelayedMultiDragGestureRecognizer
            >(() => _AdaptiveDelayedMultiDragGestureRecognizer(delay), (
              instance,
            ) {
              instance
                ..delay = delay
                ..onStart = _handleStart;
            }),
      },
      child: widget.child,
    );
  }

  Drag? _handleStart(Offset position) {
    if (!widget.editing) {
      widget.onEnterEdit();
    }
    final started = widget.coordinator.startDrag(
      context: context,
      payload: widget.payload,
      sourceKey: widget.sourceKey,
      pointerGlobal: position,
      feedbackBuilder: widget.feedbackBuilder,
    );
    if (!started) return null;
    return _CoordinatorDragHandle(widget.coordinator);
  }
}

class _AdaptiveDelayedMultiDragGestureRecognizer
    extends DelayedMultiDragGestureRecognizer {
  _AdaptiveDelayedMultiDragGestureRecognizer(this._delay);

  Duration _delay;

  @override
  Duration get delay => _delay;

  set delay(Duration value) => _delay = value;
}

class _CoordinatorDragHandle extends Drag {
  _CoordinatorDragHandle(this._coordinator);

  final HomeDragCoordinator _coordinator;

  @override
  void update(DragUpdateDetails details) {
    _coordinator.updateDrag(details.globalPosition);
  }

  @override
  void end(DragEndDetails details) {
    _coordinator.endDrag();
  }

  @override
  void cancel() {
    _coordinator.cancelDrag();
  }
}
