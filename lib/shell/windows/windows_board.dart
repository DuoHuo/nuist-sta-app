import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/app_manifest.dart';
import '../../core/app_registry.dart';
import '../../core/colors.dart';
import '../../core/home/home_card_layout_store.dart';
import '../../core/home/windows_layout.dart';
import '../../core/navigation/app_navigation.dart';
import '../../core/ui/miuix_dialog.dart';
import '../../core/weather/weather_controller.dart';
import '../../core/weather/weather_home_banner.dart';
import '../deferred_while_hidden.dart';
import '../open_grid_app.dart';
import 'grid_item.dart';
import 'windows_board_controller.dart';

/// Windows 概览中的一个滚动栏，两个分支使用同一份布局和编辑状态。
class WindowsBoardPane extends StatefulWidget {
  const WindowsBoardPane({
    super.key,
    required this.registry,
    required this.store,
    required this.right,
    this.weather,
  });
  final AppRegistry registry;
  final HomeCardLayoutStore store;
  final bool right;
  final WeatherController? weather;
  @override
  State<WindowsBoardPane> createState() => _WindowsBoardPaneState();
}

class _WindowsBoardPaneState extends State<WindowsBoardPane> {
  WindowsBoardController? _local;
  bool _asking = false;
  @override
  void dispose() {
    _local?.dispose();
    super.dispose();
  }

  Future<void> _cancel(WindowsBoardController controller) async {
    if (_asking) return;
    _asking = true;
    final discard =
        !controller.dirty ||
        await showMiuixConfirmDialog(
          context,
          title: '放弃未保存的调整？',
          message: '卡片尺寸、排列和分栏比例将恢复到上次保存的状态。',
          confirmLabel: '放弃',
          cancelLabel: '继续整理',
          destructive: true,
          useRootNavigator: true,
        );
    _asking = false;
    if (mounted && discard) controller.finish(save: false);
  }

  @override
  Widget build(BuildContext context) {
    final controller =
        WindowsBoardScope.of(context) ??
        (_local ??= WindowsBoardController(widget.store));
    final wide = AppNavigationScope.wideOf(context);
    final p = AppPalette.of(context);
    final registry = widget.registry;
    final right = widget.right;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final raw = controller.current;
        final cards = BoardCard.catalog(registry, raw);
        final byId = {for (final c in cards) c.id: c};
        final layout = controller.resolve(cards);
        final grid = raw.windowsOverview(registry.apps, wide: false);
        final editing = controller.editing;
        final active = [
          for (final slot in layout.slots)
            if (!slot.hidden && slot.right == right) slot,
        ];
        final showControls = !right || !wide;
        return PopScope(
          canPop: !editing,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop && editing) _cancel(controller);
          },
          child: Column(
            children: [
              if (editing)
                Material(
                  color: p.surface,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    child: Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 6,
                      children: [
                        if (showControls) ...[
                          IconButton(
                            key: const Key('home_edit_cancel_button'),
                            onPressed: () => _cancel(controller),
                            tooltip: '退出整理',
                            icon: const Icon(Icons.close),
                          ),
                          Text(
                            '整理首页',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: p.titleText,
                            ),
                          ),
                          _RestoreMenu(
                            controller: controller,
                            layout: layout,
                            byId: byId,
                            registry: registry,
                          ),
                          TextButton(
                            key: const Key('home_edit_reset_default'),
                            onPressed: () => controller.reset(registry),
                            child: const Text('恢复默认'),
                          ),
                          FilledButton.icon(
                            key: const Key('home_edit_fab_save'),
                            onPressed: () => controller.finish(save: true),
                            icon: const Icon(Icons.check, size: 17),
                            label: const Text('保存'),
                          ),
                        ] else
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Text(
                              '拖动标题换位置，拖动右下角调整大小',
                              style: TextStyle(color: p.labelText),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              Expanded(
                child: SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(
                    right && wide ? 0 : 20,
                    12,
                    !right && wide ? 0 : 20,
                    32,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (!right && !wide && !raw.weatherHidden)
                        WeatherHomeBanner(controller: widget.weather),
                      LayoutBuilder(
                        builder: (context, box) {
                          final width = box.maxWidth;
                          final scale = math.max(
                            1.0,
                            MediaQuery.textScalerOf(context).scale(14) / 14,
                          );
                          return Wrap(
                            spacing: 14,
                            runSpacing: 14,
                            children: [
                              for (final (index, slot) in active.indexed)
                                _BoardTile(
                                  key: ValueKey(slot.id),
                                  card: byId[slot.id]!,
                                  slot: slot,
                                  controller: controller,
                                  layout: layout,
                                  paneWidth: width,
                                  scale: scale,
                                  editing: editing,
                                  child: _content(
                                    byId[slot.id]!,
                                    grid,
                                    controller,
                                    index,
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
                      if (editing) ...[
                        const SizedBox(height: 14),
                        _DropZone(
                          controller: controller,
                          layout: layout,
                          right: right,
                        ),
                      ] else if (showControls)
                        Center(
                          child: TextButton.icon(
                            key: const Key('home_edit_cards_button'),
                            onPressed: () => controller.begin(registry),
                            icon: const Icon(Icons.tune_outlined, size: 16),
                            label: const Text('整理首页'),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _content(
    BoardCard card,
    HomeCardLayout grid,
    WindowsBoardController controller,
    int index,
  ) {
    if (card.id == BoardCard.gridId) {
      return _Services(
        registry: widget.registry,
        layout: grid,
        controller: controller,
      );
    }
    final home = card.home?.effectiveHomeCard;
    if (home != null) {
      return DeferredWhileHidden(
        delay: Duration(milliseconds: 1200 + index * 150),
        builder: (context) {
          // 桌面半宽使用自然高度。仅为旧式只支持正方形的卡片保留有限高度。
          final size = home.resolveSize(HomeCardSize.full);
          final child = (home.windowsBuilder ?? home.builder)(context, size);
          return size == HomeCardSize.compact
              ? AspectRatio(aspectRatio: 1, child: child)
              : child;
        },
      );
    }
    final list = [
      for (final (i, app) in card.study.indexed)
        DeferredWhileHidden(
          key: ValueKey(app.id),
          delay: Duration(milliseconds: 2000 + (index + i) * 200),
          builder: app.studyCard!.windowsBuilder ?? app.studyCard!.builder,
        ),
    ];
    if (card.id != BoardCard.summaryId) return list.single;
    final p = AppPalette.of(context);
    return Material(
      color: p.surface,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: p.divider),
      ),
      child: Column(children: list),
    );
  }
}

/// 单独的拖动类型防止宫格入口误投到卡片或分栏。
class _CardDrag {
  const _CardDrag(this.id);
  final String id;
}

class _ServiceDrag {
  const _ServiceDrag(this.id);
  final String id;
}

class _DropZone extends StatelessWidget {
  const _DropZone({
    required this.controller,
    required this.layout,
    required this.right,
  });
  final WindowsBoardController controller;
  final WindowsLayout layout;
  final bool right;
  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    return DragTarget<_CardDrag>(
      onAcceptWithDetails: (d) =>
          controller.update(layout.move(d.data.id, right: right)),
      builder: (context, items, _) => Container(
        alignment: Alignment.center,
        constraints: const BoxConstraints(minHeight: 68),
        decoration: BoxDecoration(
          color: p.accent.withValues(alpha: items.isEmpty ? 0.035 : 0.14),
          border: Border.all(color: items.isEmpty ? p.divider : p.accent),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text('拖到这里移至本栏末尾', style: TextStyle(color: p.hint)),
      ),
    );
  }
}

class _RestoreMenu extends StatelessWidget {
  const _RestoreMenu({
    required this.controller,
    required this.layout,
    required this.byId,
    required this.registry,
  });
  final WindowsBoardController controller;
  final WindowsLayout layout;
  final Map<String, BoardCard> byId;
  final AppRegistry registry;
  @override
  Widget build(BuildContext context) {
    final hidden = layout.slots.where((s) => s.hidden);
    final services = registry.homeGridApps.where(
      (app) => controller.current.hiddenGridIds.contains(app.id),
    );
    return PopupMenuButton<String>(
      key: const Key('home_edit_fab_add'),
      tooltip: '添加已隐藏的内容',
      icon: const Icon(Icons.add_circle_outline),
      itemBuilder: (_) => [
        if (hidden.isEmpty && services.isEmpty)
          const PopupMenuItem(enabled: false, child: Text('暂无隐藏内容')),
        for (final slot in hidden)
          PopupMenuItem(
            value: slot.id,
            child: Text('卡片 · ${byId[slot.id]!.label}'),
          ),
        for (final app in services)
          PopupMenuItem(
            value: 'tile:${app.id}',
            child: Text('服务 · ${app.label}'),
          ),
      ],
      onSelected: (id) {
        if (id.startsWith('tile:')) {
          controller.changeGrid(id: id.substring(5), visible: true);
        } else {
          controller.update(layout.change(id, hidden: false));
        }
      },
    );
  }
}

class _BoardTile extends StatefulWidget {
  const _BoardTile({
    super.key,
    required this.card,
    required this.slot,
    required this.layout,
    required this.controller,
    required this.paneWidth,
    required this.scale,
    required this.editing,
    required this.child,
  });
  final BoardCard card;
  final WindowsSlot slot;
  final WindowsLayout layout;
  final WindowsBoardController controller;
  final double paneWidth;
  final double scale;
  final bool editing;
  final Widget child;
  @override
  State<_BoardTile> createState() => _BoardTileState();
}

class _BoardTileState extends State<_BoardTile> {
  Offset? _start;
  double _width = 0;
  double _height = 0;
  WindowsSlot? _original;
  final _body = GlobalKey();

  double _pixels(int span) => (widget.paneWidth + 14) * span / 4 - 14;
  int _fit(int span) => WindowsLayout.fitSpan(
    span,
    widget.paneWidth,
    widget.card.minimum * widget.scale,
  );
  List<int> get _options => [if (widget.card.quarter) 1, 2, 4];

  void _resize(DragUpdateDetails d) {
    final start = _start;
    final original = _original;
    if (start == null || original == null) return;
    final delta = d.globalPosition - start;
    final candidates = _options.map(_fit).toSet();
    final desired = _width + delta.dx;
    final span = candidates.reduce(
      (a, b) =>
          (_pixels(a) - desired).abs() < (_pixels(b) - desired).abs() ? a : b,
    );
    final height = ((_height + delta.dy) / 10).round().clamp(8, 90) * 10;
    widget.controller.update(
      widget.layout.change(
        original.id,
        span: delta.dx.abs() < 8 ? original.span : span,
        height: delta.dy.abs() < 5 ? original.height : height,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final card = widget.card;
    final slot = widget.slot;
    final layout = widget.layout;
    final controller = widget.controller;
    final span = _fit(slot.span == 0 ? card.span : slot.span);
    final height = slot.height == 0 ? card.height : slot.height;
    final width = _pixels(span);
    final body = ConstrainedBox(
      key: _body,
      constraints: BoxConstraints(minHeight: height.toDouble()),
      child: widget.child,
    );
    void reset() =>
        controller.update(layout.change(slot.id, span: 0, height: 0));
    if (!widget.editing) return SizedBox(width: width, child: body);
    final header = MouseRegion(
      cursor: SystemMouseCursors.grab,
      child: Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: [
            Icon(Icons.drag_indicator, size: 18, color: p.hint),
            const SizedBox(width: 3),
            Expanded(
              child: Text(
                card.label,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: p.titleText,
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    return SizedBox(
      width: width,
      child: DragTarget<_CardDrag>(
        onWillAcceptWithDetails: (d) => d.data.id != slot.id,
        onAcceptWithDetails: (d) => controller.update(
          layout.move(d.data.id, right: slot.right, target: slot.id),
        ),
        builder: (context, items, _) => DecoratedBox(
          decoration: BoxDecoration(
            color: items.isNotEmpty
                ? p.accent.withValues(alpha: 0.15)
                : p.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: items.isNotEmpty ? p.accent : p.divider,
              width: 1.5,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Draggable<_CardDrag>(
                        key: ValueKey('move:${slot.id}'),
                        data: _CardDrag(slot.id),
                        rootOverlay: true,
                        feedback: Material(
                          elevation: 6,
                          color: p.surface,
                          borderRadius: BorderRadius.circular(12),
                          child: SizedBox(width: 200, child: header),
                        ),
                        childWhenDragging: Opacity(opacity: 0.4, child: header),
                        child: header,
                      ),
                    ),
                    PopupMenuButton<int>(
                      tooltip:
                          '调整${card.label}尺寸和位置 · ${height == 0 ? "自动高度" : "最小高度 $height dp"}',
                      key: ValueKey('size:${slot.id}'),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 140),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 8,
                        ),
                        child: Text(
                          '${span * 25}%',
                          style: TextStyle(fontSize: 12, color: p.accent),
                        ),
                      ),
                      itemBuilder: (_) => [
                        for (final s in _options)
                          CheckedPopupMenuItem(
                            value: s,
                            checked:
                                s == (slot.span == 0 ? card.span : slot.span),
                            child: Text(
                              _fit(s) == s
                                  ? '${s * 25}% 宽度'
                                  : '${s * 25}%（当前按 ${_fit(s) * 25}% 显示）',
                            ),
                          ),
                        const PopupMenuDivider(),
                        const PopupMenuItem(value: 0, child: Text('恢复自适应')),
                        PopupMenuItem(
                          value: -1,
                          child: Text(slot.right ? '移至首页栏' : '移至学习栏'),
                        ),
                        if (card.id != BoardCard.gridId)
                          const PopupMenuItem(value: -2, child: Text('隐藏卡片')),
                      ],
                      onSelected: (v) {
                        if (v == 0) {
                          reset();
                        } else if (v == -1) {
                          controller.update(
                            layout.move(slot.id, right: !slot.right),
                          );
                        } else if (v == -2) {
                          controller.update(
                            layout.change(slot.id, hidden: true),
                          );
                        } else {
                          controller.update(layout.change(slot.id, span: v));
                        }
                      },
                    ),
                    if (card.id != BoardCard.gridId)
                      IconButton(
                        tooltip: '隐藏${card.label}',
                        constraints: const BoxConstraints.tightFor(
                          width: 30,
                          height: 32,
                        ),
                        padding: EdgeInsets.zero,
                        onPressed: () => controller.update(
                          layout.change(slot.id, hidden: true),
                        ),
                        icon: Icon(
                          Icons.remove_circle_outline,
                          color: p.danger,
                          size: 17,
                        ),
                      ),
                  ],
                ),
                Stack(
                  fit: StackFit.passthrough,
                  children: [
                    IgnorePointer(
                      ignoring: card.id != BoardCard.gridId,
                      child: body,
                    ),
                    Positioned(
                      bottom: 0,
                      right: 0,
                      child: Tooltip(
                        message: '拖动调整宽高，双击恢复自适应',
                        child: MouseRegion(
                          cursor: SystemMouseCursors.resizeUpLeftDownRight,
                          child: GestureDetector(
                            key: ValueKey('resize:${slot.id}'),
                            behavior: HitTestBehavior.opaque,
                            onDoubleTap: reset,
                            onPanDown: (d) {
                              _start = d.globalPosition;
                              _original = slot;
                              _width = width;
                              _height =
                                  _body.currentContext?.size?.height ??
                                  height.toDouble();
                            },
                            onPanUpdate: _resize,
                            onPanCancel: () {
                              if (_start != null && _original != null) {
                                controller.update(
                                  widget.layout.change(
                                    slot.id,
                                    span: _original!.span,
                                    height: _original!.height,
                                  ),
                                );
                              }
                              _start = null;
                            },
                            onPanEnd: (_) => _start = null,
                            child: Container(
                              width: 30,
                              height: 30,
                              decoration: BoxDecoration(
                                color: p.accent.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Icon(
                                Icons.open_in_full_rounded,
                                size: 16,
                                color: p.accent,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Services extends StatelessWidget {
  const _Services({
    required this.registry,
    required this.layout,
    required this.controller,
  });
  final AppRegistry registry;
  final HomeCardLayout layout;
  final WindowsBoardController controller;

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final apps = {for (final app in registry.homeGridApps) app.id: app};
    final editing = controller.editing;
    return Material(
      color: p.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: p.divider),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: LayoutBuilder(
          builder: (context, box) {
            final minimum = math.max(
              94.0,
              20 + MediaQuery.textScalerOf(context).scale(12) * 6,
            );
            final columns = (box.maxWidth / minimum).floor().clamp(1, 4);
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '校园服务',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    color: p.titleText,
                  ),
                ),
                const SizedBox(height: 12),
                if (layout.visibleGridIds.isEmpty)
                  Text('暂无显示的小程序，整理首页时可重新添加', style: TextStyle(color: p.hint)),
                Wrap(
                  runSpacing: 9,
                  children: [
                    for (final id in layout.visibleGridIds)
                      if (apps[id] case final app?)
                        SizedBox(
                          width: box.maxWidth / columns,
                          child: _item(context, app, editing),
                        ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _item(BuildContext context, AppManifest app, bool editing) {
    final tile = WindowsGridItem(
      app: app,
      enabled: !editing,
      onTap: () => openGridApp(context, app),
      iconBadge: editing
          ? IconButton(
              tooltip: '隐藏服务 ${app.label}',
              icon: Icon(
                Icons.remove_circle,
                size: 17,
                color: AppPalette.of(context).danger,
              ),
              constraints: const BoxConstraints.tightFor(width: 22, height: 22),
              padding: EdgeInsets.zero,
              onPressed: () =>
                  controller.changeGrid(id: app.id, visible: false),
            )
          : null,
    );
    if (!editing) return tile;
    return DragTarget<_ServiceDrag>(
      onWillAcceptWithDetails: (d) => d.data.id != app.id,
      onAcceptWithDetails: (d) =>
          controller.changeGrid(id: d.data.id, target: app.id),
      builder: (context, items, _) => ColoredBox(
        color: items.isEmpty
            ? Colors.transparent
            : AppPalette.of(context).accent.withValues(alpha: 0.08),
        child: Draggable<_ServiceDrag>(
          data: _ServiceDrag(app.id),
          rootOverlay: true,
          feedback: Material(
            elevation: 4,
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(app.label),
            ),
          ),
          child: tile,
        ),
      ),
    );
  }
}
